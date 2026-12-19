export interface TrackTitleFields {
  title?: string | null;
  caption?: string | null;
}

/** The generated short title is the primary display label; caption is full-prompt fallback only. */
export function displayTrackTitle(track: TrackTitleFields): string {
  const title = track.title?.trim();
  if (title) return title;
  return track.caption?.trim() ?? '';
}
