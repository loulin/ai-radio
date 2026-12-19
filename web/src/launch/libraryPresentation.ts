/* Library presentation helpers: keep the list clean and localize fixed voice labels. */

import { sourceTranslate, type Translate } from './i18nCore';

const CJK = /[\u3400-\u9fff]/;

const KNOWN_VOICES: Record<string, string> = {
  '轻快男声': 'Bright male vocal',
  '温暖男声': 'Warm male vocal',
  '清澈女声': 'Clear female vocal',
  '慵懒女声': 'Languid female vocal',
  '男声嘶吼合唱': 'Raw male choir',
};

/** Human, English voice label. Returns null for instrumental / unknown non-English values. */
export function humanizeVoiceLabel(
  vocalStyle: string | null | undefined,
  t: Translate = sourceTranslate,
): string | null {
  const raw = (vocalStyle ?? '').trim();
  if (!raw) return null;
  const lower = raw.toLowerCase();
  if (lower === 'instrumental' || lower === 'none' || lower === 'n/a' || lower === '纯音乐') return null;
  const known = KNOWN_VOICES[raw];
  if (known) return t(known);
  if (CJK.test(raw)) {
    if (raw.includes('男声') && raw.includes('合唱')) return t('Male choir');
    if (raw.includes('男声')) return raw.includes('轻快') ? t('Bright male vocal') : raw.includes('温暖') ? t('Warm male vocal') : t('Male vocal');
    if (raw.includes('女声')) return raw.includes('清澈') ? t('Clear female vocal') : raw.includes('慵懒') ? t('Languid female vocal') : raw.includes('温暖') ? t('Warm female vocal') : t('Female vocal');
    return null;
  }
  const words = raw.replace(/[_-]+/g, ' ').replace(/\s+/g, ' ').trim();
  if (!words) return null;
  const label = words.charAt(0).toUpperCase() + words.slice(1);
  return /\b(vocal|vocals|voice|voices|choir)\b/i.test(words) ? label : t('{label} vocal', { label });
}

const ARTIFACT_WORDS = '空灵混响氛围|木质温暖编曲|微光版|午夜现场感|慢板松弛律动';
const TRAILING_TIMECODE = /\s*[（(][^（）()]*#\d{1,2}:\d{2}[^（）()]*[）)]\s*$/u;
const TRAILING_ARTIFACT = new RegExp(`\\s*[（(][^（）()]*(?:${ARTIFACT_WORDS})[^（）()]*[）)]\\s*$`, 'u');

/**
 * Defensive cleanup for captions: strips generation artifacts such as
 * trailing "（微光版 #10:31）" tags and model tags. The backend migration supplies
 * the final English copy; this only removes leftovers if any slip through.
 */
export function cleanLibraryCaption(raw: string | null | undefined): string {
  let text = (raw ?? '').trim();
  if (!text) return '';
  // Model / source tags can trail the caption; remove them before looking for a trailing artifact.
  text = text.replace(/\bace[-_ ]?music\b/gi, '').trim();
  let changed = true;
  while (changed) {
    changed = false;
    const next = text.replace(TRAILING_TIMECODE, '').replace(TRAILING_ARTIFACT, '').trim();
    if (next !== text) { text = next; changed = true; }
  }
  text = text.replace(/[（(]\s*[）)]/g, '');
  return text.replace(/\s{2,}/g, ' ').replace(/[\s·|,-]+$/g, '').trim();
}
