jest.mock('@nestjs/common', () => {
  class HttpException extends Error {
    constructor(private readonly exceptionResponse: unknown, private readonly status: number) {
      super(typeof exceptionResponse === 'string' ? exceptionResponse : 'HttpException');
    }
    getStatus(): number {
      return this.status;
    }
    getResponse(): unknown {
      return this.exceptionResponse;
    }
  }
  class NotFoundException extends HttpException {
    constructor(response: unknown) {
      super(response, 404);
    }
  }
  class ForbiddenException extends HttpException {
    constructor(response: unknown) {
      super(response, 403);
    }
  }
  class UnprocessableEntityException extends HttpException {
    constructor(response: unknown) {
      super(response, 422);
    }
  }
  class ConflictException extends HttpException {
    constructor(response: unknown) {
      super(response, 409);
    }
  }
  const Injectable = () => (target: unknown) => target;
  class Logger {
    log(): void {}
    warn(): void {}
    error(): void {}
    debug(): void {}
  }
  return {
    HttpException,
    NotFoundException,
    ForbiddenException,
    UnprocessableEntityException,
    ConflictException,
    Injectable,
    Logger,
  };
});
jest.mock('./launch-config.service', () => ({ LaunchConfigService: class {} }));
jest.mock('./launch-db.service', () => ({ LaunchDbService: class {}, acquireLaunchLock: async () => undefined }));
jest.mock('./launch-usage.service', () => ({ LaunchUsageService: class {} }));
jest.mock('./launch-timeline.service', () => ({ LaunchTimelineService: class {} }));
jest.mock('./guest-auth.service', () => ({ GuestAuthService: class {} }));
jest.mock('../director/radio-director.service', () => ({ RadioDirectorService: class {} }));
import { HttpException } from '@nestjs/common';
import type { Request } from 'express';
import type { PoolClient } from 'pg';
import { createDefaultRuntimeConfig } from './launch-config';
import { LaunchRequestService } from './launch-request.service';
import type { LaunchRuntimeConfig } from './launch-config';
import type { LaunchRequestResponse } from './launch.types';

const TOKEN_ID = '11111111-1111-4111-8111-111111111111';
const TRACK_A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const TRACK_B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const TRACK_C = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const TRACK_D = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const TRACK_E = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

interface FakeTrack {
  id: string;
  trackNo: number;
  title: string;
  caption: string;
  tags: string[];
  vocalStyle: string | null;
  language: string;
  lastPlayedAt: string | null;
  playCount: number;
  durationSec: number;
  audioStatus: 'available' | 'evicted' | 'pending';
  isPinned: boolean;
}

interface FakeLaunchRequest {
  id: string;
  guest_token_id: string;
  idempotency_key: string | null;
  prompt: string;
  outcome: 'library_match' | 'queued' | 'no_match';
  status: string;
  degraded: boolean;
  disabled_reason: string | null;
  track_id: string | null;
  song_request_id: string | null;
  result_json: LaunchRequestResponse;
}

function fakeTrack(overrides: Partial<FakeTrack> & { id: string }): FakeTrack {
  return {
    trackNo: 1,
    title: 'Untitled',
    caption: 'A quiet piece.',
    tags: [],
    vocalStyle: null,
    language: 'en',
    lastPlayedAt: null,
    playCount: 0,
    durationSec: 180,
    audioStatus: 'available',
    isPinned: false,
    ...overrides,
  };
}

class FakeDb {
  tracks: FakeTrack[] = [];
  takedowns = new Set<string>();
  launchRequests: FakeLaunchRequest[] = [];
  pool = { query: (text: string, params?: unknown[]) => this.query(text, params) };
  client = { query: (text: string, params?: unknown[]) => this.clientQuery(text, params ?? []) };

  async withTransaction<T>(fn: (client: PoolClient) => Promise<T>): Promise<T> {
    return fn(this.client as unknown as PoolClient);
  }

  add(track: FakeTrack): FakeTrack {
    this.tracks.push(track);
    return track;
  }

  private row(track: FakeTrack): Record<string, unknown> {
    return {
      id: track.id,
      track_no: track.trackNo,
      title: track.title,
      caption: track.caption,
      tags: track.tags,
      vocal_style: track.vocalStyle,
      language: track.language,
      last_played_at: track.lastPlayedAt,
      play_count: track.playCount,
      duration_sec: track.durationSec,
      is_pinned: track.isPinned,
      lyrics: null,
    };
  }

  private availableTracks(): FakeTrack[] {
    return this.tracks
      .filter((t) => t.audioStatus === 'available' && !this.takedowns.has(t.id))
      .sort((a, b) => a.trackNo - b.trackNo || (a.id < b.id ? -1 : 1));
  }

  async query<R = Record<string, unknown>>(text: string, params: unknown[] = []): Promise<R[]> {
    const sql = text.replace(/\s+/g, ' ').trim();
    if (sql.startsWith('SELECT count(*)::int AS total')) {
      return [{ total: this.availableTracks().length }] as unknown as R[];
    }
    const detail = /WHERE t\.id = \$1 AND t\.audio_status = 'available' AND k\.track_id IS NULL/.test(sql);
    if (detail) {
      const track = this.availableTracks().find((t) => t.id === params[0]);
      return track ? ([this.row(track)] as unknown as R[]) : [];
    }
    if (sql.includes('ORDER BY t.track_no ASC, t.id ASC LIMIT $1 OFFSET $2')) {
      const offset = Number(params[1] ?? 0);
      const limit = Number(params[0] ?? 50);
      return this.availableTracks().slice(offset, offset + limit).map((t) => this.row(t)) as unknown as R[];
    }
    if (sql.includes("WHERE t.audio_status = 'available' AND k.track_id IS NULL ORDER BY t.track_no ASC, t.id ASC")) {
      return this.availableTracks().map((t) => this.row(t)) as unknown as R[];
    }
    throw new Error(`Unexpected db.query: ${sql}`);
  }

  private clientQuery(text: string, params: unknown[]): { rows: unknown[] } {
    const sql = text.replace(/\s+/g, ' ').trim();
    if (sql.startsWith('SELECT pg_advisory_xact_lock')) return { rows: [] };
    if (sql.includes('FROM song_requests') && sql.includes('count(*)::int AS count')) {
      return { rows: [{ count: 0 }] };
    }
    if (sql.includes('FROM launch_requests') && sql.includes('"idempotency_key" = $2')) {
      return {
        rows: this.launchRequests.filter(
          (r) => r.guest_token_id === params[0] && r.idempotency_key === params[1],
        ),
      };
    }
    if (sql.startsWith('INSERT INTO launch_requests')) {
      this.launchRequests.push({
        id: String(params[0]),
        guest_token_id: String(params[1]),
        idempotency_key: params[2] === null ? null : String(params[2]),
        prompt: String(params[3]),
        outcome: params[4] as FakeLaunchRequest['outcome'],
        status: String(params[5]),
        degraded: params[6] === true,
        disabled_reason: params[7] === null ? null : String(params[7]),
        track_id: params[8] === null ? null : String(params[8]),
        song_request_id: params[9] === null ? null : String(params[9]),
        result_json: JSON.parse(String(params[10])) as LaunchRequestResponse,
      });
      return { rows: [] };
    }
    if (sql.startsWith('UPDATE launch_requests SET "status" = \'scheduled\'')) {
      const row = this.launchRequests.find((r) => r.id === params[0]);
      if (!row) throw new Error('launch request row missing');
      row.status = 'scheduled';
      row.result_json = JSON.parse(String(params[1])) as LaunchRequestResponse;
      return { rows: [] };
    }
    if (sql.includes('LEFT JOIN launch_track_takedowns k') && sql.includes('WHERE t.id = $1 AND t.audio_status')) {
      const track = this.availableTracks().find((t) => t.id === params[0]);
      return { rows: track ? [this.row(track)] : [] };
    }
    if (sql.includes('LEFT JOIN launch_track_takedowns k') && sql.includes('ORDER BY t.track_no ASC, t.id ASC')) {
      return { rows: this.availableTracks().map((t) => this.row(t)) };
    }
    throw new Error(`Unexpected client query: ${sql}`);
  }
}

interface SetupOptions {
  runtime?: LaunchRuntimeConfig;
  workerOnline?: boolean;
  usageAllowed?: boolean;
}

function setup(options: SetupOptions = {}) {
  const db = new FakeDb();
  const runtime = options.runtime ?? createDefaultRuntimeConfig();
  const upcoming: Array<{ id: string; trackId: string }> = [];
  let recentIds: string[] = [];
  const timeline = {
    async enqueueUpcomingAndReschedule(_client: unknown, params: { trackId: string }) {
      const id = `up-${upcoming.length + 1}`;
      upcoming.push({ id, trackId: params.trackId });
      return { upcomingId: id, scheduleVersion: upcoming.length };
    },
    async getUpcomingPlacement(_client: unknown, params: { upcomingId?: string | null; nowMs: number }) {
      const idx = upcoming.findIndex((u) => u.id === params.upcomingId);
      return {
        queuePosition: idx >= 0 ? idx + 1 : null,
        scheduledStartAtMs: idx >= 0 ? params.nowMs + 60_000 : null,
      };
    },
    async getUpcomingTrackIds() {
      return upcoming.map((u) => u.trackId);
    },
    async getRecentTrackIds() {
      return [...recentIds];
    },
  };
  const usage = {
    calls: [] as string[],
    clients: [] as unknown[],
    allowed: options.usageAllowed ?? true,
    async consume(scope: string, _subject: string, _limit: number, _nowMs: number, client?: unknown) {
      this.calls.push(scope);
      this.clients.push(client);
      return { allowed: this.allowed };
    },
    async release() {
      return undefined;
    },
  };
  const config = {
    async isWorkerOnline() {
      return options.workerOnline ?? false;
    },
    async getEffective() {
      return {
        runtime,
        flagsVersion: 1,
        workerOnline: options.workerOnline ?? false,
        modelProvider: 'ace_music_v1_flash' as const,
      };
    },
  };
  const director = {
    submissions: [] as unknown[],
    async submitSongRequest(input: unknown) {
      this.submissions.push(input);
      return {
        outcome: 'queued' as const,
        request: { id: 'song-request-1', status: 'queued', queue_position: 1, eta_seconds: 45 },
      };
    },
  };
  const auth = {
    async hashIpForScope() {
      return 'ip-hash';
    },
  };
  const service = new LaunchRequestService(
    db as never,
    config as never,
    usage as never,
    timeline as never,
    auth as never,
    director as never,
  );
  return {
    service,
    db,
    timeline,
    usage,
    config,
    runtime,
    director,
    upcoming,
    setRecent(ids: string[]) {
      recentIds = ids;
    },
  };
}

function request(idempotencyKey?: string): Request {
  return {
    header(name: string) {
      return name.toLowerCase() === 'idempotency-key' ? idempotencyKey : undefined;
    },
  } as unknown as Request;
}

const guest = { tokenId: TOKEN_ID };

async function expectHttpError(promise: Promise<unknown>, status: number, code: string): Promise<void> {
  try {
    await promise;
    throw new Error('Expected an HttpException');
  } catch (error) {
    expect(error).toBeInstanceOf(HttpException);
    const http = error as HttpException;
    expect(http.getStatus()).toBe(status);
    expect(http.getResponse()).toMatchObject({ code });
  }
}

describe('LaunchRequestService direct { track_id } requests', () => {
  it('schedules an available track as the next slot with a normal library_match DTO', async () => {
    const { service, db, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 4, title: 'Warm Cup', caption: 'Morning coffee folk.', tags: ['morning'] }));
    const res = await service.createRequest(request(), guest, { track_id: TRACK_A });
    expect(res).toMatchObject({
      schema_version: 1,
      outcome: 'library_match',
      degraded: false,
      disabled_reason: null,
      track: {
        id: TRACK_A,
        title: 'Warm Cup',
        caption: 'Morning coffee folk.',
        duration_sec: 180,
        audio_path: `/tracks/${TRACK_A}.m4a`,
        is_ai_generated: true,
      },
      queue_position: 1,
      eta_seconds: 60,
      similar_tracks: [],
    });
    expect(res.request).toMatchObject({ id: res.request_id, status: 'scheduled', prompt: '' });
    expect(upcoming).toEqual([{ id: 'up-1', trackId: TRACK_A }]);
    expect(db.launchRequests).toHaveLength(1);
    expect(db.launchRequests[0]).toMatchObject({
      guest_token_id: TOKEN_ID,
      outcome: 'library_match',
      status: 'scheduled',
      degraded: false,
      track_id: TRACK_A,
    });
  });

  it('stores an optional prompt on direct requests and ignores it for matching', async () => {
    const { service, db } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Night Bus', caption: 'Synthwave drive.' }));
    const res = await service.createRequest(request(), guest, {
      track_id: TRACK_A,
      prompt: '  completely different request zzz  ',
    });
    expect(res.outcome).toBe('library_match');
    expect(res.track?.id).toBe(TRACK_A);
    expect(db.launchRequests[0].prompt).toBe('completely different request zzz');
  });

  it('rejects unknown, taken-down and unavailable tracks with 404 TRACK_NOT_FOUND', async () => {
    const { service, db, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, audioStatus: 'evicted' }));
    db.add(fakeTrack({ id: TRACK_B, trackNo: 2 }));
    db.takedowns.add(TRACK_B);
    await expectHttpError(service.createRequest(request(), guest, { track_id: TRACK_C }), 404, 'TRACK_NOT_FOUND');
    await expectHttpError(service.createRequest(request(), guest, { track_id: TRACK_A }), 404, 'TRACK_NOT_FOUND');
    await expectHttpError(service.createRequest(request(), guest, { track_id: TRACK_B }), 404, 'TRACK_NOT_FOUND');
    expect(upcoming).toEqual([]);
    expect(db.launchRequests).toEqual([]);
  });

  it('rejects a malformed track_id UUID with 422 INVALID_REQUEST', async () => {
    const { service } = setup();
    await expectHttpError(service.createRequest(request(), guest, { track_id: 'nope' }), 422, 'INVALID_REQUEST');
  });

  it('honors the text_song_request feature flag and per-IP limit for direct requests', async () => {
    const disabled = setup();
    disabled.runtime.flags.text_song_request.enabled = false;
    disabled.db.add(fakeTrack({ id: TRACK_A, trackNo: 1 }));
    await expectHttpError(
      disabled.service.createRequest(request(), guest, { track_id: TRACK_A }),
      403,
      'FEATURE_DISABLED',
    );
    expect(disabled.db.launchRequests).toEqual([]);
    expect(disabled.usage.calls).toEqual([]);

    const limited = setup({ usageAllowed: false });
    limited.db.add(fakeTrack({ id: TRACK_A, trackNo: 1 }));
    await expectHttpError(
      limited.service.createRequest(request(), guest, { track_id: TRACK_A }),
      429,
      'IP_RATE_LIMITED',
    );
    expect(limited.usage.calls.length).toBe(1);
    expect(limited.usage.clients[0]).toBe(limited.db.client);
    expect(limited.db.launchRequests).toEqual([]);
  });

  it('rejects invalid payloads before touching the daily quota', async () => {
    const { service, db, usage } = setup({ usageAllowed: false });
    await expectHttpError(service.createRequest(request('bad'), guest, { prompt: '   ' }), 422, 'INVALID_PROMPT');
    expect(usage.calls).toEqual([]);
    expect(db.launchRequests).toEqual([]);
  });

  it('does not consume quota again on an idempotent retry even when the quota is now exhausted', async () => {
    const { service, db, usage, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1 }));
    const first = await service.createRequest(request('retry-key'), guest, { track_id: TRACK_A });
    usage.allowed = false;
    const replay = await service.createRequest(request('retry-key'), guest, { track_id: TRACK_A });
    expect(replay).toEqual(first);
    expect(usage.calls).toEqual(['request_ip']);
    expect(upcoming).toHaveLength(1);
    expect(db.launchRequests).toHaveLength(1);
  });

  it('replays the stored response for the same Idempotency-Key without double scheduling', async () => {
    const { service, db, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1 }));
    const first = await service.createRequest(request('idem-1'), guest, { track_id: TRACK_A });
    // Even if the track is taken down later, an idempotent replay returns the original result.
    db.takedowns.add(TRACK_A);
    const replay = await service.createRequest(request('idem-1'), guest, { track_id: TRACK_A });
    expect(replay).toEqual(first);
    expect(upcoming).toHaveLength(1);
    expect(db.launchRequests).toHaveLength(1);
  });
});

describe('LaunchRequestService prompt matching and no_match candidates', () => {
  it('schedules a semantic synonym match instead of a random least-played track', async () => {
    const { service, db, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Empty Hall', caption: 'A quiet drone.', tags: ['ambient'] }));
    db.add(
      fakeTrack({
        id: TRACK_B,
        trackNo: 9,
        title: 'Quiet Pages',
        caption: 'Dusty beats for late homework sessions.',
        tags: ['chillhop', 'focus'],
        lastPlayedAt: '2026-12-18T00:00:00.000Z',
        playCount: 7,
      }),
    );
    const res = await service.createRequest(request(), guest, { prompt: 'happy music for studying' });
    expect(res.outcome).toBe('library_match');
    expect(res.degraded).toBe(false);
    expect(res.track?.id).toBe(TRACK_B);
    expect(res.similar_tracks).toEqual([]);
    expect(upcoming.map((u) => u.trackId)).toEqual([TRACK_B]);
  });

  it('returns no_match with up to three requestable similar_tracks instead of least-played fallback', async () => {
    const { service, db, upcoming } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Morning Coffee', caption: 'Warm acoustic guitar.', tags: ['morning', 'folk'] }));
    db.add(fakeTrack({ id: TRACK_B, trackNo: 2, title: 'Neon Nights', caption: 'Synthwave drive.', tags: ['night', 'synthwave'] }));
    db.add(fakeTrack({ id: TRACK_C, trackNo: 3, title: 'Quiet Rain', caption: 'Soft piano and rain.', tags: ['rain', 'piano'] }));
    db.add(fakeTrack({ id: TRACK_D, trackNo: 4, title: 'Taken Down', caption: 'Hidden.', tags: ['hidden'] }));
    db.takedowns.add(TRACK_D);
    db.add(fakeTrack({ id: TRACK_E, trackNo: 5, title: 'Evicted', caption: 'Gone.', audioStatus: 'evicted' }));
    const res = await service.createRequest(request(), guest, {
      prompt: 'quantum phosphorylation zzzqx',
    });
    expect(res).toMatchObject({
      schema_version: 1,
      outcome: 'no_match',
      degraded: true,
      disabled_reason: 'LIVE_GENERATION_DISABLED',
      track: null,
      queue_position: null,
      eta_seconds: null,
      scheduled_start_at_ms: null,
      request: null,
    });
    expect(res.similar_tracks).toHaveLength(3);
    expect(res.similar_tracks.map((t) => t.id).sort()).toEqual([TRACK_A, TRACK_B, TRACK_C].sort());
    for (const candidate of res.similar_tracks) {
      expect(candidate).toMatchObject({
        duration_sec: 180,
        audio_path: `/tracks/${candidate.id}.m4a`,
        is_ai_generated: true,
      });
      expect(typeof candidate.title).toBe('string');
      expect(typeof candidate.caption).toBe('string');
    }
    expect(upcoming).toEqual([]);
    expect(db.launchRequests).toHaveLength(1);
    expect(db.launchRequests[0]).toMatchObject({
      outcome: 'no_match',
      status: 'no_match',
      degraded: true,
      disabled_reason: 'LIVE_GENERATION_DISABLED',
      track_id: null,
    });
    expect(db.launchRequests[0].result_json.similar_tracks).toEqual(res.similar_tracks);

    // Every suggested real track is directly requestable via { track_id }.
    const chosen = res.similar_tracks[0];
    const direct = await service.createRequest(request(), guest, { track_id: chosen.id });
    expect(direct.outcome).toBe('library_match');
    expect(direct.degraded).toBe(false);
    expect(direct.track?.id).toBe(chosen.id);
    expect(upcoming.map((u) => u.trackId)).toEqual([chosen.id]);
  });

  it('returns NO_LIBRARY_TRACKS with no candidates when the library is empty', async () => {
    const { service, db } = setup();
    const res = await service.createRequest(request(), guest, { prompt: 'quantum zzz' });
    expect(res).toMatchObject({
      outcome: 'no_match',
      degraded: true,
      disabled_reason: 'NO_LIBRARY_TRACKS',
      track: null,
      similar_tracks: [],
    });
    expect(db.launchRequests).toHaveLength(1);
  });

  it('prefers non-recent/upcoming candidates first when choosing similar_tracks', async () => {
    const { service, db, setRecent } = setup();
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Old Song', caption: 'Piano.' }));
    db.add(fakeTrack({ id: TRACK_B, trackNo: 2, title: 'Fresh Song', caption: 'Guitar.' }));
    setRecent([TRACK_A]);
    const res = await service.createRequest(request(), guest, { prompt: 'quantum zzz' });
    expect(res.outcome).toBe('no_match');
    expect(res.similar_tracks.map((t) => t.id)).toEqual([TRACK_B, TRACK_A]);
  });

  it('still uses live generation when enabled, online and unblocked', async () => {
    const runtime = createDefaultRuntimeConfig();
    runtime.flags.live_song_generation.enabled = true;
    const { service, db, director, upcoming, usage } = setup({ runtime, workerOnline: true });
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Morning Coffee', caption: 'Warm acoustic guitar.' }));
    const res = await service.createRequest(request(), guest, { prompt: 'quantum phosphorylation zzzqx' });
    expect(res).toMatchObject({
      outcome: 'queued',
      degraded: false,
      disabled_reason: null,
      track: null,
      queue_position: 1,
      eta_seconds: 45,
      request: { id: res.request_id, status: 'queued', prompt: 'quantum phosphorylation zzzqx' },
    });
    expect(director.submissions).toHaveLength(1);
    expect(upcoming).toEqual([]);
    expect(usage.calls).toContain('global_live_generation');
    expect(db.launchRequests[0]).toMatchObject({ outcome: 'queued', song_request_id: 'song-request-1' });
  });
});

describe('LaunchRequestService library search and public track detail', () => {
  function seedLibrary(db: FakeDb): void {
    db.add(fakeTrack({ id: TRACK_A, trackNo: 1, title: 'Morning Coffee', caption: 'Warm acoustic guitar.', tags: ['morning', 'folk', 'joyful'] }));
    db.add(fakeTrack({ id: TRACK_B, trackNo: 2, title: 'Quiet Pages', caption: 'Dusty beats for studying.', tags: ['chillhop', 'focus'] }));
    db.add(fakeTrack({ id: TRACK_C, trackNo: 3, title: 'Neon Nights', caption: 'Synthwave drive.', tags: ['synthwave', 'night'] }));
    db.add(fakeTrack({ id: TRACK_D, trackNo: 4, title: 'Hidden', caption: 'Taken down.', tags: ['happy'] }));
    db.takedowns.add(TRACK_D);
    db.add(fakeTrack({ id: TRACK_E, trackNo: 5, title: 'Evicted', caption: 'Gone.', audioStatus: 'evicted' }));
  }

  it('uses semantic ranking for GET /v1/library?q and reports semantic total', async () => {
    const { service, db } = setup();
    seedLibrary(db);
    const study = await service.listLibrary({ q: 'music for studying' });
    expect(study.items[0].id).toBe(TRACK_B);
    expect(study.total).toBe(study.items.length);
    expect(study.items.map((i) => i.id)).not.toContain(TRACK_D);
    expect(study.items.map((i) => i.id)).not.toContain(TRACK_E);
    expect(study.items[0]).toMatchObject({
      id: TRACK_B,
      track_no: 2,
      title: 'Quiet Pages',
      tags: ['chillhop', 'focus'],
      vocal_style: null,
      audio_path: `/tracks/${TRACK_B}.m4a`,
      is_ai_generated: true,
    });

    const happy = await service.listLibrary({ q: 'happy' });
    // The taken-down track also has the tag "happy" but must not be returned or counted.
    expect(happy.items.map((i) => i.id)).toContain(TRACK_A);
    expect(happy.items.map((i) => i.id)).not.toContain(TRACK_D);
    expect(happy.total).toBe(happy.items.length);

    const multi = await service.listLibrary({ q: 'morning study synthwave' });
    expect(multi.total).toBe(3);
    expect(new Set(multi.items.map((i) => i.id))).toEqual(new Set([TRACK_A, TRACK_B, TRACK_C]));
    const paged = await service.listLibrary({ q: 'morning study synthwave', limit: '1', offset: '1' });
    expect(paged.items).toHaveLength(1);
    expect(paged.total).toBe(multi.total);
    expect(paged.items[0].id).toBe(multi.items[1].id);

    expect((await service.listLibrary({ q: 'quantum zzzqx' })).total).toBe(0);
  });

  it('keeps track_no order and full total for an empty query', async () => {
    const { service, db } = setup();
    seedLibrary(db);
    const all = await service.listLibrary({});
    expect(all.total).toBe(3);
    expect(all.items.map((i) => i.id)).toEqual([TRACK_A, TRACK_B, TRACK_C]);
    const paged = await service.listLibrary({ limit: '2', offset: '1' });
    expect(paged.total).toBe(3);
    expect(paged.items.map((i) => i.id)).toEqual([TRACK_B, TRACK_C]);
    await expectHttpError(service.listLibrary({ limit: '101' }), 422, 'INVALID_QUERY');
    await expectHttpError(service.listLibrary({ q: 'a'.repeat(201) }), 422, 'INVALID_QUERY');
  });

  it('honors library_browse flag for both library and track detail', async () => {
    const { service, db, runtime } = setup();
    seedLibrary(db);
    runtime.flags.library_browse.enabled = false;
    await expectHttpError(service.listLibrary({}), 403, 'FEATURE_DISABLED');
    await expectHttpError(service.getPublicTrack(TRACK_A), 404, 'TRACK_NOT_FOUND');
  });

  it('returns { schema_version: 1, track: LaunchLibraryItem } for available public tracks', async () => {
    const { service, db } = setup();
    seedLibrary(db);
    const res = await service.getPublicTrack(TRACK_C);
    expect(res).toEqual({
      schema_version: 1,
      track: {
        id: TRACK_C,
        track_no: 3,
        title: 'Neon Nights',
        caption: 'Synthwave drive.',
        duration_sec: 180,
        tags: ['synthwave', 'night'],
        language: 'en',
        vocal_style: null,
        play_count: 0,
        is_pinned: false,
        audio_path: `/tracks/${TRACK_C}.m4a`,
        is_ai_generated: true,
      },
    });
  });

  it('returns 404 TRACK_NOT_FOUND for unknown, malformed, evicted or taken-down tracks', async () => {
    const { service, db } = setup();
    seedLibrary(db);
    for (const id of [TRACK_D, TRACK_E, 'ffffffff-ffff-4fff-8fff-ffffffffffff', 'not-a-uuid']) {
      await expectHttpError(service.getPublicTrack(id), 404, 'TRACK_NOT_FOUND');
    }
  });
});
