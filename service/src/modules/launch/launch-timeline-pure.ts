export interface ScheduledTrack {
  id: string;
  durationMs: number;
}

export interface UpcomingEntry {
  id: string;
  trackId: string;
  durationMs: number;
}

export interface ExistingSegment {
  trackId: string;
  upcomingId: string | null;
  startedAtMs: number;
  endsAtMs: number;
  durationMs: number;
  scheduleVersion: number;
}

export interface PlannedSegment {
  trackId: string;
  upcomingId: string | null;
  startedAtMs: number;
  endsAtMs: number;
  durationMs: number;
  scheduleVersion: number;
}

export function durationMsFromSec(durationSec: number): number {
  if (!Number.isFinite(durationSec) || durationSec <= 0) return 1;
  return Math.max(1, Math.round(durationSec * 1000));
}

export function findCurrentSegment<T extends { startedAtMs: number; endsAtMs: number }>(
  segments: readonly T[],
  nowMs: number,
): T | null {
  for (const segment of segments) {
    if (segment.startedAtMs <= nowMs && segment.endsAtMs > nowMs) return segment;
  }
  return null;
}

/** offset = clamp((now - start)/1000, 0, duration), rounded to milliseconds. */
export function computeOffsetSec(nowMs: number, startedAtMs: number, durationMs: number): number {
  const durationSec = durationMs / 1000;
  if (!Number.isFinite(durationSec) || durationSec <= 0) return 0;
  const raw = (nowMs - startedAtMs) / 1000;
  const clamped = Math.max(0, Math.min(durationSec, raw));
  return Math.round(clamped * 1000) / 1000;
}

/**
 * Plans a contiguous run of segments: FIFO upcoming entries first, then the
 * library rotation (excluding upcoming tracks until the rotation wraps), each
 * segment starting exactly when the previous one ends (no gaps/overlaps).
 */
export function planSchedule(params: {
  startMs: number;
  rotation: readonly ScheduledTrack[];
  rotationStartIndex: number;
  upcoming: readonly UpcomingEntry[];
  segmentCount: number;
  scheduleVersion: number;
}): PlannedSegment[] {
  const planned: PlannedSegment[] = [];
  const total = Math.max(params.segmentCount, params.upcoming.length);
  let cursor = params.startMs;

  const push = (trackId: string, durationMs: number, upcomingId: string | null): void => {
    const safeDuration = Math.max(1, Math.round(durationMs));
    planned.push({
      trackId,
      upcomingId,
      startedAtMs: cursor,
      endsAtMs: cursor + safeDuration,
      durationMs: safeDuration,
      scheduleVersion: params.scheduleVersion,
    });
    cursor += safeDuration;
  };

  for (const entry of params.upcoming) {
    push(entry.trackId, entry.durationMs, entry.id);
  }
  if (params.rotation.length === 0) return planned;

  const upcomingTrackIds = new Set(params.upcoming.map((entry) => entry.trackId));
  let sequence = params.rotation.filter((track) => !upcomingTrackIds.has(track.id));
  if (sequence.length === 0) sequence = [...params.rotation];

  const rotationIndex = new Map(params.rotation.map((track, index) => [track.id, index]));
  if (params.rotationStartIndex > 0) {
    const startRotationIndex = params.rotationStartIndex % params.rotation.length;
    const startTrack = params.rotation[startRotationIndex];
    let pos = sequence.findIndex((track) => track.id === startTrack.id);
    if (pos < 0) {
      // The start track is queued as an upcoming entry; continue after it.
      pos = sequence.findIndex((track) => (rotationIndex.get(track.id) ?? 0) >= startRotationIndex);
      if (pos < 0) pos = 0;
    }
    sequence = [...sequence.slice(pos), ...sequence.slice(0, pos)];
  }

  let i = 0;
  while (planned.length < total && sequence.length > 0) {
    const track = sequence[i % sequence.length];
    push(track.id, track.durationMs, null);
    i += 1;
  }
  return planned;
}

export interface ReschedulePlan {
  keptCurrent: ExistingSegment | null;
  baseMs: number;
  newVersion: number;
  planned: PlannedSegment[];
}

/**
 * Schedule semantics for any dynamic change: the currently playing segment is
 * kept (with its own schedule_version), everything not yet started is replaced
 * with a fresh plan from the current boundary, and schedule_version increments.
 */
export function reschedulePlan(params: {
  nowMs: number;
  existing: readonly ExistingSegment[];
  scheduleVersion: number;
  rotation: readonly ScheduledTrack[];
  upcoming: readonly UpcomingEntry[];
  segmentCount: number;
}): ReschedulePlan {
  const current = findCurrentSegment(params.existing, params.nowMs);
  const baseMs = current ? current.endsAtMs : params.nowMs;
  const newVersion = params.scheduleVersion + 1;
  let rotationStartIndex = 0;
  if (current) {
    const index = params.rotation.findIndex((track) => track.id === current.trackId);
    rotationStartIndex = index >= 0 ? index + 1 : 0;
  }
  const planned = planSchedule({
    startMs: baseMs,
    rotation: params.rotation,
    rotationStartIndex,
    upcoming: params.upcoming,
    segmentCount: params.segmentCount,
    scheduleVersion: newVersion,
  });
  return { keptCurrent: current, baseMs, newVersion, planned };
}

/**
 * Builds the ordered track list for a complete fallback loop:
 * current track, already-materialized future segments, then rotation fill until
 * the loop covers at least one full library cycle.
 */
export function buildFallbackCycle(params: {
  currentTrackId: string | null;
  futureTrackIds: readonly string[];
  rotationTrackIds: readonly string[];
}): string[] {
  const ordered: string[] = [];
  if (params.currentTrackId) ordered.push(params.currentTrackId);
  ordered.push(...params.futureTrackIds);
  const rotation = params.rotationTrackIds;
  if (rotation.length === 0) return ordered;
  // Cover every rotation track once after the scheduled prefix so the loop is complete.
  const target = ordered.length + rotation.length;
  const last = ordered.length > 0 ? ordered[ordered.length - 1] : null;
  const lastIndex = last ? rotation.indexOf(last) : -1;
  let cursor = lastIndex >= 0 ? lastIndex + 1 : 0;
  while (ordered.length < target) {
    ordered.push(rotation[cursor % rotation.length]);
    cursor += 1;
  }
  return ordered;
}

/**
 * Builds a fallback cycle that can only contain eligible library tracks.
 * Stale current/future ids for taken-down or unavailable tracks are dropped
 * before choosing the cursor, so they cannot re-enter metadata or playback.
 */
export function buildEligibleFallbackCycle(params: {
  currentTrackId: string | null;
  futureTrackIds: readonly string[];
  rotationTrackIds: readonly string[];
  eligibleTrackIds: ReadonlySet<string>;
}): string[] {
  const isEligible = (id: string | null): id is string =>
    id !== null && params.eligibleTrackIds.has(id);
  return buildFallbackCycle({
    currentTrackId: isEligible(params.currentTrackId) ? params.currentTrackId : null,
    futureTrackIds: params.futureTrackIds.filter((id) => isEligible(id)),
    rotationTrackIds: params.rotationTrackIds.filter((id) => isEligible(id)),
  });
}
