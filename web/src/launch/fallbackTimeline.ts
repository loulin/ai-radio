/* Pure fallback playlist math: the CDN manifest is looped from its epoch. */

import { asFiniteNumber, asString, isRecord } from './api';

export interface FallbackTrack {
  id: string;
  title: string;
  caption: string;
  duration_sec: number;
  is_ai_generated: boolean;
  audio_path: string;
}

export interface FallbackManifest {
  schema_version: 1;
  schedule_version: number;
  generated_at: string;
  epoch_ms: number;
  gap_ms: number;
  tracks: FallbackTrack[];
}

export interface FallbackPlayback {
  index: number;
  track: FallbackTrack;
  offsetSec: number;
  startedAtMs: number;
  endsAtMs: number;
  cycleStartMs: number;
  cycleIndex: number;
  /** Milliseconds from the queried instant until this track actually starts (0 inside a track). */
  waitMs: number;
}

export function parseFallbackManifest(raw: unknown): FallbackManifest | null {
  if (!isRecord(raw) || raw.schema_version !== 1) return null;
  const scheduleVersion = asFiniteNumber(raw.schedule_version);
  const epochMs = asFiniteNumber(raw.epoch_ms);
  if (scheduleVersion === null || epochMs === null) return null;
  if (!Array.isArray(raw.tracks) || raw.tracks.length === 0) return null;
  const tracks: FallbackTrack[] = [];
  for (const item of raw.tracks) {
    if (!isRecord(item)) return null;
    const id = asString(item.id);
    const title = asString(item.title);
    const audioPath = asString(item.audio_path);
    const duration = asFiniteNumber(item.duration_sec);
    if (!id || !title || !audioPath || duration === null || duration <= 0) return null;
    tracks.push({
      id,
      title,
      caption: asString(item.caption) ?? '',
      duration_sec: duration,
      is_ai_generated: item.is_ai_generated !== false,
      audio_path: audioPath,
    });
  }
  const gap = asFiniteNumber(raw.gap_ms);
  if (gap !== null && gap < 0) return null;
  return {
    schema_version: 1,
    schedule_version: scheduleVersion,
    generated_at: asString(raw.generated_at) ?? '',
    epoch_ms: epochMs,
    gap_ms: gap ?? 0,
    tracks,
  };
}

export function trackDurationMs(track: FallbackTrack): number {
  return Math.max(1, Math.round(track.duration_sec * 1000));
}

export function cycleDurationMs(manifest: FallbackManifest): number {
  let total = 0;
  for (const track of manifest.tracks) total += trackDurationMs(track) + manifest.gap_ms;
  return total;
}

/**
 * Position on the looped fallback playlist for a server-epoch timestamp.
 * Before epoch it clamps to the first track; after the last track the cycle wraps.
 */
export function fallbackPlaybackAt(manifest: FallbackManifest, atMs: number): FallbackPlayback | null {
  if (manifest.tracks.length === 0) return null;
  const total = cycleDurationMs(manifest);
  if (total <= 0) return null;
  let elapsed = atMs - manifest.epoch_ms;
  if (!Number.isFinite(elapsed)) return null;
  if (elapsed < 0) elapsed = 0;
  const cycleIndex = Math.floor(elapsed / total);
  const cycleStartMs = manifest.epoch_ms + cycleIndex * total;
  const cycleOffset = elapsed - cycleIndex * total; // ms inside the cycle
  let cursor = 0;
  for (let index = 0; index < manifest.tracks.length; index += 1) {
    const track = manifest.tracks[index];
    const duration = trackDurationMs(track);
    const start = cursor;
    const end = start + duration;
    if (cycleOffset < end) {
        return {
          index,
          track,
          offsetSec: (cycleOffset - start) / 1000,
          startedAtMs: cycleStartMs + start,
          endsAtMs: cycleStartMs + end,
          cycleStartMs,
          cycleIndex,
          waitMs: 0,
        };
    }
    cursor = end + manifest.gap_ms;
    if (cycleOffset < cursor) {
      // Inside the gap before the next track: the next track is considered to start at its own start.
      const nextIndex = index + 1;
      if (nextIndex < manifest.tracks.length) {
        const next = manifest.tracks[nextIndex];
        return {
          index: nextIndex,
          track: next,
          offsetSec: 0,
          startedAtMs: cycleStartMs + cursor,
          endsAtMs: cycleStartMs + cursor + trackDurationMs(next),
          cycleStartMs,
          cycleIndex,
          waitMs: Math.max(0, cycleStartMs + cursor - atMs),
        };
      }
      // Trailing gap: wrap to the first track of the next cycle.
      const first = manifest.tracks[0];
      return {
        index: 0,
        track: first,
        offsetSec: 0,
        startedAtMs: cycleStartMs + total,
        endsAtMs: cycleStartMs + total + trackDurationMs(first),
        cycleStartMs: cycleStartMs + total,
        cycleIndex: cycleIndex + 1,
        waitMs: Math.max(0, cycleStartMs + total - atMs),
      };
    }
  }
  // Rounding edge: the next cycle's first track.
  const first = manifest.tracks[0];
  return {
    index: 0,
    track: first,
    offsetSec: 0,
    startedAtMs: manifest.epoch_ms + (cycleIndex + 1) * total,
    endsAtMs: manifest.epoch_ms + (cycleIndex + 1) * total + trackDurationMs(first),
    cycleStartMs: manifest.epoch_ms + (cycleIndex + 1) * total,
    cycleIndex: cycleIndex + 1,
    waitMs: 0,
  };
}

export function nextFallbackTrack(manifest: FallbackManifest, index: number): FallbackTrack | null {
  if (manifest.tracks.length === 0) return null;
  return manifest.tracks[(index + 1) % manifest.tracks.length];
}
