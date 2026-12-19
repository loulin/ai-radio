/* Thin, failure-tolerant Media Session adapter. Browsers without it keep working unchanged. */

import { sourceTranslate, type Translate } from './i18nCore';

export type MediaPlaybackState = 'none' | 'paused' | 'playing';

interface MediaSessionTarget {
  metadata: unknown;
  playbackState: string;
  setActionHandler(action: string, handler: (() => void) | null): void;
}

interface MediaMetadataConstructor {
  new (init: { title?: string; artist?: string; album?: string }): unknown;
}

type MediaNavigator = { mediaSession?: MediaSessionTarget };

function mediaSession(): MediaSessionTarget | null {
  try {
    if (typeof navigator === 'undefined') return null;
    const nav = navigator as unknown as MediaNavigator;
    return nav.mediaSession ?? null;
  } catch {
    return null;
  }
}

function metadataConstructor(): MediaMetadataConstructor | null {
  try {
    const holder = globalThis as unknown as { MediaMetadata?: MediaMetadataConstructor };
    return typeof holder.MediaMetadata === 'function' ? holder.MediaMetadata : null;
  } catch {
    return null;
  }
}

export interface MediaSessionHandlers {
  onPlay: () => void;
  onPause: () => void;
  onStop?: () => void;
}

/** Register only play, pause and stop; returns an uninstall function. */
export function installMediaSessionHandlers(handlers: MediaSessionHandlers): () => void {
  const session = mediaSession();
  if (!session || typeof session.setActionHandler !== 'function') return () => {};
  const safeSet = (action: string, listener: (() => void) | null) => {
    try {
      session.setActionHandler(action, listener);
    } catch {
      // Older browsers reject unknown actions; ignore those only.
    }
  };
  safeSet('play', handlers.onPlay);
  safeSet('pause', handlers.onPause);
  safeSet('stop', handlers.onStop ?? handlers.onPause);
  return () => {
    safeSet('play', null);
    safeSet('pause', null);
    safeSet('stop', null);
  };
}

export function updateMediaSessionMetadata(track: { title: string } | null, t: Translate = sourceTranslate): void {
  const session = mediaSession();
  if (!session) return;
  const Metadata = metadataConstructor();
  try {
    session.metadata = track && Metadata
      ? new Metadata({ title: track.title, artist: 'Midnight FM', album: t('Live radio') })
      : null;
  } catch {
    // Metadata is best-effort.
  }
}

export function updateMediaSessionPlaybackState(state: MediaPlaybackState): void {
  const session = mediaSession();
  if (!session) return;
  try {
    session.playbackState = state;
  } catch {
    // Playback state is best-effort.
  }
}
