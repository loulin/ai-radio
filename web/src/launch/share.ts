/* Track share links: origin + '/?track=' + uuid, native share sheet, clipboard fallback. */

import { sourceTranslate, type Translate } from './i18nCore';

export type ShareOutcome = 'shared' | 'copied' | 'cancelled' | 'failed';

export interface ShareClipboard {
  writeText(text: string): Promise<void>;
}

export interface ShareNavigator {
  share?: (data: { title?: string; text?: string; url?: string }) => Promise<void>;
  clipboard?: ShareClipboard;
}

export interface ShareTrackOptions {
  title: string;
  url: string;
  navigator?: ShareNavigator;
  copy?: (text: string) => Promise<boolean>;
  /** Optional translator for the share-sheet sentence; defaults to English. */
  translate?: Translate;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isTrackUuid(value: string): boolean {
  return UUID_PATTERN.test(value);
}

/** Raw ?track= value for the share landing; null when absent or blank. */
export function parseShareTrackParam(search: string): string | null {
  try {
    const value = new URLSearchParams(search).get('track');
    const trimmed = value?.trim() ?? '';
    return trimmed ? trimmed.toLowerCase() : null;
  } catch {
    return null;
  }
}

export function buildTrackShareUrl(webOrigin: string, trackId: string): string {
  return `${webOrigin.replace(/\/+$/, '')}/?track=${encodeURIComponent(trackId.trim().toLowerCase())}`;
}

function defaultNavigator(): ShareNavigator | undefined {
  try {
    if (typeof navigator === 'undefined') return undefined;
    const share = typeof navigator.share === 'function'
      ? (data: { title?: string; text?: string; url?: string }) => navigator.share(data)
      : undefined;
    let clipboard: ShareClipboard | undefined;
    try {
      if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
        clipboard = { writeText: (text: string) => navigator.clipboard.writeText(text) };
      }
    } catch {
      clipboard = undefined;
    }
    return { share, clipboard };
  } catch {
    return undefined;
  }
}

function legacyCopy(text: string): boolean {
  try {
    if (typeof document === 'undefined' || !document.body) return false;
    const area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.top = '0';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.focus();
    area.select();
    const ok = typeof document.execCommand === 'function' && document.execCommand('copy');
    document.body.removeChild(area);
    return ok;
  } catch {
    return false;
  }
}

export async function copyTextToClipboard(text: string, nav?: ShareNavigator): Promise<boolean> {
  const target = nav ?? defaultNavigator();
  try {
    if (target?.clipboard?.writeText) {
      await target.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Permission denied or insecure context: try the older selection copy below.
  }
  return legacyCopy(text);
}

/** Short status copy shown after a share attempt. */
export function shareOutcomeMessage(
  outcome: 'shared' | 'copied' | 'failed',
  t: Translate = sourceTranslate,
): string {
  if (outcome === 'shared') return t('Shared.');
  if (outcome === 'copied') return t('Link copied.');
  return t("Couldn't copy the link. Copy it here:");
}

export async function shareTrackLink(options: ShareTrackOptions): Promise<ShareOutcome> {
  const nav = options.navigator ?? defaultNavigator();
  if (nav && typeof nav.share === 'function') {
    const t = options.translate ?? sourceTranslate;
    try {
      await nav.share({
        title: `${options.title} — Midnight FM`,
        text: t('Listen to {title} on Midnight FM', { title: options.title }),
        url: options.url,
      });
      return 'shared';
    } catch (error) {
      const name = typeof error === 'object' && error !== null && 'name' in error
        ? String((error as { name?: unknown }).name)
        : '';
      if (name === 'AbortError') return 'cancelled';
      // Other share failures fall back to copying the link.
    }
  }
  const copied = options.copy ? await options.copy(options.url) : await copyTextToClipboard(options.url, nav);
  return copied ? 'copied' : 'failed';
}
