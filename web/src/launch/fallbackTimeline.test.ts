import { describe, expect, it } from 'vitest';
import {
  cycleDurationMs,
  fallbackPlaybackAt,
  nextFallbackTrack,
  parseFallbackManifest,
  type FallbackManifest,
} from './fallbackTimeline';
import { classifyTimelineUpdate, isNewTimelineInstance, offsetForInstance, parseStationNow } from './timeline';

const EPOCH = 1_000_000;

function manifest(overrides: Partial<FallbackManifest> = {}): FallbackManifest {
  return {
    schema_version: 1,
    schedule_version: 7,
    generated_at: '2026-12-19T00:00:00Z',
    epoch_ms: EPOCH,
    gap_ms: 0,
    tracks: [
      { id: 'a', title: 'Track A', caption: 'first', duration_sec: 100, is_ai_generated: true, audio_path: '/tracks/a.m4a' },
      { id: 'b', title: 'Track B', caption: 'second', duration_sec: 50, is_ai_generated: true, audio_path: '/tracks/b.m4a' },
    ],
    ...overrides,
  };
}

describe('parseFallbackManifest', () => {
  it('accepts a valid manifest', () => {
    const parsed = parseFallbackManifest(manifest());
    expect(parsed?.tracks).toHaveLength(2);
    expect(parsed?.epoch_ms).toBe(EPOCH);
  });

  it('rejects malformed manifests', () => {
    expect(parseFallbackManifest(null)).toBeNull();
    expect(parseFallbackManifest({ ...manifest(), schema_version: 2 })).toBeNull();
    expect(parseFallbackManifest({ ...manifest(), tracks: [] })).toBeNull();
    expect(parseFallbackManifest({ ...manifest(), epoch_ms: 'now' })).toBeNull();
    expect(parseFallbackManifest({ ...manifest(), tracks: [{ id: 'a', title: 'A', duration_sec: -1, audio_path: '/a' }] })).toBeNull();
  });
});

describe('fallback cycle calculation', () => {
  it('covers the whole loop', () => {
    expect(cycleDurationMs(manifest())).toBe(150_000);
  });

  it('starts on the first track at the epoch', () => {
    const position = fallbackPlaybackAt(manifest(), EPOCH);
    expect(position?.index).toBe(0);
    expect(position?.offsetSec).toBe(0);
    expect(position?.startedAtMs).toBe(EPOCH);
    expect(position?.endsAtMs).toBe(EPOCH + 100_000);
  });

  it('interpolates within a track', () => {
    const position = fallbackPlaybackAt(manifest(), EPOCH + 52_500);
    expect(position?.index).toBe(0);
    expect(position?.offsetSec).toBe(52.5);
  });

  it('moves to the next track exactly at a boundary and wraps at cycle end', () => {
    const boundary = fallbackPlaybackAt(manifest(), EPOCH + 100_000);
    expect(boundary?.index).toBe(1);
    expect(boundary?.offsetSec).toBe(0);
    expect(boundary?.startedAtMs).toBe(EPOCH + 100_000);

    const wrapped = fallbackPlaybackAt(manifest(), EPOCH + 150_000);
    expect(wrapped?.index).toBe(0);
    expect(wrapped?.offsetSec).toBe(0);
    expect(wrapped?.cycleIndex).toBe(1);
    expect(wrapped?.startedAtMs).toBe(EPOCH + 150_000);
  });

  it('handles a second cycle and clamps times before the epoch', () => {
    const second = fallbackPlaybackAt(manifest(), EPOCH + 150_000 + 49_000);
    expect(second?.index).toBe(0);
    expect(second?.offsetSec).toBe(49);
    expect(second?.cycleIndex).toBe(1);

    const late = fallbackPlaybackAt(manifest(), EPOCH + 150_000 + 100_000);
    expect(late?.index).toBe(1);
    expect(late?.offsetSec).toBe(0);

    const before = fallbackPlaybackAt(manifest(), EPOCH - 40_000);
    expect(before?.index).toBe(0);
    expect(before?.offsetSec).toBe(0);
  });

  it('handles gaps between tracks', () => {
    const withGap = manifest({ gap_ms: 1000 });
    expect(cycleDurationMs(withGap)).toBe(152_000);

    const inGap = fallbackPlaybackAt(withGap, EPOCH + 100_500);
    expect(inGap?.index).toBe(1);
    expect(inGap?.offsetSec).toBe(0);
    expect(inGap?.startedAtMs).toBe(EPOCH + 101_000);
    expect(inGap?.waitMs).toBe(500);

    const inSecond = fallbackPlaybackAt(withGap, EPOCH + 101_000);
    expect(inSecond?.index).toBe(1);
    expect(inSecond?.offsetSec).toBe(0);
    expect(inSecond?.waitMs).toBe(0);

    const trailingGap = fallbackPlaybackAt(withGap, EPOCH + 151_500);
    expect(trailingGap?.index).toBe(0);
    expect(trailingGap?.cycleIndex).toBe(1);
    expect(trailingGap?.startedAtMs).toBe(EPOCH + 152_000);
    expect(trailingGap?.waitMs).toBe(500);
  });

  it('finds the track that follows a given index', () => {
    expect(nextFallbackTrack(manifest(), 0)?.id).toBe('b');
    expect(nextFallbackTrack(manifest(), 1)?.id).toBe('a');
  });
});

describe('schedule_version boundary logic', () => {
  const anchor = { trackId: 'a', startedAtMs: EPOCH, scheduleVersion: 7 };

  it('applies a different track instance immediately (a boundary has passed)', () => {
    expect(classifyTimelineUpdate(null, anchor)).toBe('apply');
    expect(classifyTimelineUpdate(anchor, { ...anchor, trackId: 'b' })).toBe('apply');
    expect(classifyTimelineUpdate(anchor, { ...anchor, startedAtMs: EPOCH + 100_000 })).toBe('apply');
    expect(isNewTimelineInstance(anchor, { ...anchor, startedAtMs: EPOCH + 100_000 })).toBe(true);
  });

  it('defers a newer schedule_version for the same track instance', () => {
    expect(classifyTimelineUpdate(anchor, { ...anchor, scheduleVersion: 8 })).toBe('defer');
    expect(isNewTimelineInstance(anchor, { ...anchor, scheduleVersion: 8 })).toBe(false);
  });

  it('ignores a poll for the same instance and same version', () => {
    expect(classifyTimelineUpdate(anchor, { ...anchor })).toBe('ignore');
  });

  it('clamps offsets for a freshly applied instance', () => {
    expect(offsetForInstance(EPOCH + 5200, EPOCH, 100)).toBe(5.2);
    expect(offsetForInstance(EPOCH - 1000, EPOCH, 100)).toBe(0);
    expect(offsetForInstance(EPOCH + 999_000, EPOCH, 100)).toBeCloseTo(99.95, 5);
  });
});

describe('parseStationNow', () => {
  const nowPayload = {
    schema_version: 1,
    server_time_ms: EPOCH + 52_000,
    schedule_version: 42,
    track: { id: 'uuid-1', track_no: 231, title: 'Night', caption: 'Late', duration_sec: 209.37, is_ai_generated: true, audio_path: '/tracks/uuid-1.m4a' },
    started_at_ms: EPOCH,
    offset_sec: 52,
    ends_at_ms: EPOCH + 209_370,
    next_track: { id: 'uuid-2', title: 'Next' },
    next_track_id: 'uuid-2',
  };

  it('parses the contract now payload', () => {
    const parsed = parseStationNow(nowPayload);
    expect(parsed?.track.id).toBe('uuid-1');
    expect(parsed?.next_track?.title).toBe('Next');
    expect(parsed?.next_track_id).toBe('uuid-2');
  });

  it('rejects invalid payloads', () => {
    expect(parseStationNow({ ...nowPayload, schema_version: 2 })).toBeNull();
    expect(parseStationNow({ ...nowPayload, track: { id: 'x' } })).toBeNull();
    expect(parseStationNow(null)).toBeNull();
  });
});
