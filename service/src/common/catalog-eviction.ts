/**
 * Eviction is limited to tracks created by song generation (their id appears as
 * song_requests.result_track_id). Curated/imported catalog tracks are never
 * evictable, and pinned/current/upcoming tracks stay protected.
 */
export function filterEvictableTracks<T extends { id: string }>(
  candidates: readonly T[],
  generatedTrackIds: ReadonlySet<string>,
  protectedIds: ReadonlySet<string>,
): T[] {
  return candidates.filter(
    (track) => generatedTrackIds.has(track.id) && !protectedIds.has(track.id),
  );
}
