import {
  Injectable,
  Logger,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import type { Queryable } from 'pg';
import { LaunchConfigService } from './launch-config.service';
import { LaunchDbService, acquireLaunchLock } from './launch-db.service';
import {
  buildFallbackCycle,
  computeOffsetSec,
  durationMsFromSec,
  findCurrentSegment,
  planSchedule,
  reschedulePlan,
  type ExistingSegment,
  type PlannedSegment,
  type ScheduledTrack,
} from './launch-timeline-pure';
import {
  audioPathForTrack,
  toLaunchTrackDto,
  type LaunchFallbackManifest,
  type LaunchFallbackTrack,
  type LaunchNowResponse,
  type LaunchTrackDto,
  type LaunchUpcomingSegmentDto,
} from './launch.types';

const TIMELINE_LOOKAHEAD_SEGMENTS = 12;
const TIMELINE_MIN_FUTURE_SEGMENTS = 6;
const NOW_UPCOMING_LIMIT = 2;

interface TrackDbRow {
  id: string;
  track_no: number;
  title: string;
  caption: string;
  duration_sec: string | number;
  tags?: string[] | null;
  language?: string;
  vocal_style?: string | null;
  lyrics?: string | null;
  play_count?: number;
  is_pinned?: boolean;
  last_played_at?: Date | string | null;
}

interface RotationTrack extends ScheduledTrack {
  trackNo: number;
  title: string;
  caption: string;
  durationSec: number;
  lastPlayedAt: string | null;
  playCount: number;
}

interface UpcomingRow {
  id: string;
  track_id: string;
  request_id: string | null;
  track_no: number;
  title: string;
  caption: string;
  duration_sec: string | number;
}

interface SegmentDbRow {
  id: string;
  track_id: string;
  launch_upcoming_id: string | null;
  started_at_ms: string | number;
  ends_at_ms: string | number;
  duration_ms: number;
  schedule_version: number;
  track_no: number;
  title: string;
  caption: string;
  duration_sec: string | number;
}

interface ExistingSegmentRow {
  track_id: string;
  launch_upcoming_id: string | null;
  started_at_ms: string | number;
  ends_at_ms: string | number;
  duration_ms: number;
  schedule_version: number;
}

interface NowData {
  scheduleVersion: number;
  current: SegmentDbRow | null;
  upcoming: SegmentDbRow[];
  futureCount: number;
}

function toIsoString(value: Date | string | null | undefined): string | null {
  if (value === null || value === undefined) return null;
  const date = value instanceof Date ? value : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

function upcomingDurationMs(row: { duration_sec: string | number }): number {
  return durationMsFromSec(Number(row.duration_sec));
}

@Injectable()
export class LaunchTimelineService {
  private readonly logger = new Logger(LaunchTimelineService.name);

  constructor(
    private readonly db: LaunchDbService,
    private readonly config: LaunchConfigService,
  ) {}

  private async stateVersion(client?: Queryable): Promise<number> {
    const runner = client ?? this.db.pool;
    const res = await runner.query<{ schedule_version: number }>(
      'SELECT "schedule_version" FROM launch_schedule_state WHERE "id" = 1',
    );
    return res.rows.length > 0 ? Number(res.rows[0].schedule_version) : 1;
  }

  private async loadRotation(client: Queryable): Promise<RotationTrack[]> {
    const res = await client.query<TrackDbRow>(
      `SELECT t.id, t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec,
              t.play_count, t.last_played_at
       FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
       WHERE t.audio_status = 'available' AND k.track_id IS NULL
       ORDER BY t.track_no ASC, t.id ASC`,
    );
    return res.rows.map((row) => ({
      id: row.id,
      trackNo: Number(row.track_no),
      title: row.title,
      caption: row.caption,
      durationSec: Number(row.duration_sec),
      durationMs: upcomingDurationMs(row),
      lastPlayedAt: toIsoString(row.last_played_at),
      playCount: Number(row.play_count ?? 0),
    }));
  }

  private async loadUpcoming(
    client: Queryable,
    nowMs: number,
    mode: 'active' | 'unlinked',
  ): Promise<UpcomingRow[]> {
    const linkClause =
      mode === 'active'
        ? `NOT EXISTS (
             SELECT 1 FROM launch_schedule_segments s
             WHERE s.launch_upcoming_id = u.id AND s.started_at_ms <= $1
           )`
        : `NOT EXISTS (
             SELECT 1 FROM launch_schedule_segments s
             WHERE s.launch_upcoming_id = u.id
           )`;
    const params = mode === 'active' ? [nowMs] : [];
    const res = await client.query<UpcomingRow>(
      `SELECT u.id, u.track_id, u.request_id, t.track_no, t.title, t.caption,
              t.duration_sec::float8 AS duration_sec
       FROM launch_upcoming u
       JOIN tracks t ON t.id = u.track_id
       LEFT JOIN launch_track_takedowns k ON k.track_id = u.track_id
       WHERE t.audio_status = 'available' AND k.track_id IS NULL
         AND ${linkClause}
       ORDER BY u.created_at ASC, u.id ASC`,
      params,
    );
    return res.rows;
  }

  private async insertPlanned(client: Queryable, planned: readonly PlannedSegment[]): Promise<void> {
    for (const segment of planned) {
      await client.query(
        `INSERT INTO launch_schedule_segments
           ("track_id", "launch_upcoming_id", "started_at_ms", "ends_at_ms", "duration_ms", "schedule_version")
         VALUES ($1, $2, $3, $4, $5, $6)`,
        [
          segment.trackId,
          segment.upcomingId,
          segment.startedAtMs,
          segment.endsAtMs,
          segment.durationMs,
          segment.scheduleVersion,
        ],
      );
    }
  }

  private async readNowWith(client: Queryable, nowMs: number): Promise<NowData> {
    const state = await client.query<{ schedule_version: number }>(
      'SELECT "schedule_version" FROM launch_schedule_state WHERE "id" = 1',
    );
    const scheduleVersion = state.rows.length > 0 ? Number(state.rows[0].schedule_version) : 1;
    const currentRes = await client.query<SegmentDbRow>(
      `SELECT s.id, s.track_id, s.launch_upcoming_id, s.started_at_ms, s.ends_at_ms,
              s.duration_ms, s.schedule_version,
              t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec
       FROM launch_schedule_segments s
       JOIN tracks t ON t.id = s.track_id
       LEFT JOIN launch_track_takedowns k ON k.track_id = s.track_id
       WHERE s.started_at_ms <= $1 AND s.ends_at_ms > $1 AND k.track_id IS NULL
       ORDER BY s.started_at_ms DESC
       LIMIT 1`,
      [nowMs],
    );
    const current = currentRes.rows[0] ?? null;
    if (!current) {
      return { scheduleVersion, current: null, upcoming: [], futureCount: 0 };
    }
    const currentEnd = Number(current.ends_at_ms);
    const upcomingRes = await client.query<SegmentDbRow>(
      `SELECT s.id, s.track_id, s.launch_upcoming_id, s.started_at_ms, s.ends_at_ms,
              s.duration_ms, s.schedule_version,
              t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec
       FROM launch_schedule_segments s
       JOIN tracks t ON t.id = s.track_id
       LEFT JOIN launch_track_takedowns k ON k.track_id = s.track_id
       WHERE s.started_at_ms >= $1 AND k.track_id IS NULL
       ORDER BY s.started_at_ms ASC
       LIMIT $2`,
      [currentEnd, NOW_UPCOMING_LIMIT],
    );
    const futureRes = await client.query<{ count: number }>(
      `SELECT count(*)::int AS count
       FROM launch_schedule_segments s
       LEFT JOIN launch_track_takedowns k ON k.track_id = s.track_id
       WHERE s.started_at_ms >= $1 AND k.track_id IS NULL`,
      [currentEnd],
    );
    return {
      scheduleVersion,
      current,
      upcoming: upcomingRes.rows,
      futureCount: Number(futureRes.rows[0]?.count ?? 0),
    };
  }

  private async readNowSnapshot(nowMs: number): Promise<NowData> {
    return this.db.withReadSnapshot((client) => this.readNowWith(client, nowMs));
  }

  /**
   * Appends fresh segments at the tail without changing schedule_version or
   * touching any materialized segment.
   */
  private async appendTailTx(client: Queryable, nowMs: number, stateVersion: number): Promise<boolean> {
    const lastRes = await client.query<{ track_id: string; ends_at_ms: string | number }>(
      'SELECT track_id, ends_at_ms FROM launch_schedule_segments ORDER BY started_at_ms DESC LIMIT 1',
    );
    if (lastRes.rows.length === 0) return false;
    const last = lastRes.rows[0];
    const rotation = await this.loadRotation(client);
    const upcoming = await this.loadUpcoming(client, nowMs, 'unlinked');
    const idx = rotation.findIndex((track) => track.id === last.track_id);
    const planned = planSchedule({
      startMs: Number(last.ends_at_ms),
      rotation,
      rotationStartIndex: idx >= 0 ? idx + 1 : 0,
      upcoming: upcoming.map((row) => ({
        id: row.id,
        trackId: row.track_id,
        durationMs: upcomingDurationMs(row),
      })),
      segmentCount: TIMELINE_LOOKAHEAD_SEGMENTS,
      scheduleVersion: stateVersion,
    });
    await this.insertPlanned(client, planned);
    return true;
  }

  private async reconcileForRead(nowMs: number): Promise<void> {
    await this.db.withTransaction(async (client) => {
      await acquireLaunchLock(client);
      const nowData = await this.readNowWith(client, nowMs);
      if (nowData.current) {
        if (nowData.futureCount >= TIMELINE_MIN_FUTURE_SEGMENTS) return;
        await this.appendTailTx(client, nowMs, nowData.scheduleVersion);
        return;
      }
      const countRes = await client.query<{ count: number }>(
        'SELECT count(*)::int AS count FROM launch_schedule_segments',
      );
      const existingCount = Number(countRes.rows[0]?.count ?? 0);
      if (existingCount > 0) {
        // The persisted timeline has fully elapsed (e.g. long idle period):
        // start a fresh window at "now" and bump the schedule version.
        await client.query(
          `DELETE FROM launch_upcoming u
           WHERE EXISTS (
             SELECT 1 FROM launch_schedule_segments s
             WHERE s.launch_upcoming_id = u.id AND s.started_at_ms <= $1
           )`,
          [nowMs],
        );
        await client.query('DELETE FROM launch_schedule_segments');
        const newVersion = nowData.scheduleVersion + 1;
        await client.query(
          'UPDATE launch_schedule_state SET "schedule_version" = $1, "updated_at" = now() WHERE "id" = 1',
          [newVersion],
        );
        const rotation = await this.loadRotation(client);
        const upcoming = await this.loadUpcoming(client, nowMs, 'active');
        const planned = planSchedule({
          startMs: nowMs,
          rotation,
          rotationStartIndex: 0,
          upcoming: upcoming.map((row) => ({
            id: row.id,
            trackId: row.track_id,
            durationMs: upcomingDurationMs(row),
          })),
          segmentCount: TIMELINE_LOOKAHEAD_SEGMENTS,
          scheduleVersion: newVersion,
        });
        await this.insertPlanned(client, planned);
        return;
      }
      const rotation = await this.loadRotation(client);
      const upcoming = await this.loadUpcoming(client, nowMs, 'active');
      const planned = planSchedule({
        startMs: nowMs,
        rotation,
        rotationStartIndex: 0,
        upcoming: upcoming.map((row) => ({
          id: row.id,
          trackId: row.track_id,
          durationMs: upcomingDurationMs(row),
        })),
        segmentCount: TIMELINE_LOOKAHEAD_SEGMENTS,
        scheduleVersion: nowData.scheduleVersion,
      });
      await this.insertPlanned(client, planned);
      await client.query('UPDATE launch_schedule_state SET "updated_at" = now() WHERE "id" = 1');
    });
  }

  private async cleanupStartedUpcoming(nowMs: number): Promise<void> {
    try {
      await this.db.query(
        `DELETE FROM launch_upcoming u
         WHERE EXISTS (
           SELECT 1 FROM launch_schedule_segments s
           WHERE s.launch_upcoming_id = u.id
             AND s.started_at_ms <= $1 AND s.ends_at_ms > $1
         )`,
        [nowMs],
      );
    } catch (err) {
      this.logger.warn(
        `Failed to cleanup started upcoming rows: ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  }

  async getNow(nowMs: number = Date.now()): Promise<LaunchNowResponse> {
    const effective = await this.config.getEffective();
    if (effective.runtime.maintenance.enabled) {
      throw new ServiceUnavailableException({
        code: 'MAINTENANCE_MODE',
        message: effective.runtime.maintenance.message || 'The station is under maintenance.',
      });
    }
    if (!effective.runtime.flags.radio_playback.enabled) {
      throw new ServiceUnavailableException({
        code: 'PLAYBACK_DISABLED',
        message: 'Radio playback is currently disabled.',
      });
    }

    let data = await this.readNowSnapshot(nowMs);
    if (!data.current || data.futureCount < TIMELINE_MIN_FUTURE_SEGMENTS) {
      await this.reconcileForRead(nowMs);
      data = await this.readNowSnapshot(nowMs);
    }
    if (!data.current) {
      throw new ServiceUnavailableException({
        code: 'NO_LIBRARY_TRACKS',
        message: 'No playable library tracks are available right now.',
      });
    }
    const current = data.current;
    if (current.launch_upcoming_id) {
      await this.cleanupStartedUpcoming(nowMs);
    }
    const startedAtMs = Number(current.started_at_ms);
    const endsAtMs = Number(current.ends_at_ms);
    const durationMs = Number(current.duration_ms);
    const durationSec = Number(current.duration_sec);
    const upcomingTracks: LaunchUpcomingSegmentDto[] = data.upcoming.map((seg) => ({
      id: seg.track_id,
      track_no: Number(seg.track_no),
      title: seg.title,
      caption: seg.caption,
      duration_sec: Number(seg.duration_sec),
      is_ai_generated: true,
      audio_path: audioPathForTrack(seg.track_id, 'm4a'),
      audio_path_opus: audioPathForTrack(seg.track_id, 'opus'),
      started_at_ms: Number(seg.started_at_ms),
      ends_at_ms: Number(seg.ends_at_ms),
    }));
    const next = upcomingTracks[0] ?? null;
    return {
      schema_version: 1,
      server_time_ms: nowMs,
      schedule_version: data.scheduleVersion,
      track: {
        id: current.track_id,
        track_no: Number(current.track_no),
        title: current.title,
        caption: current.caption,
        duration_sec: durationSec,
        is_ai_generated: true,
        audio_path: audioPathForTrack(current.track_id, 'm4a'),
        audio_path_opus: audioPathForTrack(current.track_id, 'opus'),
      },
      started_at_ms: startedAtMs,
      offset_sec: computeOffsetSec(nowMs, startedAtMs, durationMs),
      ends_at_ms: endsAtMs,
      next_track: next,
      next_track_id: next ? next.id : null,
      upcoming_tracks: upcomingTracks,
    };
  }

  /** Locks the timeline and replaces all not-yet-started segments. */
  async rescheduleFutureLocked(
    client: Queryable,
    nowMs: number,
  ): Promise<{ scheduleVersion: number }> {
    await acquireLaunchLock(client);
    const stateVersion = await this.stateVersion(client);
    await client.query(
      `DELETE FROM launch_upcoming u
       WHERE EXISTS (
         SELECT 1 FROM launch_schedule_segments s
         WHERE s.launch_upcoming_id = u.id AND s.started_at_ms <= $1
       )`,
      [nowMs],
    );
    const existingRes = await client.query<ExistingSegmentRow>(
      `SELECT track_id, launch_upcoming_id, started_at_ms, ends_at_ms, duration_ms, schedule_version
       FROM launch_schedule_segments
       ORDER BY started_at_ms ASC`,
    );
    const existing: ExistingSegment[] = existingRes.rows.map((row) => ({
      trackId: row.track_id,
      upcomingId: row.launch_upcoming_id,
      startedAtMs: Number(row.started_at_ms),
      endsAtMs: Number(row.ends_at_ms),
      durationMs: Number(row.duration_ms),
      scheduleVersion: Number(row.schedule_version),
    }));
    const rotation = await this.loadRotation(client);
    const upcoming = await this.loadUpcoming(client, nowMs, 'active');
    const plan = reschedulePlan({
      nowMs,
      existing,
      scheduleVersion: stateVersion,
      rotation,
      upcoming: upcoming.map((row) => ({
        id: row.id,
        trackId: row.track_id,
        durationMs: upcomingDurationMs(row),
      })),
      segmentCount: TIMELINE_LOOKAHEAD_SEGMENTS,
    });
    if (plan.keptCurrent) {
      await client.query('DELETE FROM launch_schedule_segments WHERE "started_at_ms" >= $1', [
        plan.baseMs,
      ]);
    } else {
      await client.query('DELETE FROM launch_schedule_segments');
    }
    await client.query(
      'UPDATE launch_schedule_state SET "schedule_version" = $1, "updated_at" = now() WHERE "id" = 1',
      [plan.newVersion],
    );
    await this.insertPlanned(client, plan.planned);
    return { scheduleVersion: plan.newVersion };
  }

  async rescheduleFuture(nowMs: number = Date.now()): Promise<{ scheduleVersion: number }> {
    return this.db.withTransaction(async (client) => {
      return this.rescheduleFutureLocked(client, nowMs);
    });
  }

  /** Inserts a FIFO upcoming entry and rebuilds future segments atomically. */
  async enqueueUpcomingAndReschedule(
    client: Queryable,
    params: {
      trackId: string;
      requestId: string;
      songRequestId?: string | null;
      source: 'library_match' | 'generated';
      nowMs: number;
    },
  ): Promise<{ upcomingId: string; scheduleVersion: number }> {
    const inserted = await client.query<{ id: string }>(
      `INSERT INTO launch_upcoming ("track_id", "request_id", "song_request_id", "source")
       VALUES ($1, $2, $3, $4)
       RETURNING "id"`,
      [params.trackId, params.requestId, params.songRequestId ?? null, params.source],
    );
    const upcomingId = inserted.rows[0].id;
    const { scheduleVersion } = await this.rescheduleFutureLocked(client, params.nowMs);
    return { upcomingId, scheduleVersion };
  }

  async getUpcomingPlacement(
    client: Queryable,
    params: { upcomingId?: string | null; requestId?: string | null; nowMs: number },
  ): Promise<{ queuePosition: number | null; scheduledStartAtMs: number | null }> {
    const rows = await this.loadUpcoming(client, params.nowMs, 'active');
    const target = params.upcomingId
      ? rows.find((row) => row.id === params.upcomingId)
      : params.requestId
        ? rows.find((row) => row.request_id === params.requestId)
        : undefined;
    if (!target) return { queuePosition: null, scheduledStartAtMs: null };
    const queuePosition = rows.findIndex((row) => row.id === target.id) + 1;
    const seg = await client.query<{ started_at_ms: string | number }>(
      `SELECT started_at_ms FROM launch_schedule_segments
       WHERE launch_upcoming_id = $1 AND started_at_ms >= $2
       ORDER BY started_at_ms ASC LIMIT 1`,
      [target.id, params.nowMs],
    );
    return {
      queuePosition,
      scheduledStartAtMs: seg.rows.length > 0 ? Number(seg.rows[0].started_at_ms) : null,
    };
  }

  /** Upcoming track ids FIFO (for matching exclusion). */
  async getUpcomingTrackIds(client?: Queryable): Promise<string[]> {
    const runner = client ?? this.db.pool;
    const res = await runner.query<{ track_id: string }>(
      'SELECT DISTINCT "track_id" FROM launch_upcoming',
    );
    return res.rows.map((row) => row.track_id);
  }

  /** Recently played (or currently playing) track ids, newest first. */
  async getRecentTrackIds(client: Queryable, nowMs: number, limit: number = 8): Promise<string[]> {
    const res = await client.query<{ track_id: string }>(
      `SELECT track_id FROM launch_schedule_segments
       WHERE started_at_ms <= $1
       ORDER BY started_at_ms DESC
       LIMIT $2`,
      [nowMs, limit],
    );
    return res.rows.map((row) => row.track_id);
  }

  /** Called by the director lifecycle hook when a live-generated track completes. */
  async scheduleGeneratedTrack(params: {
    requestId: string;
    songRequestId: string;
    trackId: string;
    nowMs?: number;
  }): Promise<{ scheduled: boolean; scheduleVersion: number | null }> {
    const nowMs = params.nowMs ?? Date.now();
    return this.db.withTransaction(async (client) => {
      await acquireLaunchLock(client);
      const updated = await client.query<{ id: string }>(
        `UPDATE launch_requests
           SET "status" = 'scheduled', "track_id" = $2, "updated_at" = now()
         WHERE "id" = $1 AND "outcome" = 'queued' AND "status" IN ('queued', 'generating')
         RETURNING "id"`,
        [params.requestId, params.trackId],
      );
      if (updated.rows.length === 0) {
        return { scheduled: false, scheduleVersion: null };
      }
      await client.query(
        `INSERT INTO launch_upcoming ("track_id", "request_id", "song_request_id", "source")
         VALUES ($1, $2, $3, 'generated')`,
        [params.trackId, params.requestId, params.songRequestId],
      );
      const { scheduleVersion } = await this.rescheduleFutureLocked(client, nowMs);
      return { scheduled: true, scheduleVersion };
    });
  }

  async markGeneratedRequestFailed(songRequestId: string): Promise<void> {
    await this.db.query(
      `UPDATE launch_requests
         SET "status" = 'failed', "updated_at" = now()
       WHERE "song_request_id" = $1 AND "outcome" = 'queued' AND "status" IN ('queued', 'generating')`,
      [songRequestId],
    );
  }

  async takeDown(params: {
    trackId: string;
    action: 'take_down' | 'restore';
    reason?: string | null;
    nowMs?: number;
  }): Promise<{ trackId: string; action: 'take_down' | 'restore'; takenDown: boolean; scheduleVersion: number }> {
    const nowMs = params.nowMs ?? Date.now();
    return this.db.withTransaction(async (client) => {
      await acquireLaunchLock(client);
      const trackRes = await client.query<{ id: string }>(
        'SELECT "id" FROM tracks WHERE "id" = $1',
        [params.trackId],
      );
      if (trackRes.rows.length === 0) {
        throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: 'Track not found' });
      }
      if (params.action === 'take_down') {
        await client.query(
          `INSERT INTO launch_track_takedowns ("track_id", "reason")
           VALUES ($1, $2)
           ON CONFLICT ("track_id") DO UPDATE SET "reason" = EXCLUDED."reason", "taken_down_at" = now()`,
          [params.trackId, params.reason ?? null],
        );
        await client.query('DELETE FROM launch_upcoming WHERE "track_id" = $1', [params.trackId]);
        // End a taken-down current segment immediately. rescheduleFutureLocked
        // then starts a new window at nowMs and bumps schedule_version because
        // no segment is current anymore. Future-only changes keep current.
        await client.query(
          `DELETE FROM launch_schedule_segments
           WHERE "track_id" = $1 AND "started_at_ms" <= $2 AND "ends_at_ms" > $2`,
          [params.trackId, nowMs],
        );
      } else {
        await client.query('DELETE FROM launch_track_takedowns WHERE "track_id" = $1', [
          params.trackId,
        ]);
      }
      const { scheduleVersion } = await this.rescheduleFutureLocked(client, nowMs);
      return {
        trackId: params.trackId,
        action: params.action,
        takenDown: params.action === 'take_down',
        scheduleVersion,
      };
    });
  }

  private toFallbackTrack(track: {
    id: string;
    title: string;
    caption: string;
    duration_sec: string | number;
  }): LaunchFallbackTrack {
    return {
      id: track.id,
      title: track.title,
      caption: track.caption,
      duration_sec: Number(track.duration_sec),
      is_ai_generated: true,
      audio_path: audioPathForTrack(track.id, 'm4a'),
    };
  }

  async getFallbackManifest(nowMs: number = Date.now()): Promise<LaunchFallbackManifest> {
    const data = await this.readNowSnapshot(nowMs);
    if (!data.current || data.futureCount < TIMELINE_MIN_FUTURE_SEGMENTS) {
      await this.reconcileForRead(nowMs);
    }
    return await this.db.withReadSnapshot((client) =>
      this.buildFallbackManifest(client, nowMs),
    );
  }

  private async buildFallbackManifest(
    client: Queryable,
    nowMs: number,
  ): Promise<LaunchFallbackManifest> {
    const consistentData = await this.readNowWith(client, nowMs);
    const scheduleVersion = consistentData.scheduleVersion;
    const rotation = await this.loadRotation(client);
    const rotationIds = rotation.map((track) => track.id);
    if (!consistentData.current) {
      const ids = buildFallbackCycle({
        currentTrackId: null,
        futureTrackIds: [],
        rotationTrackIds: rotationIds,
      });
      const rotationMap = new Map(rotation.map((track) => [track.id, track]));
      const tracks = ids
        .map((id) => rotationMap.get(id))
        .filter((track): track is RotationTrack => track !== undefined)
        .map((track) => this.toFallbackTrack({ ...track, duration_sec: track.durationSec }));
      return {
        schema_version: 1,
        schedule_version: scheduleVersion,
        generated_at: new Date(nowMs).toISOString(),
        epoch_ms: nowMs,
        gap_ms: 0,
        tracks,
      };
    }
    const current = consistentData.current;
    const futureRes = await client.query<SegmentDbRow>(
      `SELECT s.id, s.track_id, s.launch_upcoming_id, s.started_at_ms, s.ends_at_ms,
              s.duration_ms, s.schedule_version,
              t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec
       FROM launch_schedule_segments s
       JOIN tracks t ON t.id = s.track_id
       LEFT JOIN launch_track_takedowns k ON k.track_id = s.track_id
       WHERE s.started_at_ms >= $1 AND k.track_id IS NULL
       ORDER BY s.started_at_ms ASC`,
      [Number(current.ends_at_ms)],
    );
    const ids = buildFallbackCycle({
      currentTrackId: current.track_id,
      futureTrackIds: futureRes.rows.map((row) => row.track_id),
      rotationTrackIds: rotationIds,
    });
    const meta = new Map<string, { id: string; title: string; caption: string; duration_sec: number }>();
    for (const track of rotation) {
      meta.set(track.id, {
        id: track.id,
        title: track.title,
        caption: track.caption,
        duration_sec: track.durationSec,
      });
    }
    meta.set(current.track_id, {
      id: current.track_id,
      title: current.title,
      caption: current.caption,
      duration_sec: Number(current.duration_sec),
    });
    for (const row of futureRes.rows) {
      meta.set(row.track_id, {
        id: row.track_id,
        title: row.title,
        caption: row.caption,
        duration_sec: Number(row.duration_sec),
      });
    }
    const tracks = ids
      .map((id) => meta.get(id))
      .filter((track): track is { id: string; title: string; caption: string; duration_sec: number } => track !== undefined)
      .map((track) => this.toFallbackTrack(track));
    return {
      schema_version: 1,
      schedule_version: scheduleVersion,
      generated_at: new Date(nowMs).toISOString(),
      epoch_ms: Number(current.started_at_ms),
      gap_ms: 0,
      tracks,
    };
  }

  async getStatusSnapshot(nowMs: number = Date.now()): Promise<{
    scheduleVersion: number;
    recentSegments: Array<{
      id: string;
      track_id: string;
      title: string;
      started_at_ms: number;
      ends_at_ms: number;
      duration_ms: number;
      schedule_version: number;
    }>;
  }> {
    const scheduleVersion = await this.stateVersion();
    const res = await this.db.query<{
      id: string;
      track_id: string;
      title: string;
      started_at_ms: string | number;
      ends_at_ms: string | number;
      duration_ms: number;
      schedule_version: number;
    }>(
      `SELECT s.id, s.track_id, t.title, s.started_at_ms, s.ends_at_ms, s.duration_ms, s.schedule_version
       FROM launch_schedule_segments s
       JOIN tracks t ON t.id = s.track_id
       ORDER BY s.started_at_ms DESC
       LIMIT 10`,
    );
    return {
      scheduleVersion,
      recentSegments: res.map((row) => ({
        id: row.id,
        track_id: row.track_id,
        title: row.title,
        started_at_ms: Number(row.started_at_ms),
        ends_at_ms: Number(row.ends_at_ms),
        duration_ms: Number(row.duration_ms),
        schedule_version: Number(row.schedule_version),
      })),
    };
  }
}
