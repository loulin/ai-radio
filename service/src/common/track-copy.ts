import type { RequestSourceType } from '../modules/queue/infrastructure/entities/song-request.entity';

export type TrackLyricsSource = 'user' | 'llm' | 'none';
export type TrackTitleSource = 'llm' | 'fallback' | 'user';

export type TrackCopyWarningCode =
  | 'user_lyrics_override'
  | 'autofill_lyrics_blocked'
  | 'instrumental_lyrics_blocked'
  | 'worker_lyrics_source_conflict'
  | 'worker_lyrics_source_without_content';

export interface TrackCopyRequestFacts {
  lyrics?: string | null;
  sourceType: RequestSourceType;
  language: string;
}

export interface TrackCopyWorkerReport {
  lyrics?: string | null;
  lyricsSource?: string | null;
  titleSource?: string | null;
}

export interface ResolvedTrackCopy {
  lyrics: string | null;
  lyricsSource: TrackLyricsSource;
  titleSource: TrackTitleSource | null;
  warnings: TrackCopyWarningCode[];
}

function nonEmptyText(value: string | null | undefined): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : null;
}

function normalizeTitleSource(value: string | null | undefined): TrackTitleSource | null {
  return value === 'llm' || value === 'fallback' || value === 'user' ? value : null;
}

/**
 * The control plane is the authority for a track's final lyrics and provenance.
 *
 * - A listener-provided lyric always wins over any worker-reported lyrics.
 * - Autofill and instrumental requests never keep lyrics.
 * - Generated lyrics are kept only when the worker explicitly reports
 *   `lyrics_source = 'llm'` and actually supplies non-empty lyrics.
 * - Conflicting worker input is discarded (never persisted with a contradictory
 *   source) and surfaced as a warning code for the caller to log.
 */
export function resolveTrackCopy(input: {
  request: TrackCopyRequestFacts;
  worker: TrackCopyWorkerReport;
}): ResolvedTrackCopy {
  const warnings: TrackCopyWarningCode[] = [];
  const requestedLyrics = nonEmptyText(input.request.lyrics);
  const workerLyrics = nonEmptyText(input.worker.lyrics);
  const workerLyricsSource = input.worker.lyricsSource ?? null;
  const titleSource = normalizeTitleSource(input.worker.titleSource);

  if (requestedLyrics !== null) {
    if (workerLyrics !== null && workerLyrics !== requestedLyrics) {
      warnings.push('user_lyrics_override');
    }
    // Preserve the listener's original text verbatim (submitSongRequest already trims).
    const userLyrics = input.request.lyrics ?? requestedLyrics;
    return { lyrics: userLyrics, lyricsSource: 'user', titleSource, warnings };
  }

  const instrumental = input.request.language.trim().toLowerCase() === 'instrumental';
  if (input.request.sourceType === 'autofill' || instrumental) {
    if (workerLyrics !== null) {
      warnings.push(
        input.request.sourceType === 'autofill'
          ? 'autofill_lyrics_blocked'
          : 'instrumental_lyrics_blocked',
      );
    }
    return { lyrics: null, lyricsSource: 'none', titleSource, warnings };
  }

  if (workerLyrics !== null && workerLyricsSource === 'llm') {
    return { lyrics: workerLyrics, lyricsSource: 'llm', titleSource, warnings };
  }

  if (workerLyrics !== null) {
    warnings.push('worker_lyrics_source_conflict');
  } else if (workerLyricsSource === 'llm' || workerLyricsSource === 'user') {
    warnings.push('worker_lyrics_source_without_content');
  }
  return { lyrics: null, lyricsSource: 'none', titleSource, warnings };
}

/**
 * Decides whether an evicted track's lyrics may be re-submitted as listener lyrics.
 *
 * Only a recorded `lyrics_source = 'user'` may be carried over. Generated lyrics
 * must not be reclassified as user-authored: a regenerate request may then
 * randomly generate new lyrics or remain instrumental instead.
 *
 * Tracks created before `lyrics_source` existed lack the field entirely; keep
 * their lyrics for backwards compatibility (legacy user lyrics).
 */
export function resolveRegenerateLyrics(input: {
  lyrics?: string | null;
  generationParamsJson?: Record<string, unknown> | null;
}): string | null {
  const lyrics = nonEmptyText(input.lyrics);
  if (lyrics === null) return null;
  const rawSource = input.generationParamsJson?.lyrics_source;
  if (rawSource === undefined || rawSource === null) return lyrics;
  return rawSource === 'user' ? lyrics : null;
}
