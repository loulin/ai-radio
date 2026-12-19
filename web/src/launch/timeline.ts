/* Station timeline (GET /v1/station/now) parsing and the pure schedule_version boundary rule. */

import { asFiniteNumber, asString, isRecord } from './api';

export interface TimelineTrack {
  id: string;
  track_no: number | null;
  title: string;
  caption: string;
  duration_sec: number;
  is_ai_generated: boolean;
  audio_path: string;
}

export interface StationNow {
  schema_version: 1;
  server_time_ms: number;
  schedule_version: number;
  track: TimelineTrack;
  started_at_ms: number;
  offset_sec: number;
  ends_at_ms: number;
  next_track: { id: string; title: string } | null;
  next_track_id: string | null;
}

export interface TimelineAnchor {
  trackId: string;
  startedAtMs: number;
  scheduleVersion: number;
}

export type TimelineUpdate = 'apply' | 'defer' | 'ignore';

export function parseTimelineTrack(raw: unknown): TimelineTrack | null {
  if (!isRecord(raw)) return null;
  const id = asString(raw.id);
  const title = asString(raw.title);
  const audioPath = asString(raw.audio_path);
  const duration = asFiniteNumber(raw.duration_sec);
  if (!id || !title || !audioPath || duration === null || duration <= 0) return null;
  return {
    id,
    track_no: asFiniteNumber(raw.track_no),
    title,
    caption: asString(raw.caption) ?? '',
    duration_sec: duration,
    is_ai_generated: raw.is_ai_generated !== false,
    audio_path: audioPath,
  };
}

export function parseStationNow(raw: unknown): StationNow | null {
  if (!isRecord(raw) || raw.schema_version !== 1) return null;
  const serverTime = asFiniteNumber(raw.server_time_ms);
  const scheduleVersion = asFiniteNumber(raw.schedule_version);
  const track = parseTimelineTrack(raw.track);
  if (serverTime === null || scheduleVersion === null || !track) return null;
  let startedAt = asFiniteNumber(raw.started_at_ms);
  if (startedAt === null) {
    const offset = asFiniteNumber(raw.offset_sec);
    if (offset === null) return null;
    startedAt = serverTime - offset * 1000;
  }
  const durationMs = Math.round(track.duration_sec * 1000);
  let endsAt = asFiniteNumber(raw.ends_at_ms);
  if (endsAt === null) endsAt = startedAt + durationMs;
  if (endsAt <= startedAt) endsAt = startedAt + durationMs;
  let offsetSec = asFiniteNumber(raw.offset_sec);
  if (offsetSec === null) offsetSec = (serverTime - startedAt) / 1000;
  offsetSec = Math.max(0, Math.min(track.duration_sec, offsetSec));
  let nextTrack: { id: string; title: string } | null = null;
  if (isRecord(raw.next_track)) {
    const nextId = asString(raw.next_track.id);
    if (nextId) nextTrack = { id: nextId, title: asString(raw.next_track.title) ?? '' };
  }
  const nextTrackId = asString(raw.next_track_id) ?? nextTrack?.id ?? null;
  if (nextTrack && !nextTrack.id) nextTrack = null;
  return {
    schema_version: 1,
    server_time_ms: serverTime,
    schedule_version: scheduleVersion,
    track,
    started_at_ms: startedAt,
    offset_sec: offsetSec,
    ends_at_ms: endsAt,
    next_track: nextTrack,
    next_track_id: nextTrackId,
  };
}

/**
 * schedule_version rule: a new version is only applied at the next track boundary.
 * - a different track instance (id or started_at) is a boundary -> apply
 * - same instance with a newer schedule_version -> defer until the boundary
 * - same instance and version -> ignore (only refresh next info)
 */
export function classifyTimelineUpdate(anchor: TimelineAnchor | null, incoming: TimelineAnchor): TimelineUpdate {
  if (!anchor) return 'apply';
  if (anchor.trackId !== incoming.trackId || anchor.startedAtMs !== incoming.startedAtMs) return 'apply';
  if (anchor.scheduleVersion !== incoming.scheduleVersion) return 'defer';
  return 'ignore';
}

export function isNewTimelineInstance(anchor: TimelineAnchor, incoming: TimelineAnchor): boolean {
  return anchor.trackId !== incoming.trackId || anchor.startedAtMs !== incoming.startedAtMs;
}

/** Convert an incoming station now into an anchor. */
export function anchorFromNow(now: StationNow): TimelineAnchor {
  return { trackId: now.track.id, startedAtMs: now.started_at_ms, scheduleVersion: now.schedule_version };
}

/** Offset to use when starting an instance: derived from the synced server clock. */
export function offsetForInstance(serverNowMs: number, startedAtMs: number, durationSec: number): number {
  const offset = (serverNowMs - startedAtMs) / 1000;
  return Math.max(0, Math.min(Math.max(0, durationSec - 0.05), offset));
}
