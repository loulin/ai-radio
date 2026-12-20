import { applyContentFilter } from './content-filter';
import { isValidUuid } from './guest-token';

export type ValidationErrorCode =
  | 'INVALID_PROMPT'
  | 'CONTENT_FILTERED'
  | 'INVALID_REQUEST'
  | 'INVALID_REPORT'
  | 'INVALID_IDEMPOTENCY_KEY';

export type ValidationResult<T> =
  | { ok: true; value: T }
  | { ok: false; status: 422; code: ValidationErrorCode; message: string };

export interface ParsedSongRequest {
  prompt: string;
  title: string | null;
  lyrics: string | null;
  vocalStyle: string | null;
  language?: string;
  targetDurationSec: number | undefined;
  waitPolicy: 'wait' | 'old_first';
}

export interface ParsedTrackRequest {
  kind: 'track';
  trackId: string;
  prompt: string;
}

export type ParsedLaunchRequest = (ParsedSongRequest & { kind: 'prompt' }) | ParsedTrackRequest;

export interface ParsedReport {
  trackId: string | null;
  requestId: string | null;
  reason: ReportReason;
  details: string | null;
}

export type ReportReason =
  | 'copyright'
  | 'sexual_content'
  | 'hate_harassment'
  | 'violence'
  | 'misinformation'
  | 'other';

export const REPORT_REASONS: readonly ReportReason[] = [
  'copyright',
  'sexual_content',
  'hate_harassment',
  'violence',
  'misinformation',
  'other',
];

export interface ParsedSessionBody {
  clientSessionId: string | null;
  deviceId: string | null;
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function charLength(value: string): number {
  return [...value].length;
}

function fail<T>(code: ValidationErrorCode, message: string): ValidationResult<T> {
  return { ok: false, status: 422, code, message };
}

export function parseSongRequestPayload(raw: unknown): ValidationResult<ParsedSongRequest> {
  if (!isPlainObject(raw)) return fail('INVALID_REQUEST', 'Request body must be a JSON object');

  if (typeof raw.prompt !== 'string') {
    return fail('INVALID_PROMPT', 'prompt is required and must be a string');
  }
  const prompt = raw.prompt.trim();
  if (prompt.length === 0 || charLength(prompt) > 300) {
    return fail('INVALID_PROMPT', 'prompt must be between 1 and 300 characters');
  }

  let title: string | null = null;
  if (raw.title !== undefined && raw.title !== null) {
    if (typeof raw.title !== 'string') return fail('INVALID_REQUEST', 'title must be a string');
    const trimmed = raw.title.trim();
    if (charLength(trimmed) > 160) return fail('INVALID_REQUEST', 'title must be at most 160 characters');
    title = trimmed.length > 0 ? trimmed : null;
  }

  let lyrics: string | null = null;
  if (raw.lyrics !== undefined && raw.lyrics !== null) {
    if (typeof raw.lyrics !== 'string') return fail('INVALID_REQUEST', 'lyrics must be a string');
    const trimmed = raw.lyrics.trim();
    if (charLength(trimmed) > 5000) return fail('INVALID_REQUEST', 'lyrics must be at most 5000 characters');
    lyrics = trimmed.length > 0 ? trimmed : null;
  }

  let vocalStyle: string | null = null;
  if (raw.vocal_style !== undefined && raw.vocal_style !== null) {
    if (typeof raw.vocal_style !== 'string') return fail('INVALID_REQUEST', 'vocal_style must be a string');
    const trimmed = raw.vocal_style.trim();
    if (charLength(trimmed) > 120) return fail('INVALID_REQUEST', 'vocal_style must be at most 120 characters');
    vocalStyle = trimmed.length > 0 ? trimmed : null;
  }

  let language: string | undefined;
  if (raw.language !== undefined && raw.language !== null) {
    if (typeof raw.language !== 'string') return fail('INVALID_REQUEST', 'language must be a string');
    const trimmed = raw.language.trim();
    if (trimmed.length === 0 || charLength(trimmed) > 32) {
      return fail('INVALID_REQUEST', 'language must be between 1 and 32 characters');
    }
    language = trimmed;
  }

  let targetDurationSec: number | undefined;
  if (raw.target_duration_sec !== undefined && raw.target_duration_sec !== null) {
    if (
      typeof raw.target_duration_sec !== 'number' ||
      !Number.isInteger(raw.target_duration_sec) ||
      raw.target_duration_sec < 15 ||
      raw.target_duration_sec > 300
    ) {
      return fail('INVALID_REQUEST', 'target_duration_sec must be an integer between 15 and 300');
    }
    targetDurationSec = raw.target_duration_sec;
  }

  let waitPolicy: 'wait' | 'old_first' = 'wait';
  if (raw.wait_policy !== undefined && raw.wait_policy !== null) {
    if (raw.wait_policy !== 'wait' && raw.wait_policy !== 'old_first') {
      return fail('INVALID_REQUEST', "wait_policy must be 'wait' or 'old_first'");
    }
    waitPolicy = raw.wait_policy;
  }

  const filter = applyContentFilter({ prompt, title, lyrics, vocalStyle });
  if (!filter.ok) return { ok: false, status: 422, code: filter.code, message: filter.message };

  return {
    ok: true,
    value: { prompt, title, lyrics, vocalStyle, language, targetDurationSec, waitPolicy },
  };
}

/**
 * POST /v1/requests accepts either the existing prompt payload or a direct
 * library selection `{ track_id: uuid }` (prompt optional only in that shape).
 */
export function parseLaunchRequest(raw: unknown): ValidationResult<ParsedLaunchRequest> {
  if (isPlainObject(raw) && raw.track_id !== undefined && raw.track_id !== null) {
    if (typeof raw.track_id !== 'string' || !isValidUuid(raw.track_id)) {
      return fail('INVALID_REQUEST', 'track_id must be a UUID');
    }
    let prompt = '';
    if (raw.prompt !== undefined && raw.prompt !== null) {
      if (typeof raw.prompt !== 'string') {
        return fail('INVALID_REQUEST', 'prompt must be a string');
      }
      prompt = raw.prompt.trim();
      if (charLength(prompt) > 300) {
        return fail('INVALID_PROMPT', 'prompt must be between 1 and 300 characters');
      }
      if (prompt.length > 0) {
        const filter = applyContentFilter({ prompt });
        if (!filter.ok) {
          return { ok: false, status: 422, code: filter.code, message: filter.message };
        }
      }
    }
    return { ok: true, value: { kind: 'track', trackId: raw.track_id, prompt } };
  }
  const parsed = parseSongRequestPayload(raw);
  if (!parsed.ok) return parsed;
  return { ok: true, value: { kind: 'prompt', ...parsed.value } };
}

export function parseIdempotencyKey(raw: string | undefined): ValidationResult<string | null> {
  if (raw === undefined) return { ok: true, value: null };
  const key = raw.trim();
  if (key.length === 0) return { ok: true, value: null };
  if (key.length > 128 || /[\u0000-\u001f]/.test(key)) {
    return fail('INVALID_IDEMPOTENCY_KEY', 'Idempotency-Key must be a printable string of at most 128 characters');
  }
  return { ok: true, value: key };
}

export function parseReportPayload(raw: unknown): ValidationResult<ParsedReport> {
  if (!isPlainObject(raw)) return fail('INVALID_REPORT', 'Request body must be a JSON object');
  if (typeof raw.reason !== 'string' || !(REPORT_REASONS as readonly string[]).includes(raw.reason)) {
    return fail('INVALID_REPORT', `reason must be one of: ${REPORT_REASONS.join(', ')}`);
  }
  const reason = raw.reason as ReportReason;

  let details: string | null = null;
  if (raw.details !== undefined && raw.details !== null) {
    if (typeof raw.details !== 'string') return fail('INVALID_REPORT', 'details must be a string');
    if (charLength(raw.details) > 1000) return fail('INVALID_REPORT', 'details must be at most 1000 characters');
    details = raw.details.trim().length > 0 ? raw.details.trim() : null;
  }

  let trackId: string | null = null;
  if (raw.track_id !== undefined && raw.track_id !== null) {
    if (!isValidUuid(raw.track_id)) return fail('INVALID_REPORT', 'track_id must be a UUID');
    trackId = raw.track_id;
  }
  let requestId: string | null = null;
  if (raw.request_id !== undefined && raw.request_id !== null) {
    if (!isValidUuid(raw.request_id)) return fail('INVALID_REPORT', 'request_id must be a UUID');
    requestId = raw.request_id;
  }

  if (trackId === null && requestId === null) {
    return fail('INVALID_REPORT', 'track_id or request_id is required');
  }

  return { ok: true, value: { trackId, requestId, reason, details } };
}

export function parseSessionBody(raw: unknown): ValidationResult<ParsedSessionBody> {
  if (raw === undefined || raw === null) return { ok: true, value: { clientSessionId: null, deviceId: null } };
  if (!isPlainObject(raw)) return fail('INVALID_REQUEST', 'Request body must be a JSON object');
  let clientSessionId: string | null = null;
  let deviceId: string | null = null;
  if (raw.client_session_id !== undefined && raw.client_session_id !== null) {
    if (typeof raw.client_session_id !== 'string' || charLength(raw.client_session_id) > 128) {
      return fail('INVALID_REQUEST', 'client_session_id must be a string of at most 128 characters');
    }
    clientSessionId = raw.client_session_id;
  }
  if (raw.device_id !== undefined && raw.device_id !== null) {
    if (typeof raw.device_id !== 'string' || charLength(raw.device_id) > 128) {
      return fail('INVALID_REQUEST', 'device_id must be a string of at most 128 characters');
    }
    deviceId = raw.device_id;
  }
  return { ok: true, value: { clientSessionId, deviceId } };
}
