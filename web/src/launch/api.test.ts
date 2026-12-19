import { describe, expect, it } from 'vitest';
import {
  ApiError,
  apiErrorFromResult,
  fetchTrack,
  fetchLibrary,
  friendlyErrorCopy,
  parseLibraryResponse,
  parseProblemDetails,
  parseSongRequestResponse,
  resolveMediaUrl,
  submitReport,
  submitSongRequest,
  shouldRefreshFlagsFor,
  httpJson,
  type HttpJsonResult,
} from './api';

function jsonResponse(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}

const songResponse = {
  schema_version: 1,
  outcome: 'library_match',
  request_id: 'req-1',
  degraded: false,
  disabled_reason: null,
  message: '',
  track: { id: 'track-1', title: 'Quiet Train', caption: 'A slow song', duration_sec: 120, audio_path: '/tracks/track-1.m4a', is_ai_generated: true },
  queue_position: 1,
  eta_seconds: null,
  request: { id: 'req-1', status: 'scheduled', prompt: 'last train home', queue_position: 1, eta_seconds: null },
  similar_tracks: [],
};

describe('ProblemDetails parsing', () => {
  it('parses code/status/detail and fills a missing status', () => {
    const problem = parseProblemDetails({ title: 'Filtered', status: 422, detail: 'No', code: 'CONTENT_FILTERED' }, 422);
    expect(problem?.code).toBe('CONTENT_FILTERED');
    expect(problem?.status).toBe(422);
    expect(parseProblemDetails({ title: 'Oops' }, 500)?.status).toBe(500);
    expect(parseProblemDetails({})).toBeNull();
    expect(parseProblemDetails('not-json')).toBeNull();
  });

  it('turns failures into ApiError with codes and kinds', () => {
    const http = apiErrorFromResult({
      ok: false, status: 422, data: null, error: null,
      problem: { title: 'Filtered', status: 422, code: 'CONTENT_FILTERED', detail: 'Blocked by filter' },
    });
    expect(http).toBeInstanceOf(ApiError);
    expect(http.code).toBe('CONTENT_FILTERED');
    expect(http.status).toBe(422);
    expect(http.kind).toBe('http');

    const timeout = apiErrorFromResult({ ok: false, status: 0, data: null, problem: null, error: 'timeout' });
    expect(timeout.kind).toBe('timeout');
    const network = apiErrorFromResult({ ok: false, status: 0, data: null, problem: null, error: 'network' });
    expect(network.kind).toBe('network');
    const invalid = apiErrorFromResult({ ok: false, status: 200, data: null, problem: null, error: 'invalid-json' });
    expect(invalid.code).toBe('INVALID_RESPONSE');
  });

  it('maps error codes to friendly copy', () => {
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 422, code: 'CONTENT_FILTERED' }))).toBe('That request was blocked by our content rules. Try different words.');
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 403, code: 'FEATURE_DISABLED' }))).toBe("Requests aren't available right now. Please try again later.");
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 401, code: 'GUEST_TOKEN_EXPIRED' }))).toBe("We couldn't verify this device. Please try again.");
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 429, code: 'IP_RATE_LIMITED' }))).toBe('This connection has reached its limit for today. Please try again tomorrow.');
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 429 }))).toContain('Too many requests');
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'http', status: 404, code: 'TRACK_NOT_FOUND' }))).toBe("That track isn't available right now. Please pick another one.");
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'timeout' }))).toContain('too long');
    expect(friendlyErrorCopy(new ApiError('x', { kind: 'network' }))).toContain("couldn't reach");
    // Server prose is never surfaced, even when it is the only message available.
    const withProse = new ApiError('worker exploded in live generation budget', { kind: 'http', status: 500, code: 'UNKNOWN', problem: { detail: 'worker exploded in live generation budget' } });
    expect(friendlyErrorCopy(withProse)).toBe('Something went wrong. Please try again.');
    expect(friendlyErrorCopy(new Error('boom'))).toBe('Something went wrong. Please try again.');
    for (const code of ['CONTENT_FILTERED', 'FEATURE_DISABLED', 'GUEST_TOKEN_REQUIRED', 'INVALID_GUEST_TOKEN', 'GUEST_TOKEN_EXPIRED', 'SESSION_RATE_LIMITED', 'IP_RATE_LIMITED', 'TOKEN_QUOTA_EXHAUSTED', 'TOKEN_TEXT_QUOTA_EXHAUSTED', 'GLOBAL_QUOTA_EXHAUSTED', 'QUEUE_FULL', 'ACTIVE_GENERATION_EXISTS', 'LIVE_GENERATION_DISABLED', 'WORKER_OFFLINE', 'NO_MATCH', 'MAINTENANCE_MODE', 'PLAYBACK_DISABLED', 'REQUEST_NOT_FOUND', 'INTERNAL_ERROR']) {
      const copy = friendlyErrorCopy(new ApiError('raw server message', { kind: 'http', status: 400, code }));
      expect(copy).toBeTruthy();
      expect(copy).not.toMatch(/content filter|guest session|live generation|budget|quota|worker|_[A-Z]{2,}|raw server/i);
    }
  });

  it('flags config-relevant failures so the app can re-check /v1/config immediately', () => {
    expect(shouldRefreshFlagsFor(new ApiError('x', { kind: 'http', status: 403, code: 'FEATURE_DISABLED' }))).toBe(true);
    expect(shouldRefreshFlagsFor(new ApiError('x', { kind: 'http', status: 503, code: 'MAINTENANCE_MODE' }))).toBe(true);
    expect(shouldRefreshFlagsFor(new ApiError('x', { kind: 'http', status: 503, code: 'PLAYBACK_DISABLED' }))).toBe(true);
    expect(shouldRefreshFlagsFor(new ApiError('x', { kind: 'http', status: 200, code: 'KILL_SWITCH_FORCE_LIBRARY_ONLY' }))).toBe(true);
    expect(shouldRefreshFlagsFor(new ApiError('x', { kind: 'http', status: 422, code: 'CONTENT_FILTERED' }))).toBe(false);
    expect(shouldRefreshFlagsFor(new Error('network'))).toBe(false);
  });

  it('httpJson exposes ETag/304 and keeps non-304 failures unchanged', async () => {
    const ok = await httpJson((async () => jsonResponse({ ok: true })) as typeof fetch, 'http://x/v1/config');
    expect(ok.ok).toBe(true);
    const withEtag = await httpJson((async () => new Response(JSON.stringify({ a: 1 }), { status: 200, headers: { ETag: '"v1"' } })) as typeof fetch, 'http://x/v1/config');
    expect(withEtag.etag).toBe('"v1"');
    expect(withEtag.notModified).toBe(false);
    const notModified = await httpJson((async () => new Response(null, { status: 304, headers: { ETag: '"v1"' } })) as typeof fetch, 'http://x/v1/config');
    expect(notModified.ok).toBe(false);
    expect(notModified.notModified).toBe(true);
    expect(notModified.status).toBe(304);
    expect(notModified.etag).toBe('"v1"');
    expect(notModified.error).toBeNull();
  });
});

describe('library parsing', () => {
  it('parses valid items and drops invalid ones', () => {
    const parsed = parseLibraryResponse({
      items: [
        { id: 't1', title: 'One', caption: 'c', duration_sec: 100, audio_path: '/tracks/t1.m4a', tags: ['night'], is_ai_generated: true },
        { id: 'bad', title: 'Bad' },
      ],
      total: 12,
    });
    expect(parsed?.items).toHaveLength(1);
    expect(parsed?.items[0].tags).toEqual(['night']);
    expect(parsed?.total).toBe(12);
  });

  it('builds the /v1/library query and throws ApiError on failure', async () => {
    let seen = '';
    const fetchImpl = (async (input: RequestInfo | URL) => {
      seen = String(input);
      return jsonResponse({ items: [], total: 0 });
    }) as typeof fetch;
    const response = await fetchLibrary('http://127.0.0.1:3300', { q: 'night train', limit: 10, offset: 20 }, fetchImpl);
    expect(seen).toBe('http://127.0.0.1:3300/v1/library?q=night+train&limit=10&offset=20');
    expect(response.total).toBe(0);

    const denied = (async () => jsonResponse({ title: 'Disabled', status: 403, code: 'FEATURE_DISABLED' }, 403)) as typeof fetch;
    await expect(fetchLibrary('http://127.0.0.1:3300', {}, denied)).rejects.toMatchObject({ code: 'FEATURE_DISABLED', status: 403 });
  });
});

describe('song request client', () => {
  it('posts to /v1/requests with credentials, idempotency key, client header and optional fields', async () => {
    let captured: { url: string; init: RequestInit | undefined } | undefined;
    const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
      captured = { url: String(input), init };
      return jsonResponse(songResponse);
    }) as typeof fetch;
    const response = await submitSongRequest('http://127.0.0.1:3300', { prompt: 'last train home', vocal_style: 'warm', target_duration_sec: 120 }, 'idem-1', fetchImpl);
    expect(response.outcome).toBe('library_match');
    expect(response.track?.title).toBe('Quiet Train');
    expect(captured?.url).toBe('http://127.0.0.1:3300/v1/requests');
    expect(captured?.init?.method).toBe('POST');
    expect(captured?.init?.credentials).toBe('include');
    const headers = new Headers(captured?.init?.headers);
    expect(headers.get('Idempotency-Key')).toBe('idem-1');
    expect(headers.get('X-Radio-Client')).toBe('web');
    expect(JSON.parse(String(captured?.init?.body))).toEqual({ prompt: 'last train home', vocal_style: 'warm', target_duration_sec: 120 });
  });

  it('surfaces a ProblemDetails error as ApiError', async () => {
    const fetchImpl = (async () => jsonResponse({ type: 'urn:ai-radio:problem:422', title: 'Filtered', status: 422, detail: 'Blocked by filter', code: 'CONTENT_FILTERED' }, 422)) as typeof fetch;
    await expect(submitSongRequest('http://127.0.0.1:3300', { prompt: 'x' }, 'idem-2', fetchImpl)).rejects.toMatchObject({
      code: 'CONTENT_FILTERED',
      status: 422,
      kind: 'http',
    });
  });

  it('rejects responses whose outcome is not in the frozen enum', async () => {
    const fetchImpl = (async () => jsonResponse({ outcome: 'something_else' })) as typeof fetch;
    await expect(submitSongRequest('http://127.0.0.1:3300', { prompt: 'x' }, 'idem-3', fetchImpl)).rejects.toMatchObject({ code: 'INVALID_RESPONSE' });
  });

  it('parses all outcome fields defensively', () => {
    const parsed = parseSongRequestResponse({ outcome: 'no_match', degraded: true, disabled_reason: 'NO_MATCH', message: 'nope' });
    expect(parsed?.outcome).toBe('no_match');
    expect(parsed?.degraded).toBe(true);
    expect(parsed?.disabled_reason).toBe('NO_MATCH');
    expect(parsed?.track).toBeNull();
    expect(parsed?.queue_position).toBeNull();
    expect(parseSongRequestResponse({ outcome: 'queued' })).not.toBeNull();
    expect(parseSongRequestResponse(null)).toBeNull();
  });

  it('parses similar_tracks into requestable track summaries and drops malformed entries', () => {
    const parsed = parseSongRequestResponse({
      outcome: 'no_match', degraded: true, disabled_reason: 'NO_MATCH',
      similar_tracks: [
        { id: 'cand-1', title: 'Almost Train', caption: 'A slower take', duration_sec: 90, audio_path: '/tracks/cand-1.m4a', is_ai_generated: true },
        { id: 'bad' },
        null,
      ],
    });
    expect(parsed?.similar_tracks).toHaveLength(1);
    expect(parsed?.similar_tracks[0]).toMatchObject({ id: 'cand-1', title: 'Almost Train', caption: 'A slower take', duration_sec: 90 });
  });

  it('submits a direct track_id request payload', async () => {
    let captured: RequestInit | undefined;
    const fetchImpl = (async (_input: RequestInfo | URL, init?: RequestInit) => {
      captured = init;
      return jsonResponse(songResponse);
    }) as typeof fetch;
    await submitSongRequest('http://127.0.0.1:3300', { track_id: 'track-1' }, 'idem-track', fetchImpl);
    expect(JSON.parse(String(captured?.body))).toEqual({ track_id: 'track-1' });
    expect(new Headers(captured?.headers).get('Idempotency-Key')).toBe('idem-track');
  });
});

describe('track detail client', () => {
  const trackItem = {
    id: '11111111-1111-4111-8111-111111111111',
    track_no: 512,
    title: 'Night Train Home',
    caption: 'A slow song for the last train.',
    duration_sec: 185,
    tags: ['night'],
    language: 'en',
    vocal_style: 'Warm female vocal',
    lyrics: null,
    play_count: 0,
    is_pinned: false,
    audio_path: '/tracks/11111111-1111-4111-8111-111111111111.m4a',
    is_ai_generated: true,
  };

  it('fetches /v1/tracks/:id with credentials and parses the track', async () => {
    let captured: { url: string; init: RequestInit | undefined } | undefined;
    const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
      captured = { url: String(input), init };
      return jsonResponse({ schema_version: 1, track: trackItem });
    }) as typeof fetch;
    const track = await fetchTrack('http://127.0.0.1:3300', trackItem.id, fetchImpl);
    expect(track.title).toBe('Night Train Home');
    expect(track.tags).toEqual(['night']);
    expect(captured?.url).toBe(`http://127.0.0.1:3300/v1/tracks/${trackItem.id}`);
    expect(captured?.init?.credentials).toBe('include');
  });

  it('throws TRACK_NOT_FOUND on 404 and INVALID_RESPONSE for a wrong shape', async () => {
    const missing = (async () => jsonResponse({ title: 'Not Found', status: 404, code: 'TRACK_NOT_FOUND' }, 404)) as typeof fetch;
    await expect(fetchTrack('http://127.0.0.1:3300', trackItem.id, missing)).rejects.toMatchObject({ code: 'TRACK_NOT_FOUND', status: 404 });
    const wrong = (async () => jsonResponse({ schema_version: 2, track: trackItem })) as typeof fetch;
    await expect(fetchTrack('http://127.0.0.1:3300', trackItem.id, wrong)).rejects.toMatchObject({ code: 'INVALID_RESPONSE' });
  });
});

describe('report client', () => {
  it('sends the enum reason, optional track and trimmed details', async () => {
    let captured: RequestInit | undefined;
    const fetchImpl = (async (_input: RequestInfo | URL, init?: RequestInit) => {
      captured = init;
      return jsonResponse({ id: 'rep-1', status: 'received', created_at: '2026-12-19T00:00:00Z' }, 201);
    }) as typeof fetch;
    const receipt = await submitReport('http://127.0.0.1:3300', { track_id: 't1', reason: 'copyright', details: '  it copies a song  ' }, fetchImpl);
    expect(receipt.id).toBe('rep-1');
    expect(receipt.status).toBe('received');
    expect(JSON.parse(String(captured?.body))).toEqual({ track_id: 't1', reason: 'copyright', details: 'it copies a song' });
    expect(captured?.credentials).toBe('include');
  });
});

describe('media URL resolution', () => {
  it('joins relative audio paths to the CDN origin and keeps absolute URLs', () => {
    expect(resolveMediaUrl('https://radio-cdn.lodejs.org', '/tracks/a.m4a')).toBe('https://radio-cdn.lodejs.org/tracks/a.m4a');
    expect(resolveMediaUrl('https://radio-cdn.lodejs.org/', 'tracks/a.m4a')).toBe('https://radio-cdn.lodejs.org/tracks/a.m4a');
    expect(resolveMediaUrl('https://radio-cdn.lodejs.org', 'https://other.example/a.m4a')).toBe('https://other.example/a.m4a');
  });
});
