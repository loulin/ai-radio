/* Presentation mapping for POST /v1/requests and GET /v1/requests/:id outcomes.
 * Pure and unit-tested. Copy is derived only from structured fields (outcome,
 * request.status, queue_position, eta_seconds, disabled_reason, track) — never
 * from server prose or raw reason codes.
 *
 * Every user-facing string is a translation key (the exact English source). The
 * optional Translate argument is supplied by the React layer; helpers default
 * to the English source so pure callers keep working. */

import type { SongRequestResponse } from './api';
import { sourceTranslate, type Translate } from './i18nCore';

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
export function humanizeEta(seconds: number | null | undefined, t: Translate = sourceTranslate): string | null {
  if (seconds === null || seconds === undefined || !Number.isFinite(seconds) || seconds <= 0) return null;
  if (seconds < 60) return t('about {count} sec', { count: Math.max(1, Math.round(seconds)) });
  if (seconds < 3600) return t('about {count} min', { count: Math.max(1, Math.round(seconds / 60)) });
  const totalMinutes = Math.round(seconds / 60);
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return minutes > 0
    ? t('about {hours} hr {minutes} min', { hours, minutes })
    : t('about {hours} hr', { hours });
}

/** Queue line used when a request is waiting (never for a plain "you're next" match). */
export function formatQueueLine(
  position: number | null | undefined,
  etaSeconds: number | null | undefined,
  t: Translate = sourceTranslate,
): string | null {
  const eta = humanizeEta(etaSeconds, t);
  if (position !== null && position !== undefined && position > 1) {
    return t('#{position} in line · {eta}', { position, eta: eta ?? t('later in the show') });
  }
  if (position === 1) {
    return eta ? t('#1 in line · {eta}', { eta }) : t('#1 in line');
  }
  return eta;
}

/** Why a library pick was queued instead of a new song. Never returns the raw code. */
export function describeLibraryFallbackReason(
  code: string | null | undefined,
  t: Translate = sourceTranslate,
): string {
  switch (code) {
    case 'TOKEN_QUOTA_EXHAUSTED':
    case 'TOKEN_TEXT_QUOTA_EXHAUSTED':
    case 'GLOBAL_QUOTA_EXHAUSTED':
      return t("You've reached today's limit for new songs, so we've queued a library pick instead.");
    case 'ACTIVE_GENERATION_EXISTS':
      return t("You already have a song in the studio. Here's a library pick in the meantime.");
    case 'FEATURE_DISABLED':
    case 'LIVE_GENERATION_DISABLED':
    case 'KILL_SWITCH_FORCE_LIBRARY_ONLY':
    case 'KILL_SWITCH_STOP_ALL_AI_GENERATION':
    case 'WORKER_OFFLINE':
    case 'NO_LIBRARY_TRACKS':
    case 'NO_MATCH':
    default:
      return t("New songs aren't being made right now, so we picked the closest match from the library.");
  }
}

export function describeRequestOutcome(
  response: SongRequestResponse,
  t: Translate = sourceTranslate,
): RequestOutcomePresentation {
  const position = response.queue_position ?? response.request?.queue_position ?? null;
  const etaSeconds = response.eta_seconds ?? response.request?.eta_seconds ?? null;
  const eta = humanizeEta(etaSeconds, t);
  const trackTitle = response.track?.title ?? null;
  const status = response.request?.status ?? null;
  const failedTitle = t("That one didn't come together.");
  const failedDescription = t("We couldn't finish making that song. Try sending it again, or try a different idea.");

  if (response.outcome === 'queued') {
    if (status === 'scheduled' || status === 'completed') {
      const description = position !== null && position > 1
        ? t("It's #{position} in line for the show.", { position })
        : t('It will play after the current song.');
      return {
        outcome: 'queued',
        tone: 'scheduled',
        title: t('Scheduled.'),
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
        title: failedTitle,
        description: failedDescription,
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
      title: t('Your song is in the studio.'),
      description: t("We'll add it to the show as soon as it's ready."),
      trackTitle: null,
      etaLine: formatQueueLine(position, etaSeconds, t),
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
        title: t('A library pick for now.'),
        description: describeLibraryFallbackReason(response.disabled_reason, t),
        trackTitle,
        etaLine: formatQueueLine(position, etaSeconds, t),
        scheduled: false,
        failed: false,
        degraded: true,
      };
    }
    if (position !== null && position === 1) {
      return {
        outcome: 'library_match',
        tone: 'matched',
        title: t("You're next."),
        description: eta ? t('Plays right after this song — {eta}.', { eta }) : t('Plays right after this song.'),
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
        title: t("You're in line."),
        description: trackTitle
          ? t('One of our library picks: {title}.', { title: trackTitle })
          : t('One of our library picks.'),
        trackTitle: null,
        etaLine: formatQueueLine(position, etaSeconds, t),
        scheduled: false,
        failed: false,
        degraded: false,
      };
    }
    return {
      outcome: 'library_match',
      tone: 'matched',
      title: t('From the library.'),
      description: trackTitle
        ? t("We've added a library pick to the show: {title}.", { title: trackTitle })
        : t("We've added a library pick to the show."),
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
      title: failedTitle,
      description: failedDescription,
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
      title: t('Nothing exact, but these are close.'),
      description: t('Pick one of these library songs to add it to the show.'),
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
    title: t('No match for that one yet.'),
    description: t('Try a mood, a genre, or an instrument — or rephrase it.'),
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
  // Bounded polling has its own attempt counter in RequestDrawer; every terminal status stops here.
  return status !== 'scheduled' && status !== 'completed' && status !== 'failed';
}
