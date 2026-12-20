import {
  ConflictException,
  ForbiddenException,
  HttpException,
  Injectable,
  Logger,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import type { Request } from 'express';
import { randomUUID } from 'node:crypto';
import type { PoolClient } from 'pg';
import { LaunchConfigService, type EffectiveLaunchConfig } from './launch-config.service';
import { LaunchDbService, acquireLaunchLock } from './launch-db.service';
import {
  COUNTER_SCOPES,
  REPORT_LIMIT_PER_IP_PER_DAY,
  REQUEST_LIMIT_PER_IP_PER_DAY,
} from './launch-counters';
import { LaunchTimelineService } from './launch-timeline.service';
import { LaunchUsageService } from './launch-usage.service';
import { GuestAuthService } from './guest-auth.service';
import { isValidUuid, utcDayKey } from './guest-token';
import {
  rankLibraryMatches,
  selectSimilarTracks,
  type MatchableTrack,
} from './library-match';
import {
  buildCompletedGenerationResponse,
  buildFailedGenerationResponse,
  buildLibraryMatchResponse,
  buildNoMatchResponse,
  buildQueuedResponse,
  degradedLibraryMessage,
  determineGenerationBlocker,
  type GenerationAssessmentInput,
} from './launch-outcome';
import {
  audioPathForTrack,
  toLaunchTrackDto,
  type LaunchDisabledReason,
  type LaunchLibraryItem,
  type LaunchRequestResponse,
  type LaunchTrackDto,
} from './launch.types';
import {
  parseIdempotencyKey,
  parseLaunchRequest,
  parseReportPayload,
} from './launch-validation';
import { RadioDirectorService } from '../director/radio-director.service';

interface LibraryTrack extends MatchableTrack {
  title: string;
  caption: string;
  durationSec: number;
  isPinned: boolean;
}

interface LibraryTrackRow {
  id: string;
  track_no: number;
  title: string;
  caption: string;
  tags: string[] | null;
  vocal_style: string | null;
  language: string;
  last_played_at: Date | string | null;
  play_count: number;
  duration_sec: string | number;
  is_pinned?: boolean | null;
}

interface PublicTrackRow {
  id: string;
  track_no: number;
  title: string;
  caption: string;
  duration_sec: string | number;
  tags: string[] | null;
  language: string;
  vocal_style: string | null;
  play_count: number;
  is_pinned: boolean | null;
  last_played_at: Date | string | null;
}

interface LaunchRequestRow {
  id: string;
  guest_token_id: string;
  idempotency_key: string | null;
  prompt: string;
  outcome: 'library_match' | 'queued' | 'no_match';
  status: string;
  degraded: boolean;
  disabled_reason: LaunchDisabledReason | null;
  track_id: string | null;
  song_request_id: string | null;
  result_json: LaunchRequestResponse;
  created_at: Date | string;
  updated_at: Date | string;
}

interface SongRequestRow {
  id: string;
  status: string;
  eta_seconds: number | null;
  error_code: string | null;
  priority: number;
  created_at: Date | string;
  result_track_id: string | null;
}

interface TrackMetaRow {
  id: string;
  title: string;
  caption: string;
  duration_sec: string | number;
}

class DirectorSubmitError extends Error {
  readonly original: unknown;
  constructor(original: unknown) {
    super('RadioDirectorService.submitSongRequest failed');
    this.name = 'DirectorSubmitError';
    this.original = original;
  }
}

function toIsoOrNull(value: Date | string | null): string | null {
  if (value === null) return null;
  const date = value instanceof Date ? value : new Date(value);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

@Injectable()
export class LaunchRequestService {
  private readonly logger = new Logger(LaunchRequestService.name);

  constructor(
    private readonly db: LaunchDbService,
    private readonly config: LaunchConfigService,
    private readonly usage: LaunchUsageService,
    private readonly timeline: LaunchTimelineService,
    private readonly auth: GuestAuthService,
    private readonly director: RadioDirectorService,
  ) {}

  private toLibraryTrack(row: LibraryTrackRow): LibraryTrack {
    return {
      id: row.id,
      trackNo: Number(row.track_no),
      title: row.title,
      caption: row.caption,
      tags: row.tags ?? [],
      vocalStyle: row.vocal_style,
      language: row.language,
      lastPlayedAt: toIsoOrNull(row.last_played_at),
      playCount: Number(row.play_count ?? 0),
      durationSec: Number(row.duration_sec),
      isPinned: row.is_pinned === true,
    };
  }

  private toLaunchLibraryItem(track: LibraryTrack): LaunchLibraryItem {
    return {
      id: track.id,
      track_no: track.trackNo,
      title: track.title,
      caption: track.caption,
      duration_sec: track.durationSec,
      tags: track.tags,
      language: track.language,
      vocal_style: track.vocalStyle,
      play_count: track.playCount,
      is_pinned: track.isPinned,
      audio_path: audioPathForTrack(track.id, 'm4a'),
      is_ai_generated: true,
    };
  }

  private toRequestTrackDto(track: {
    id: string;
    title: string;
    caption: string;
    duration_sec: string | number;
  }): LaunchTrackDto {
    return toLaunchTrackDto({
      id: track.id,
      title: track.title,
      caption: track.caption,
      duration_sec: Number(track.duration_sec),
    });
  }

  private async loadLibraryTracks(client: PoolClient): Promise<LibraryTrack[]> {
    const res = await client.query<LibraryTrackRow>(
      `SELECT t.id, t.track_no, t.title, t.caption, t.tags, t.vocal_style, t.language,
              t.last_played_at, t.play_count, t.is_pinned, t.duration_sec::float8 AS duration_sec
       FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
       WHERE t.audio_status = 'available' AND k.track_id IS NULL
       ORDER BY t.track_no ASC, t.id ASC`,
    );
    return res.rows.map((row) => this.toLibraryTrack(row));
  }

  private async insertLaunchRequest(
    client: PoolClient,
    params: {
      id: string;
      tokenId: string;
      idempotencyKey: string | null;
      prompt: string;
      outcome: 'library_match' | 'queued' | 'no_match';
      status: string;
      degraded: boolean;
      disabledReason: LaunchDisabledReason | null;
      trackId: string | null;
      songRequestId: string | null;
      response: unknown;
    },
  ): Promise<void> {
    await client.query(
      `INSERT INTO launch_requests
         ("id", "guest_token_id", "idempotency_key", "prompt", "outcome", "status", "degraded",
          "disabled_reason", "track_id", "song_request_id", "result_json")
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11::jsonb)`,
      [
        params.id,
        params.tokenId,
        params.idempotencyKey,
        params.prompt,
        params.outcome,
        params.status,
        params.degraded,
        params.disabledReason,
        params.trackId,
        params.songRequestId,
        JSON.stringify(params.response),
      ],
    );
  }

  private async findIdempotent(
    client: PoolClient,
    tokenId: string,
    idempotencyKey: string | null,
  ): Promise<LaunchRequestResponse | null> {
    if (!idempotencyKey) return null;
    const res = await client.query<LaunchRequestRow>(
      `SELECT * FROM launch_requests
       WHERE "guest_token_id" = $1 AND "idempotency_key" = $2
       LIMIT 1`,
      [tokenId, idempotencyKey],
    );
    return res.rows.length > 0 ? res.rows[0].result_json : null;
  }

  /**
   * Starts a new-request attempt in the caller's transaction. Replay and
   * feature checks precede quota; the quota increment uses the same client so
   * any later rollback also rolls back the daily counter.
   */
  private async beginNewRequestAttempt(
    client: PoolClient,
    req: Request,
    tokenId: string,
    idempotencyKey: string | null,
  ): Promise<
    | { kind: 'replay'; response: LaunchRequestResponse }
    | { kind: 'new'; effective: EffectiveLaunchConfig; txNow: number }
  > {
    await acquireLaunchLock(client);
    const replay = await this.findIdempotent(client, tokenId, idempotencyKey);
    if (replay) return { kind: 'replay', response: replay };

    const effective = await this.config.getEffective(client);
    if (!effective.runtime.flags.text_song_request.enabled) {
      throw new ForbiddenException({
        code: 'FEATURE_DISABLED',
        message: 'Text song requests are currently disabled.',
      });
    }

    const txNow = Date.now();
    const ipHash = await this.auth.hashIpForScope(req, 'request', txNow);
    const ipLimit = await this.usage.consume(
      COUNTER_SCOPES.requestIp,
      ipHash,
      REQUEST_LIMIT_PER_IP_PER_DAY,
      txNow,
      client,
    );
    if (!ipLimit.allowed) {
      throw new HttpException(
        {
          code: 'IP_RATE_LIMITED',
          message: 'Too many song requests from this network today. Please try again tomorrow.',
        },
        429,
      );
    }
    return { kind: 'new', effective, txNow };
  }

  private async libraryMatchTx(
    client: PoolClient,
    params: {
      nowMs: number;
      tokenId: string;
      launchRequestId: string;
      prompt: string;
      track: LibraryTrack;
      degraded: boolean;
      disabledReason: LaunchDisabledReason | null;
      message: string;
      idempotencyKey: string | null;
      songRequestId: string | null;
    },
  ): Promise<LaunchRequestResponse> {
    // The launch_requests row must exist before launch_upcoming references it
    // (FK launch_upcoming_request_id_fkey). All writes share the caller's tx.
    await this.insertLaunchRequest(client, {
      id: params.launchRequestId,
      tokenId: params.tokenId,
      idempotencyKey: params.idempotencyKey,
      prompt: params.prompt,
      outcome: 'library_match',
      status: 'pending',
      degraded: params.degraded,
      disabledReason: params.disabledReason,
      trackId: params.track.id,
      songRequestId: params.songRequestId,
      response: {},
    });
    const { upcomingId } = await this.timeline.enqueueUpcomingAndReschedule(client, {
      trackId: params.track.id,
      requestId: params.launchRequestId,
      songRequestId: params.songRequestId,
      source: 'library_match',
      nowMs: params.nowMs,
    });
    const placement = await this.timeline.getUpcomingPlacement(client, {
      upcomingId,
      nowMs: params.nowMs,
    });
    const response = buildLibraryMatchResponse({
      requestId: params.launchRequestId,
      prompt: params.prompt,
      track: this.toRequestTrackDto({
        id: params.track.id,
        title: params.track.title,
        caption: params.track.caption,
        duration_sec: params.track.durationSec,
      }),
      degraded: params.degraded,
      disabledReason: params.disabledReason,
      queuePosition: placement.queuePosition ?? 1,
      scheduledStartAtMs: placement.scheduledStartAtMs,
      nowMs: params.nowMs,
      message: params.message,
    });
    await client.query(
      `UPDATE launch_requests
         SET "status" = 'scheduled', "result_json" = $2::jsonb, "updated_at" = now()
       WHERE "id" = $1`,
      [params.launchRequestId, JSON.stringify(response)],
    );
    return response;
  }

  /**
   * No acceptable semantic match and live generation cannot be used: prefer
   * another semantic library match, otherwise return no_match with up to three
   * closest real library tracks (never a random least-played selection).
   * Stays inside the caller's serialized transaction.
   */
  private async degradeFallbackTx(
    client: PoolClient,
    params: {
      nowMs: number;
      tokenId: string;
      launchRequestId: string;
      prompt: string;
      idempotencyKey: string | null;
      blocker: LaunchDisabledReason;
    },
  ): Promise<LaunchRequestResponse> {
    const library = await this.loadLibraryTracks(client);
    const ranked = rankLibraryMatches(library, params.prompt);
    if (ranked.length > 0) {
      const upcomingIds = new Set(await this.timeline.getUpcomingTrackIds(client));
      const chosen = ranked.find((entry) => !upcomingIds.has(entry.track.id)) ?? ranked[0];
      return this.libraryMatchTx(client, {
        nowMs: params.nowMs,
        tokenId: params.tokenId,
        launchRequestId: params.launchRequestId,
        prompt: params.prompt,
        track: chosen.track,
        degraded: true,
        disabledReason: params.blocker,
        message: degradedLibraryMessage(params.blocker),
        idempotencyKey: params.idempotencyKey,
        songRequestId: null,
      });
    }

    const similarTracks =
      library.length > 0
        ? (
            await this.selectSimilarTrackDtos(client, library, params.prompt, params.nowMs)
          )
        : [];
    const reason: LaunchDisabledReason = library.length === 0 ? 'NO_LIBRARY_TRACKS' : params.blocker;
    const response = buildNoMatchResponse({
      requestId: params.launchRequestId,
      disabledReason: reason,
      message:
        library.length === 0
          ? 'The music library is empty right now and live generation is unavailable. Please try again later.'
          : 'No matching track was found in the library. Try one of the suggested tracks instead.',
      similarTracks,
    });
    await this.insertLaunchRequest(client, {
      id: params.launchRequestId,
      tokenId: params.tokenId,
      idempotencyKey: params.idempotencyKey,
      prompt: params.prompt,
      outcome: 'no_match',
      status: 'no_match',
      degraded: true,
      disabledReason: reason,
      trackId: null,
      songRequestId: null,
      response,
    });
    return response;
  }

  private async selectSimilarTrackDtos(
    client: PoolClient,
    library: readonly LibraryTrack[],
    prompt: string,
    nowMs: number,
  ): Promise<LaunchTrackDto[]> {
    const recentIds = await this.timeline.getRecentTrackIds(client, nowMs, 8);
    const upcomingIds = await this.timeline.getUpcomingTrackIds(client);
    const excluded = new Set<string>([...recentIds, ...upcomingIds]);
    return selectSimilarTracks(library, prompt, { excludeIds: excluded, limit: 3 }).map((track) =>
      this.toRequestTrackDto({
        id: track.id,
        title: track.title,
        caption: track.caption,
        duration_sec: track.durationSec,
      }),
    );
  }

  async createRequest(
    req: Request,
    guest: { tokenId: string },
    body: unknown,
  ): Promise<LaunchRequestResponse> {
    const rawIdempotencyKey = req.header('idempotency-key') ?? undefined;
    const idempotencyParsed = parseIdempotencyKey(rawIdempotencyKey);
    if (!idempotencyParsed.ok) {
      throw new UnprocessableEntityException({
        code: idempotencyParsed.code,
        message: idempotencyParsed.message,
      });
    }
    const idempotencyKey = idempotencyParsed.value;

    // Pure input validation/content filtering happens before any quota touch.
    const parsed = parseLaunchRequest(body);
    if (!parsed.ok) {
      throw new UnprocessableEntityException({ code: parsed.code, message: parsed.message });
    }
    const input = parsed.value;
    const launchRequestId = randomUUID();
    const tokenId = guest.tokenId;

    try {
      return await this.db.withTransaction(async (client) => {
        const attempt = await this.beginNewRequestAttempt(
          client,
          req,
          tokenId,
          idempotencyKey,
        );
        if (attempt.kind === 'replay') return attempt.response;
        const { effective, txNow } = attempt;

        // Direct library selection: { track_id: uuid } schedules that exact
        // available, non-taken-down track through the same next-slot path.
        if (input.kind === 'track') {
          const trackRes = await client.query<LibraryTrackRow>(
            `SELECT t.id, t.track_no, t.title, t.caption, t.tags, t.vocal_style, t.language,
                    t.last_played_at, t.play_count, t.is_pinned, t.duration_sec::float8 AS duration_sec
             FROM tracks t
             LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
             WHERE t.id = $1 AND t.audio_status = 'available' AND k.track_id IS NULL`,
            [input.trackId],
          );
          const selectedRow = trackRes.rows[0];
          if (!selectedRow) {
            throw new NotFoundException({
              code: 'TRACK_NOT_FOUND',
              message: 'That track is not available right now.',
            });
          }
          return this.libraryMatchTx(client, {
            nowMs: txNow,
            tokenId,
            launchRequestId,
            prompt: input.prompt,
            track: this.toLibraryTrack(selectedRow),
            degraded: false,
            disabledReason: null,
            message: 'Scheduled the requested track as the next available track.',
            idempotencyKey,
            songRequestId: null,
          });
        }

        const library = await this.loadLibraryTracks(client);
        const recentIds = await this.timeline.getRecentTrackIds(client, txNow, 8);
        const upcomingTrackIds = await this.timeline.getUpcomingTrackIds(client);
        const excluded = new Set<string>([...recentIds, ...upcomingTrackIds]);
        const ranked = rankLibraryMatches(
          library.filter((track) => !excluded.has(track.id)),
          input.prompt,
        );

        // Step 3: library keyword / CJK bigram match -> next available slot.
        if (ranked.length > 0) {
          return this.libraryMatchTx(client, {
            nowMs: txNow,
            tokenId,
            launchRequestId,
            prompt: input.prompt,
            track: ranked[0].track,
            degraded: false,
            disabledReason: null,
            message: 'Matched in the library and scheduled as the next available track.',
            idempotencyKey,
            songRequestId: null,
          });
        }

        // Step 4: live generation conditions, all re-evaluated server-side.
        const live = effective.runtime.flags.live_song_generation;
        const workerOnline = await this.config.isWorkerOnline(client);
        const activeForTokenRes = await client.query<{ count: number }>(
          `SELECT count(*)::int AS count FROM song_requests
           WHERE "requester_session_id" = $1 AND "status" IN ('queued', 'generating')`,
          [`guest:${tokenId}`],
        );
        const activeForToken = Number(activeForTokenRes.rows[0]?.count ?? 0);
        const queueDepthRes = await client.query<{ count: number }>(
          `SELECT count(*)::int AS count FROM song_requests
           WHERE "requester_session_id" LIKE 'guest:%' AND "status" IN ('queued', 'generating')`,
        );
        const queueDepth = Number(queueDepthRes.rows[0]?.count ?? 0);

        const baseAssessment: GenerationAssessmentInput = {
          flags: effective.runtime.flags,
          killSwitch: effective.runtime.kill_switch,
          workerOnline,
          queueDepth,
          activeGenerationExists: activeForToken > 0,
        };
        let blocker = determineGenerationBlocker(baseAssessment);
        if (!blocker) {
          const globalRes = await this.usage.consume(
            COUNTER_SCOPES.globalLiveGeneration,
            'global',
            live.max_global_per_day,
            txNow,
            client,
          );
          if (!globalRes.allowed) {
            blocker = 'GLOBAL_QUOTA_EXHAUSTED';
          } else {
            const tokenRes = await this.usage.consume(
              COUNTER_SCOPES.tokenLiveGeneration,
              tokenId,
              live.max_per_token_per_day,
              txNow,
              client,
            );
            if (!tokenRes.allowed) {
              await this.usage.release(
                COUNTER_SCOPES.globalLiveGeneration,
                'global',
                txNow,
                client,
              );
              blocker = 'TOKEN_QUOTA_EXHAUSTED';
            }
          }
        }

        if (blocker) {
          return this.degradeFallbackTx(client, {
            nowMs: txNow,
            tokenId,
            launchRequestId,
            prompt: input.prompt,
            idempotencyKey,
            blocker,
          });
        }

        // Step 4 (continued): atomically reserved; enqueue real generation.
        let directorResult;
        try {
          directorResult = await this.director.submitSongRequest({
            roomSlug: 'main',
            sessionId: `guest:${tokenId}`,
            sourceType: 'text',
            prompt: input.prompt,
            lyrics: input.lyrics ?? undefined,
            requestedTitle: input.title ?? undefined,
            vocalStyle: input.vocalStyle ?? undefined,
            language: input.language ?? undefined,
            targetDurationSec: input.targetDurationSec,
            waitPolicy: input.waitPolicy,
          });
        } catch (err) {
          throw new DirectorSubmitError(err);
        }

        if (directorResult.outcome === 'cache_hit' && directorResult.reused_track) {
          // Nothing was generated, so release the live-generation reservations.
          await this.usage.release(COUNTER_SCOPES.globalLiveGeneration, 'global', txNow, client);
          await this.usage.release(COUNTER_SCOPES.tokenLiveGeneration, tokenId, txNow, client);
          const reused = directorResult.reused_track;
          const cachedTrack: LibraryTrack = {
            id: reused.id,
            trackNo: reused.track_no,
            title: reused.title,
            caption: reused.caption,
            tags: reused.tags,
            vocalStyle: reused.vocal_style,
            language: reused.language,
            lastPlayedAt: reused.last_played_at,
            playCount: reused.play_count,
            durationSec: reused.duration_sec,
            isPinned: reused.is_pinned === true,
          };
          return this.libraryMatchTx(client, {
            nowMs: txNow,
            tokenId,
            launchRequestId,
            prompt: input.prompt,
            track: cachedTrack,
            degraded: false,
            disabledReason: null,
            message: 'Matched an existing generated track in the library and scheduled it next.',
            idempotencyKey,
            songRequestId: null,
          });
        }

        if (directorResult.outcome === 'queued' && directorResult.request) {
          const songReq = directorResult.request;
          const state: 'queued' | 'generating' = songReq.status === 'generating' ? 'generating' : 'queued';
          const queuePosition = songReq.queue_position ?? 1;
          const etaSeconds = songReq.eta_seconds ?? live.eta_sec;
          const response = buildQueuedResponse({
            requestId: launchRequestId,
            prompt: input.prompt,
            state,
            queuePosition,
            etaSeconds,
          });
          await this.insertLaunchRequest(client, {
            id: launchRequestId,
            tokenId,
            idempotencyKey,
            prompt: input.prompt,
            outcome: 'queued',
            status: state,
            degraded: false,
            disabledReason: null,
            trackId: null,
            songRequestId: songReq.id,
            response,
          });
          return response;
        }

        throw new DirectorSubmitError(new Error('Unexpected RadioDirectorService outcome'));
      });
    } catch (err) {
      if (err instanceof DirectorSubmitError) {
        const original = err.original;
        const code =
          original instanceof HttpException && isPlainRecord(original.getResponse())
            ? (original.getResponse() as Record<string, unknown>).code
            : null;
        this.logger.warn(
          `Director submit failed for launch request ${launchRequestId} (${String(code ?? 'unknown')}): ${original instanceof Error ? original.message : String(original)}`,
        );
        const blocker: LaunchDisabledReason =
          code === 'SESSION_ACTIVE_REQUEST_LIMIT' ? 'ACTIVE_GENERATION_EXISTS' : 'LIVE_GENERATION_DISABLED';
        // The transaction rolled back (including quota reservations); record a
        // degraded fallback in a fresh transaction instead of charging quota.
        return await this.db.withTransaction(async (client) => {
          const attempt = await this.beginNewRequestAttempt(
            client,
            req,
            tokenId,
            idempotencyKey,
          );
          if (attempt.kind === 'replay') return attempt.response;
          return this.degradeFallbackTx(client, {
            nowMs: attempt.txNow,
            tokenId,
            launchRequestId,
            prompt: input.prompt,
            idempotencyKey,
            blocker,
          });
        });
      }
      throw err;
    }
  }

  async getRequest(
    guest: { tokenId: string },
    requestId: string,
  ): Promise<LaunchRequestResponse> {
    if (!isValidUuid(requestId)) {
      throw new NotFoundException({ code: 'REQUEST_NOT_FOUND', message: 'Song request not found' });
    }
    const rows = await this.db.query<LaunchRequestRow>(
      'SELECT * FROM launch_requests WHERE "id" = $1 AND "guest_token_id" = $2',
      [requestId, guest.tokenId],
    );
    if (rows.length === 0) {
      throw new NotFoundException({ code: 'REQUEST_NOT_FOUND', message: 'Song request not found' });
    }
    const row = rows[0];
    const nowMs = Date.now();

    if (row.outcome === 'queued' && row.song_request_id) {
      const songRes = await this.db.query<SongRequestRow>(
        `SELECT "id", "status", "eta_seconds", "error_code", "priority", "created_at", "result_track_id"
         FROM song_requests WHERE "id" = $1`,
        [row.song_request_id],
      );
      if (songRes.length === 0) return row.result_json;
      const songReq = songRes[0];
      if (songReq.status === 'queued' || songReq.status === 'generating') {
        const aheadRes = await this.db.query<{ count: number }>(
          `SELECT count(*)::int AS count FROM song_requests
           WHERE "status" IN ('queued', 'generating')
             AND "requester_session_id" LIKE 'guest:%'
             AND ("priority" > $1 OR ("priority" = $1 AND "created_at" < $2))`,
          [songReq.priority, songReq.created_at],
        );
        const queuePosition = Number(aheadRes[0]?.count ?? 0) + 1;
        const liveEta = (await this.config.getEffective()).runtime.flags.live_song_generation.eta_sec;
        return buildQueuedResponse({
          requestId: row.id,
          prompt: row.prompt,
          state: songReq.status,
          queuePosition,
          etaSeconds: songReq.eta_seconds ?? liveEta,
        });
      }
      if (songReq.status === 'ready' || songReq.status === 'playing' || songReq.status === 'played') {
        const trackId = row.track_id ?? songReq.result_track_id;
        if (trackId) {
          const trackRes = await this.db.query<TrackMetaRow>(
            'SELECT "id", "title", "caption", "duration_sec"::float8 AS duration_sec FROM tracks WHERE "id" = $1',
            [trackId],
          );
          if (trackRes.length > 0) {
            const placement = await this.timeline.getUpcomingPlacement(this.db.pool, {
              requestId: row.id,
              nowMs,
            });
            return buildCompletedGenerationResponse({
              requestId: row.id,
              prompt: row.prompt,
              track: this.toRequestTrackDto(trackRes[0]),
              queuePosition: placement.queuePosition,
              scheduledStartAtMs: placement.scheduledStartAtMs,
              nowMs,
            });
          }
        }
        return row.result_json;
      }
      return buildFailedGenerationResponse({
        requestId: row.id,
        prompt: row.prompt,
        errorCode: songReq.error_code,
      });
    }

    if (row.outcome === 'library_match') {
      const placement = await this.timeline.getUpcomingPlacement(this.db.pool, {
        requestId: row.id,
        nowMs,
      });
      if (placement.queuePosition !== null) {
        const stored = row.result_json;
        const etaSeconds =
          placement.scheduledStartAtMs === null
            ? null
            : Math.max(0, Math.ceil((placement.scheduledStartAtMs - nowMs) / 1000));
        return {
          ...stored,
          queue_position: placement.queuePosition,
          eta_seconds: etaSeconds,
          scheduled_start_at_ms: placement.scheduledStartAtMs,
          request: stored.request
            ? {
                ...stored.request,
                status: 'scheduled',
                queue_position: placement.queuePosition,
                eta_seconds: etaSeconds,
              }
            : stored.request,
        };
      }
      return row.result_json;
    }
    return row.result_json;
  }

  async createReport(req: Request, body: unknown): Promise<{ id: string; status: 'received'; created_at: string }> {
    const parsed = parseReportPayload(body);
    if (!parsed.ok) {
      throw new UnprocessableEntityException({ code: parsed.code, message: parsed.message });
    }
    const nowMs = Date.now();
    const guest = this.auth.optionalGuest(req, nowMs);
    return await this.db.withTransaction(async (client) => {
      if (parsed.value.trackId !== null) {
        const track = await client.query<{ id: string }>(
          'SELECT "id" FROM tracks WHERE "id" = $1 LIMIT 1',
          [parsed.value.trackId],
        );
        if (track.rows.length === 0) {
          throw new NotFoundException({
            code: 'REPORT_TARGET_NOT_FOUND',
            message: 'Reported track not found.',
          });
        }
      }
      if (parsed.value.requestId !== null) {
        const launchRequest = await client.query<{ id: string }>(
          'SELECT "id" FROM launch_requests WHERE "id" = $1 LIMIT 1',
          [parsed.value.requestId],
        );
        if (launchRequest.rows.length === 0) {
          throw new NotFoundException({
            code: 'REPORT_TARGET_NOT_FOUND',
            message: 'Reported request not found.',
          });
        }
      }

      const ipHash = await this.auth.hashIpForScope(req, 'report', nowMs);
      const limit = await this.usage.consume(
        COUNTER_SCOPES.reportIp,
        ipHash,
        REPORT_LIMIT_PER_IP_PER_DAY,
        nowMs,
        client,
      );
      if (!limit.allowed) {
        throw new HttpException(
          {
            code: 'REPORT_RATE_LIMITED',
            message: 'Too many reports from this network today. Please try again tomorrow.',
          },
          429,
        );
      }
      const inserted = await client.query<{ id: string; created_at: Date | string }>(
        `INSERT INTO launch_reports ("track_id", "request_id", "reason", "details", "guest_token_id", "status")
         VALUES ($1, $2, $3, $4, $5, 'received')
         RETURNING "id", "created_at"`,
        [
          parsed.value.trackId,
          parsed.value.requestId,
          parsed.value.reason,
          parsed.value.details,
          guest.tokenId,
        ],
      );
      const row = inserted.rows[0];
      if (!row) throw new Error('Report insert returned no row');
      return {
        id: row.id,
        status: 'received' as const,
        created_at: new Date(row.created_at).toISOString(),
      };
    });
  }

  async listLibrary(query: {
    q?: string;
    limit?: string;
    offset?: string;
  }): Promise<{ items: LaunchLibraryItem[]; total: number }> {
    const effective = await this.config.getEffective();
    if (!effective.runtime.flags.library_browse.enabled) {
      throw new ForbiddenException({
        code: 'FEATURE_DISABLED',
        message: 'Library browsing is currently disabled.',
      });
    }

    let limit = 50;
    if (query.limit !== undefined && query.limit !== '') {
      if (!/^\d+$/.test(query.limit)) {
        throw new UnprocessableEntityException({ code: 'INVALID_QUERY', message: 'limit must be an integer' });
      }
      limit = Number(query.limit);
      if (limit < 1 || limit > 100) {
        throw new UnprocessableEntityException({ code: 'INVALID_QUERY', message: 'limit must be between 1 and 100' });
      }
    }
    let offset = 0;
    if (query.offset !== undefined && query.offset !== '') {
      if (!/^\d+$/.test(query.offset)) {
        throw new UnprocessableEntityException({ code: 'INVALID_QUERY', message: 'offset must be an integer' });
      }
      offset = Number(query.offset);
      if (offset < 0 || offset > 1_000_000) {
        throw new UnprocessableEntityException({ code: 'INVALID_QUERY', message: 'offset is out of range' });
      }
    }
    const rawQuery = (query.q ?? '').trim();
    if ([...rawQuery].length > 200) {
      throw new UnprocessableEntityException({ code: 'INVALID_QUERY', message: 'q must be at most 200 characters' });
    }

    const publicSelect = `SELECT t.id, t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec,
            t.tags, t.language, t.vocal_style, t.play_count, t.is_pinned, t.last_played_at
     FROM tracks t
     LEFT JOIN launch_track_takedowns k ON k.track_id = t.id`;

    if (rawQuery.length > 0) {
      // Semantic library search shares the request matcher: synonyms,
      // controlled vocabulary and ranking over title/caption/tags/vocal/language.
      const allRows = await this.db.query<PublicTrackRow>(
        `${publicSelect}
         WHERE t.audio_status = 'available' AND k.track_id IS NULL
         ORDER BY t.track_no ASC, t.id ASC`,
      );
      const ranked = rankLibraryMatches(
        allRows.map((row) => this.toLibraryTrack(row)),
        rawQuery,
      );
      const total = ranked.length;
      const items = ranked
        .slice(offset, offset + limit)
        .map((entry) => this.toLaunchLibraryItem(entry.track));
      return { items, total };
    }

    const totalRes = await this.db.query<{ total: number }>(
      `SELECT count(*)::int AS total
       FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
       WHERE t.audio_status = 'available' AND k.track_id IS NULL`,
    );
    const total = Number(totalRes[0]?.total ?? 0);

    const dataRes = await this.db.query<PublicTrackRow>(
      `${publicSelect}
       WHERE t.audio_status = 'available' AND k.track_id IS NULL
       ORDER BY t.track_no ASC, t.id ASC
       LIMIT $1 OFFSET $2`,
      [limit, offset],
    );
    const items = dataRes.map((row) => this.toLaunchLibraryItem(this.toLibraryTrack(row)));
    return { items, total };
  }

  /** Share landing metadata for a single available, non-taken-down track. */
  async getPublicTrack(trackId: string): Promise<{ schema_version: 1; track: LaunchLibraryItem }> {
    if (!isValidUuid(trackId)) {
      throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: 'Track not found' });
    }
    const effective = await this.config.getEffective();
    if (!effective.runtime.flags.library_browse.enabled) {
      throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: 'Track not found' });
    }
    const rows = await this.db.query<PublicTrackRow>(
      `SELECT t.id, t.track_no, t.title, t.caption, t.duration_sec::float8 AS duration_sec,
              t.tags, t.language, t.vocal_style, t.play_count, t.is_pinned, t.last_played_at
       FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
       WHERE t.id = $1 AND t.audio_status = 'available' AND k.track_id IS NULL
       LIMIT 1`,
      [trackId],
    );
    const row = rows[0];
    if (!row) {
      throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: 'Track not found' });
    }
    return { schema_version: 1, track: this.toLaunchLibraryItem(this.toLibraryTrack(row)) };
  }
}
