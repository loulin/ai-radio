import type { PlayQueueItemType, TrackDto } from '../types/radio';
import type { MessageKey, Translate } from '../i18n';

const ITEM_TYPE_LABELS: Record<PlayQueueItemType, MessageKey> = {
  requested: '听众点歌',
  replay: '经典回放',
  cached_fallback: '先听老歌',
  autofill: '电台精选',
};

/** Like formatDuration, but always leaves room for the two-digit clock rhythm. */
export function formatTimecode(seconds: number | null | undefined): string {
  if (seconds === null || seconds === undefined || !Number.isFinite(seconds) || seconds < 0) {
    return '--:--';
  }
  const total = Math.floor(seconds);
  const mins = Math.floor(total / 60);
  const secs = total % 60;
  return `${mins.toString().padStart(2, '0')}:${secs.toString().padStart(2, '0')}`;
}

/**
 * A room snapshot can be a few seconds behind the audio element, and an older
 * record may briefly overrun its duration. Fold that value back into the
 * current track so the quiet clock stays musical rather than showing 400:00.
 */
export function fitPlaybackSeconds(
  elapsedSeconds: number | null | undefined,
  durationSeconds: number | null | undefined,
): number {
  const elapsed = Math.max(0, Math.floor(elapsedSeconds ?? 0));
  const duration = Math.floor(durationSeconds ?? 0);
  if (duration <= 0) return elapsed;
  return elapsed > duration ? elapsed % duration : Math.min(elapsed, duration);
}

function firstClause(caption: string): string {
  return caption
    .replace(/[（(][^）)]*[）)]/g, '')
    .split(/[，,。；;]/)[0]
    .trim();
}

/** A two-part mood line for the On Air title, built from real track fields. */
export function describeTrack(track: TrackDto, fallback = '深夜电台选曲'): string {
  const mood = firstClause(track.caption ?? '');
  const voice = track.vocal_style?.trim() ?? '';
  if (mood && voice && !mood.toLowerCase().includes(voice.toLowerCase())) return `${mood} · ${voice}`;
  return mood || voice || fallback;
}

export function itemTypeLabel(type: PlayQueueItemType | null | undefined, t: Translate = (key) => key): string {
  return type ? t(ITEM_TYPE_LABELS[type]) : t('电台选曲');
}

export function trackByline(track: TrackDto): string {
  const voice = track.vocal_style?.trim();
  return voice ? `${track.duration_sec} 秒 · ${voice}` : `${track.duration_sec} 秒 · 深夜电台`;
}
