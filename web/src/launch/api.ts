/* Launch API client: origin-aware fetch, ProblemDetails, library, request, report. */

import { sourceTranslate, type Translate } from './i18nCore';

export interface ProblemDetails {
  type?: string;
  title?: string;
  status?: number;
  detail?: string;
  instance?: string;
  code?: string;
}

export type HttpFailure = 'timeout' | 'network' | 'invalid-json';

export interface HttpJsonResult {
  ok: boolean;
  status: number;
  data: unknown;
  problem: ProblemDetails | null;
  error: HttpFailure | null;
  /** ETag response header, when the server sent one. */
  etag?: string | null;
  /** True for HTTP 304 Not Modified (conditional GET with If-None-Match). */
  notModified?: boolean;
}

export type ApiFailureKind = 'http' | 'network' | 'timeout' | 'invalid-response';

/** Typed error carrying the frozen ProblemDetails contract. */
export class ApiError extends Error {
  readonly kind: ApiFailureKind;
  readonly status: number | null;
  readonly code: string | null;
  readonly problem: ProblemDetails | null;

  constructor(message: string, init: { kind: ApiFailureKind; status?: number | null; code?: string | null; problem?: ProblemDetails | null }) {
    super(message);
    this.name = 'ApiError';
    this.kind = init.kind;
    this.status = init.status ?? null;
    this.code = init.code ?? null;
    this.problem = init.problem ?? null;
  }
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function asString(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

export function asFiniteNumber(value: unknown): number | null {
  return typeof value === 'number' && Number.isFinite(value) ? value : null;
}

export function parseProblemDetails(raw: unknown, fallbackStatus?: number): ProblemDetails | null {
  if (!isRecord(raw)) return null;
  const problem: ProblemDetails = {};
  const type = asString(raw.type);
  const title = asString(raw.title);
  const detail = asString(raw.detail);
  const instance = asString(raw.instance);
  const code = asString(raw.code);
  const status = asFiniteNumber(raw.status);
  if (type !== null) problem.type = type;
  if (title !== null) problem.title = title;
  if (detail !== null) problem.detail = detail;
  if (instance !== null) problem.instance = instance;
  if (code !== null) problem.code = code;
  if (status !== null) problem.status = status;
  else if (fallbackStatus !== undefined) problem.status = fallbackStatus;
  if (Object.keys(problem).length === 0) return null;
  return problem;
}

export function apiErrorFromResult(result: HttpJsonResult): ApiError {
  if (result.error === 'timeout') {
    return new ApiError('The request timed out.', { kind: 'timeout' });
  }
  if (result.error === 'network') {
    return new ApiError('Network request failed.', { kind: 'network' });
  }
  if (result.error === 'invalid-json' || result.problem === null) {
    return new ApiError('Unexpected response from the radio service.', {
      kind: result.ok ? 'invalid-response' : 'http',
      status: result.status || null,
      code: 'INVALID_RESPONSE',
    });
  }
  const problem = result.problem;
  const message = problem.detail ?? problem.title ?? `Request failed (${result.status}).`;
  return new ApiError(message, {
    kind: 'http',
    status: result.status || null,
    code: problem.code ?? null,
    problem,
  });
}

/** Fetch JSON with a hard timeout; never throws, even if fetch ignores the AbortSignal. */
export async function httpJson(
  fetchImpl: typeof fetch,
  url: string,
  init: RequestInit = {},
  timeoutMs = 8000,
): Promise<HttpJsonResult> {
  const controller = new AbortController();
  const timeoutResult: HttpJsonResult = { ok: false, status: 0, data: null, problem: null, error: 'timeout' };

  const work = (async (): Promise<HttpJsonResult> => {
    try {
      const headers = new Headers(init.headers);
      if (!headers.has('Accept')) headers.set('Accept', 'application/json');
      const response = await fetchImpl(url, { ...init, headers, signal: controller.signal });
      const etag = response.headers.get('etag');
      if (response.status === 304) {
        return { ok: false, status: 304, data: null, problem: null, error: null, etag, notModified: true };
      }
      let data: unknown = null;
      let invalid = false;
      try {
        data = (await response.json()) as unknown;
      } catch {
        invalid = true;
      }
      if (!response.ok) {
        return {
          ok: false,
          status: response.status,
          data,
          problem: parseProblemDetails(data, response.status),
          error: null,
          etag,
          notModified: false,
        };
      }
      if (invalid) {
        return { ok: false, status: response.status, data: null, problem: null, error: 'invalid-json', etag, notModified: false };
      }
      return { ok: true, status: response.status, data, problem: null, error: null, etag, notModified: false };
    } catch {
      return {
        ok: false,
        status: 0,
        data: null,
        problem: null,
        error: controller.signal.aborted ? 'timeout' : 'network',
        etag: null,
        notModified: false,
      };
    }
  })();

  let timer: ReturnType<typeof setTimeout> | null = null;
  const timeout = new Promise<HttpJsonResult>((resolve) => {
    timer = setTimeout(() => {
      controller.abort();
      resolve(timeoutResult);
    }, timeoutMs);
  });

  try {
    return await Promise.race([work, timeout]);
  } finally {
    if (timer !== null) clearTimeout(timer);
  }
}

export function joinUrl(origin: string, path: string): string {
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(path)) return path;
  return `${origin.replace(/\/+$/, '')}/${path.replace(/^\/+/, '')}`;
}

/** Resolve a contract audio_path (relative to the CDN origin) to a full URL. */
export function resolveMediaUrl(cdnOrigin: string, audioPath: string): string {
  return joinUrl(cdnOrigin, audioPath);
}

// ---------------------------------------------------------------------------
// Library
// ---------------------------------------------------------------------------

export interface LibraryItem {
  id: string;
  track_no: number | null;
  title: string;
  caption: string;
  duration_sec: number;
  tags: string[];
  language: string | null;
  vocal_style: string | null;
  lyrics: string | null;
  play_count: number | null;
  is_pinned: boolean;
  audio_path: string;
  is_ai_generated: boolean;
}

export interface LibraryResponse {
  items: LibraryItem[];
  total: number;
}

export function parseLibraryItem(raw: unknown): LibraryItem | null {
  if (!isRecord(raw)) return null;
  const id = asString(raw.id);
  const title = asString(raw.title);
  const audioPath = asString(raw.audio_path);
  const duration = asFiniteNumber(raw.duration_sec);
  if (!id || !title || !audioPath || duration === null || duration <= 0) return null;
  const tags = Array.isArray(raw.tags) ? raw.tags.filter((tag): tag is string => typeof tag === 'string') : [];
  return {
    id,
    track_no: asFiniteNumber(raw.track_no),
    title,
    caption: asString(raw.caption) ?? '',
    duration_sec: duration,
    tags,
    language: asString(raw.language),
    vocal_style: asString(raw.vocal_style),
    lyrics: asString(raw.lyrics),
    play_count: asFiniteNumber(raw.play_count),
    is_pinned: raw.is_pinned === true,
    audio_path: audioPath,
    is_ai_generated: raw.is_ai_generated !== false,
  };
}

export function parseLibraryResponse(raw: unknown): LibraryResponse | null {
  if (!isRecord(raw) || !Array.isArray(raw.items)) return null;
  const items = raw.items.map(parseLibraryItem).filter((item): item is LibraryItem => item !== null);
  const total = asFiniteNumber(raw.total) ?? items.length;
  return { items, total: Math.max(total, items.length) };
}

export interface LibraryQuery {
  q?: string;
  limit?: number;
  offset?: number;
}

export async function fetchLibrary(
  apiOrigin: string,
  query: LibraryQuery,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<LibraryResponse> {
  const params = new URLSearchParams();
  const q = query.q?.trim();
  if (q) params.set('q', q);
  if (query.limit !== undefined) params.set('limit', String(query.limit));
  if (query.offset !== undefined) params.set('offset', String(query.offset));
  const suffix = params.toString() ? `?${params.toString()}` : '';
  const result = await httpJson(fetchImpl, joinUrl(apiOrigin, `/v1/library${suffix}`), { method: 'GET', cache: 'no-store' }, timeoutMs);
  if (!result.ok) throw apiErrorFromResult(result);
  const parsed = parseLibraryResponse(result.data);
  if (!parsed) {
    throw new ApiError('The library response did not match the expected shape.', { kind: 'invalid-response', status: result.status, code: 'INVALID_RESPONSE' });
  }
  return parsed;
}

/** Fetch one library track by id for the ?track= landing. Throws TRACK_NOT_FOUND on 404. */
export async function fetchTrack(
  apiOrigin: string,
  trackId: string,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<LibraryItem> {
  const result = await httpJson(
    fetchImpl,
    joinUrl(apiOrigin, `/v1/tracks/${encodeURIComponent(trackId)}`),
    { method: 'GET', credentials: 'include', cache: 'no-store' },
    timeoutMs,
  );
  if (!result.ok) throw apiErrorFromResult(result);
  if (!isRecord(result.data) || result.data.schema_version !== 1) {
    throw new ApiError('The track response did not match the expected shape.', {
      kind: 'invalid-response',
      status: result.status,
      code: 'INVALID_RESPONSE',
    });
  }
  const item = parseLibraryItem(result.data.track);
  if (!item) {
    throw new ApiError('The track response did not match the expected shape.', {
      kind: 'invalid-response',
      status: result.status,
      code: 'INVALID_RESPONSE',
    });
  }
  return item;
}

// ---------------------------------------------------------------------------
// Song requests
// ---------------------------------------------------------------------------

export const DISABLED_REASONS = [
  'FEATURE_DISABLED',
  'LIVE_GENERATION_DISABLED',
  'KILL_SWITCH_FORCE_LIBRARY_ONLY',
  'KILL_SWITCH_STOP_ALL_AI_GENERATION',
  'WORKER_OFFLINE',
  'GLOBAL_QUOTA_EXHAUSTED',
  'TOKEN_QUOTA_EXHAUSTED',
  'QUEUE_FULL',
  'ACTIVE_GENERATION_EXISTS',
  'TOKEN_TEXT_QUOTA_EXHAUSTED',
  'NO_LIBRARY_TRACKS',
  'NO_MATCH',
] as const;

export type DisabledReason = (typeof DISABLED_REASONS)[number];
export type RequestOutcome = 'library_match' | 'queued' | 'no_match';

export interface PromptSongRequestPayload {
  prompt: string;
  vocal_style?: string;
  language?: string;
  target_duration_sec?: number;
  wait_policy?: 'wait' | 'old_first';
}

/** Requesting an existing library track schedules it directly via the fair next-slot path. */
export interface TrackSongRequestPayload {
  track_id: string;
}

export type SongRequestPayload = PromptSongRequestPayload | TrackSongRequestPayload;

export interface RequestTrackSummary {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  audio_path: string;
  is_ai_generated: boolean;
}

export interface SongRequestResponse {
  schema_version: 1;
  outcome: RequestOutcome;
  request_id: string | null;
  degraded: boolean;
  disabled_reason: string | null;
  message: string;
  track: RequestTrackSummary | null;
  queue_position: number | null;
  eta_seconds: number | null;
  scheduled_start_at_ms: number | null;
  request: { id: string; status: string; prompt: string; queue_position: number | null; eta_seconds: number | null } | null;
  similar_tracks: RequestTrackSummary[];
}

export function parseRequestTrack(raw: unknown): RequestTrackSummary | null {
  if (!isRecord(raw)) return null;
  const id = asString(raw.id);
  const title = asString(raw.title);
  const audioPath = asString(raw.audio_path);
  const duration = asFiniteNumber(raw.duration_sec);
  if (!id || !title || !audioPath || duration === null) return null;
  return {
    id,
    title,
    caption: asString(raw.caption) ?? '',
    duration_sec: duration,
    audio_path: audioPath,
    is_ai_generated: raw.is_ai_generated !== false,
  };
}

export function parseSongRequestResponse(raw: unknown): SongRequestResponse | null {
  if (!isRecord(raw)) return null;
  const outcome = raw.outcome;
  if (outcome !== 'library_match' && outcome !== 'queued' && outcome !== 'no_match') return null;
  const requestRaw = isRecord(raw.request) ? raw.request : null;
  const requestId = asString(raw.request_id) ?? (requestRaw ? asString(requestRaw.id) : null);
  const request = requestRaw && asString(requestRaw.id) && asString(requestRaw.status)
    ? {
        id: asString(requestRaw.id) as string,
        status: asString(requestRaw.status) as string,
        prompt: asString(requestRaw.prompt) ?? '',
        queue_position: asFiniteNumber(requestRaw.queue_position),
        eta_seconds: asFiniteNumber(requestRaw.eta_seconds),
      }
    : null;
  return {
    schema_version: 1,
    outcome,
    request_id: requestId,
    degraded: raw.degraded === true,
    disabled_reason: asString(raw.disabled_reason),
    message: asString(raw.message) ?? '',
    track: parseRequestTrack(raw.track),
    queue_position: asFiniteNumber(raw.queue_position),
    eta_seconds: asFiniteNumber(raw.eta_seconds),
    scheduled_start_at_ms: asFiniteNumber(raw.scheduled_start_at_ms),
    request,
    similar_tracks: Array.isArray(raw.similar_tracks)
      ? raw.similar_tracks.map(parseRequestTrack).filter((item): item is RequestTrackSummary => item !== null)
      : [],
  };
}

export function makeIdempotencyKey(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `idem-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`;
}

export async function submitSongRequest(
  apiOrigin: string,
  payload: SongRequestPayload,
  idempotencyKey: string,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 10000,
): Promise<SongRequestResponse> {
  const timeout = Math.max(timeoutMs, 15000);
  const result = await httpJson(
    fetchImpl,
    joinUrl(apiOrigin, '/v1/requests'),
    {
      method: 'POST',
      credentials: 'include',
      cache: 'no-store',
      headers: { 'Content-Type': 'application/json', 'Idempotency-Key': idempotencyKey, 'X-Radio-Client': 'web' },
      body: JSON.stringify(payload),
    },
    timeout,
  );
  if (!result.ok) throw apiErrorFromResult(result);
  const parsed = parseSongRequestResponse(result.data);
  if (!parsed) {
    throw new ApiError('The request response did not match the expected shape.', { kind: 'invalid-response', status: result.status, code: 'INVALID_RESPONSE' });
  }
  return parsed;
}

export async function fetchRequestStatus(
  apiOrigin: string,
  requestId: string,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<SongRequestResponse> {
  const result = await httpJson(
    fetchImpl,
    joinUrl(apiOrigin, `/v1/requests/${encodeURIComponent(requestId)}`),
    { method: 'GET', credentials: 'include', cache: 'no-store' },
    timeoutMs,
  );
  if (!result.ok) throw apiErrorFromResult(result);
  const parsed = parseSongRequestResponse(result.data);
  if (!parsed) {
    throw new ApiError('The request status response did not match the expected shape.', { kind: 'invalid-response', status: result.status, code: 'INVALID_RESPONSE' });
  }
  return parsed;
}

// ---------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------

export const REPORT_REASONS = [
  'copyright',
  'sexual_content',
  'hate_harassment',
  'violence',
  'misinformation',
  'other',
] as const;

export type ReportReason = (typeof REPORT_REASONS)[number];

export interface ReportPayload {
  track_id?: string;
  request_id?: string;
  reason: ReportReason;
  details?: string;
}

export interface ReportReceipt {
  id: string;
  status: string;
  created_at: string;
}

export function parseReportReceipt(raw: unknown): ReportReceipt | null {
  if (!isRecord(raw)) return null;
  const id = asString(raw.id);
  if (!id) return null;
  return { id, status: asString(raw.status) ?? 'received', created_at: asString(raw.created_at) ?? '' };
}

export async function submitReport(
  apiOrigin: string,
  payload: ReportPayload,
  fetchImpl: typeof fetch = fetch,
  timeoutMs = 8000,
): Promise<ReportReceipt> {
  const body: ReportPayload = { reason: payload.reason };
  if (payload.track_id) body.track_id = payload.track_id;
  if (payload.request_id) body.request_id = payload.request_id;
  if (payload.details && payload.details.trim()) body.details = payload.details.trim().slice(0, 1000);
  const result = await httpJson(
    fetchImpl,
    joinUrl(apiOrigin, '/v1/report'),
    {
      method: 'POST',
      credentials: 'include',
      cache: 'no-store',
      headers: { 'Content-Type': 'application/json', 'X-Radio-Client': 'web' },
      body: JSON.stringify(body),
    },
    timeoutMs,
  );
  if (!result.ok) throw apiErrorFromResult(result);
  const parsed = parseReportReceipt(result.data);
  if (!parsed) {
    throw new ApiError('The report response did not match the expected shape.', { kind: 'invalid-response', status: result.status, code: 'INVALID_RESPONSE' });
  }
  return parsed;
}

// ---------------------------------------------------------------------------
// Friendly copy for error codes
// ---------------------------------------------------------------------------

const ERROR_COPY: Record<string, string> = {
  CONTENT_FILTERED: 'That request was blocked by our content rules. Try different words.',
  INVALID_PROMPT: 'Please describe your request in a few words.',
  FEATURE_DISABLED: "Requests aren't available right now. Please try again later.",
  GUEST_TOKEN_REQUIRED: "We couldn't verify this device. Please try again.",
  INVALID_GUEST_TOKEN: "We couldn't verify this device. Please try again.",
  GUEST_TOKEN_EXPIRED: "We couldn't verify this device. Please try again.",
  SESSION_RATE_LIMITED: 'This connection has reached its limit for today. Please try again tomorrow.',
  IP_RATE_LIMITED: 'This connection has reached its limit for today. Please try again tomorrow.',
  TOKEN_QUOTA_EXHAUSTED: "You've reached today's limit for new songs. Please try again tomorrow.",
  TOKEN_TEXT_QUOTA_EXHAUSTED: "You've reached today's limit for new songs. Please try again tomorrow.",
  GLOBAL_QUOTA_EXHAUSTED: "The studio has made all the new songs it can today. Please try again tomorrow.",
  QUEUE_FULL: 'The studio is busy right now. Please try again in a little while.',
  ACTIVE_GENERATION_EXISTS: 'You already have a song in the studio. Give it a moment.',
  LIVE_GENERATION_DISABLED: "New songs aren't being made right now. Try again a little later.",
  KILL_SWITCH_FORCE_LIBRARY_ONLY: "New songs aren't being made right now. Try again a little later.",
  KILL_SWITCH_STOP_ALL_AI_GENERATION: "New songs aren't being made right now. Try again a little later.",
  WORKER_OFFLINE: "New songs aren't being made right now. Try again a little later.",
  NO_MATCH: 'No match for that one yet. Try a different idea.',
  REQUEST_NOT_FOUND: "We couldn't find that request. Please send a new one.",
  TRACK_NOT_FOUND: "That track isn't available right now. Please pick another one.",
  MAINTENANCE_MODE: 'The station is taking a short break. Please try again in a moment.',
  PLAYBACK_DISABLED: 'The station is resting right now. Please try again in a moment.',
  FLAGS_VERSION_CONFLICT: 'Something changed while we were saving. Please try again.',
  INTERNAL_ERROR: 'Something went wrong on our side. Please try again.',
  INVALID_RESPONSE: 'The station sent something unexpected. Please try again.',
};

export function friendlyErrorCopy(error: unknown, t: Translate = sourceTranslate): string {
  if (error instanceof ApiError) {
    if (error.code && ERROR_COPY[error.code]) return t(ERROR_COPY[error.code]);
    if (error.kind === 'timeout') return t('The station is taking too long to answer. Please try again.');
    if (error.kind === 'network') return t("We couldn't reach the station. Check your connection and try again.");
    if (error.status === 429) return t('Too many requests right now. Please wait a moment and try again.');
    if (error.status === 403) return t("That isn't available right now. Please try again later.");
    if (error.status === 503) return t('The station is taking a short break. Please try again in a moment.');
    if (error.status === 404) return t("We couldn't find that. Please try again.");
    return t('Something went wrong. Please try again.');
  }
  return t('Something went wrong. Please try again.');
}

const CONFIG_RELEVANT_CODES = new Set([
  'FEATURE_DISABLED',
  'PLAYBACK_DISABLED',
  'MAINTENANCE_MODE',
  'KILL_SWITCH_FORCE_LIBRARY_ONLY',
  'KILL_SWITCH_STOP_ALL_AI_GENERATION',
]);

/** True when an API failure suggests the server's runtime config may have changed. */
export function shouldRefreshFlagsFor(error: unknown): boolean {
  if (!(error instanceof ApiError)) return false;
  if (error.status === 403 || error.status === 503) return true;
  return error.code !== null && CONFIG_RELEVANT_CODES.has(error.code);
}
