/* Presentation mapping for POST /v1/requests and GET /v1/requests/:id outcomes.
 * Pure and unit-tested. Copy is derived only from structured fields (outcome,
 * request.status, queue_position, eta_seconds, disabled_reason, track) — never
 * from server prose or raw reason codes. */

import type { SongRequestResponse } from './api';

const FALLBACK_UNAVAILABLE = "New songs aren't being made right now, so we picked the closest match from the library.";
const FALLBACK_LIMIT = "You've reached today's limit for new songs, so we've queued a library pick instead.";
const FALLBACK_ACTIVE = "You already have a song in the studio. Here's a library pick in the meantime.";

export type OutcomeTone = 'matched' | 'degraded' | 'queued' | 'scheduled' | 'empty' | 'suggested';

export interface RequestOutcomePresentation {
  outcome: SongRequestResponse['outcome'];
  tone: OutcomeTone;
  title: string;
  description: string;
  /** Track shown on its own line when the title isn't already part of the description. */
  trackTitle: string | null;
  /** Quiet queue line, e.g. "#8 in line · about 15 min". */
  etaLine: string | null;
  /** The request has a confirmed place in the show. */
  scheduled: boolean;
  /** A queued song could not be finished. */
  failed: boolean;
  degraded: boolean;
}

/**
 * Human ETA. Seconds < 60 → "about 45 sec"; under an hour → "about 15 min";
 * otherwise "about 1 hr 5 min". Unknown/zero returns null (shown as "later in the show").
 */
export function humanizeEta(seconds: number | null | undefined): string | null {
  if (seconds === null || seconds === undefined || !Number.isFinite(seconds) || seconds <= 0) return null;
  if (seconds < 60) return `about ${Math.max(1, Math.round(seconds))} sec`;
  if (seconds < 3600) return `about ${Math.max(1, Math.round(seconds / 60))} min`;
  const totalMinutes = Math.round(seconds / 60);
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return minutes > 0 ? `about ${hours} hr ${minutes} min` : `about ${hours} hr`;
}

/** Queue line used when a request is waiting (never for a plain "you're next" match). */
export function formatQueueLine(position: number | null | undefined, etaSeconds: number | null | undefined): string | null {
  const eta = humanizeEta(etaSeconds);
  if (position !== null && position !== undefined && position > 1) {
    return `#${position} in line · ${eta ?? 'later in the show'}`;
  }
  if (position === 1) {
    return eta ? `#1 in line · ${eta}` : '#1 in line';
  }
  return eta;
}

/** Why a library pick was queued instead of a new song. Never returns the raw code. */
export function describeLibraryFallbackReason(code: string | null | undefined): string {
  switch (code) {
    case 'TOKEN_QUOTA_EXHAUSTED':
    case 'TOKEN_TEXT_QUOTA_EXHAUSTED':
    case 'GLOBAL_QUOTA_EXHAUSTED':
      return FALLBACK_LIMIT;
    case 'ACTIVE_GENERATION_EXISTS':
      return FALLBACK_ACTIVE;
    case 'FEATURE_DISABLED':
    case 'LIVE_GENERATION_DISABLED':
    case 'KILL_SWITCH_FORCE_LIBRARY_ONLY':
    case 'KILL_SWITCH_STOP_ALL_AI_GENERATION':
    case 'WORKER_OFFLINE':
    case 'NO_LIBRARY_TRACKS':
    case 'NO_MATCH':
    default:
      return FALLBACK_UNAVAILABLE;
  }
}

const FAILED_PRESENTATION = {
  title: "That one didn't come together.",
  description: "We couldn't finish making that song. Try sending it again, or try a different idea.",
} as const;

export function describeRequestOutcome(response: SongRequestResponse): RequestOutcomePresentation {
  const position = response.queue_position ?? response.request?.queue_position ?? null;
  const etaSeconds = response.eta_seconds ?? response.request?.eta_seconds ?? null;
  const eta = humanizeEta(etaSeconds);
  const trackTitle = response.track?.title ?? null;
  const status = response.request?.status ?? null;

  if (response.outcome === 'queued') {
    if (status === 'scheduled') {
      const description = position !== null && position > 1
        ? `It's #${position} in line for the show.`
        : 'It will play after the current song.';
      return {
        outcome: 'queued',
        tone: 'scheduled',
        title: 'Scheduled.',
        description,
        trackTitle,
        etaLine: eta,
        scheduled: true,
        failed: false,
        degraded: false,
      };
    }
    if (status === 'failed') {
      return {
        outcome: 'queued',
        tone: 'empty',
        title: FAILED_PRESENTATION.title,
        description: FAILED_PRESENTATION.description,
        trackTitle: null,
        etaLine: null,
        scheduled: false,
        failed: true,
        degraded: false,
      };
    }
    return {
      outcome: 'queued',
      tone: 'queued',
      title: 'Your song is in the studio.',
      description: "We'll add it to the show as soon as it's ready.",
      trackTitle: null,
      etaLine: formatQueueLine(position, etaSeconds),
      scheduled: false,
      failed: false,
      degraded: false,
    };
  }

  if (response.outcome === 'library_match') {
    if (response.degraded) {
      return {
        outcome: 'library_match',
        tone: 'degraded',
        title: 'A library pick for now.',
        description: describeLibraryFallbackReason(response.disabled_reason),
        trackTitle,
        etaLine: formatQueueLine(position, etaSeconds),
        scheduled: false,
        failed: false,
        degraded: true,
      };
    }
    if (position !== null && position === 1) {
      return {
        outcome: 'library_match',
        tone: 'matched',
        title: "You're next.",
        description: eta ? `Plays right after this song — ${eta}.` : 'Plays right after this song.',
        trackTitle,
        etaLine: null,
        scheduled: false,
        failed: false,
        degraded: false,
      };
    }
    if (position !== null && position > 1) {
      return {
        outcome: 'library_match',
        tone: 'matched',
        title: "You're in line.",
        description: trackTitle ? `One of our library picks: ${trackTitle}.` : 'One of our library picks.',
        trackTitle: null,
        etaLine: formatQueueLine(position, etaSeconds),
        scheduled: false,
        failed: false,
        degraded: false,
      };
    }
    return {
      outcome: 'library_match',
      tone: 'matched',
      title: 'From the library.',
      description: trackTitle ? `We've added a library pick to the show: ${trackTitle}.` : "We've added a library pick to the show.",
      trackTitle: null,
      etaLine: eta,
      scheduled: false,
      failed: false,
      degraded: false,
    };
  }

  if (response.request?.status === 'failed') {
    return {
      outcome: 'no_match',
      tone: 'empty',
      title: FAILED_PRESENTATION.title,
      description: FAILED_PRESENTATION.description,
      trackTitle: null,
      etaLine: null,
      scheduled: false,
      failed: true,
      degraded: response.degraded,
    };
  }

  if (response.similar_tracks.length > 0) {
    return {
      outcome: 'no_match',
      tone: 'suggested',
      title: 'Nothing exact, but these are close.',
      description: 'Pick one of these library songs to add it to the show.',
      trackTitle: null,
      etaLine: null,
      scheduled: false,
      failed: false,
      degraded: response.degraded,
    };
  }

  return {
    outcome: 'no_match',
    tone: 'empty',
    title: 'No match for that one yet.',
    description: 'Try a mood, a genre, or an instrument — or rephrase it.',
    trackTitle: null,
    etaLine: null,
    scheduled: false,
    failed: false,
    degraded: response.degraded,
  };
}

/** True while a queued song is still being made and the drawer should keep checking. */
export function shouldPollRequest(response: SongRequestResponse | null | undefined): boolean {
  if (!response) return false;
  if (response.outcome !== 'queued') return false;
  const id = response.request_id ?? response.request?.id ?? null;
  if (!id) return false;
  const status = response.request?.status ?? null;
  return status !== 'scheduled' && status !== 'failed';
}
