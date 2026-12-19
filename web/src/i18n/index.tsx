import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from 'react';
import type { MessageKey } from './zh-CN';
import { zhCN } from './zh-CN';
import { en } from './en';
import { ja } from './ja';
import { ko } from './ko';
import { es } from './es';
import { fr } from './fr';
import { de } from './de';
import { pt } from './pt';
import { ru } from './ru';
import { ar } from './ar';

export const LOCALES = ['zh-CN', 'en', 'ja', 'ko', 'es', 'fr', 'de', 'pt', 'ru', 'ar'] as const;
export type Locale = (typeof LOCALES)[number];

export interface LocaleMeta {
  nativeName: string;
  short: string;
  dir: 'ltr' | 'rtl';
}

export const LOCALE_META: Record<Locale, LocaleMeta> = {
  'zh-CN': { nativeName: '简体中文', short: '中', dir: 'ltr' },
  en: { nativeName: 'English', short: 'EN', dir: 'ltr' },
  ja: { nativeName: '日本語', short: '日', dir: 'ltr' },
  ko: { nativeName: '한국어', short: '한', dir: 'ltr' },
  es: { nativeName: 'Español', short: 'ES', dir: 'ltr' },
  fr: { nativeName: 'Français', short: 'FR', dir: 'ltr' },
  de: { nativeName: 'Deutsch', short: 'DE', dir: 'ltr' },
  pt: { nativeName: 'Português', short: 'PT', dir: 'ltr' },
  ru: { nativeName: 'Русский', short: 'RU', dir: 'ltr' },
  ar: { nativeName: 'العربية', short: 'ع', dir: 'rtl' },
};

export const MESSAGES: Record<Locale, Record<MessageKey, string>> = {
  'zh-CN': zhCN,
  en,
  ja,
  ko,
  es,
  fr,
  de,
  pt,
  ru,
  ar,
};

export type Translate = (key: MessageKey, vars?: Record<string, string | number>) => string;

export function isLocale(value: unknown): value is Locale {
  return typeof value === 'string' && (LOCALES as readonly string[]).includes(value);
}

/** Match a browser language tag such as es-419 or pt-BR to a supported locale. */
export function matchLocale(tag: string): Locale | null {
  const normalized = tag.trim().toLowerCase().replace('_', '-');
  if (!normalized) return null;
  if (normalized === 'zh-cn') return 'zh-CN';
  const prefix = normalized.split('-')[0];
  if (prefix === 'zh') return 'zh-CN';
  return LOCALES.find((locale) => locale.toLowerCase() === prefix) ?? null;
}

export function translateMessage(
  locale: Locale,
  key: MessageKey,
  vars?: Record<string, string | number>,
): string {
  let text: string = MESSAGES[locale][key] ?? zhCN[key] ?? key;
  if (vars) {
    text = text.replace(/\{(\w+)\}/g, (placeholder, name: string) => {
      const value = vars[name];
      return value === undefined ? placeholder : String(value);
    });
  }
  return text;
}

const LOCALE_STORAGE_KEY = 'midnight_fm_locale';

function getInitialLocale(): Locale {
  try {
    const query = new URLSearchParams(window.location.search).get('lang');
    if (query) {
      const matched = isLocale(query) ? query : matchLocale(query);
      if (matched) return matched;
    }
    const stored = window.localStorage.getItem(LOCALE_STORAGE_KEY);
    if (stored) {
      const matched = isLocale(stored) ? stored : matchLocale(stored);
      if (matched) return matched;
    }
  } catch {
    // Storage can be unavailable in privacy-restricted contexts.
  }
  const candidates = navigator.languages?.length ? navigator.languages : [navigator.language];
  for (const candidate of candidates) {
    if (!candidate) continue;
    const matched = matchLocale(candidate);
    if (matched) return matched;
  }
  return 'zh-CN';
}

interface I18nContextValue {
  locale: Locale;
  setLocale: (locale: Locale) => void;
  t: Translate;
  meta: LocaleMeta;
}

const I18nContext = createContext<I18nContextValue | null>(null);

export function I18nProvider({ children }: { children: ReactNode }) {
  const [locale, setLocaleState] = useState<Locale>(getInitialLocale);
  const setLocale = useCallback((next: Locale) => setLocaleState(next), []);
  const t = useCallback<Translate>((key, vars) => translateMessage(locale, key, vars), [locale]);

  useEffect(() => {
    const meta = LOCALE_META[locale];
    document.documentElement.lang = locale;
    document.documentElement.dir = meta.dir;
    try {
      window.localStorage.setItem(LOCALE_STORAGE_KEY, locale);
    } catch {
      // Keep the in-memory preference when storage is not available.
    }
    try {
      const url = new URL(window.location.href);
      if (locale === 'zh-CN') url.searchParams.delete('lang');
      else url.searchParams.set('lang', locale);
      window.history.replaceState(window.history.state, '', url);
    } catch {
      // A URL update is a convenience, not a requirement for the locale.
    }
  }, [locale]);

  const value = useMemo<I18nContextValue>(
    () => ({ locale, setLocale, t, meta: LOCALE_META[locale] }),
    [locale, setLocale, t],
  );

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}

export function useI18n(): I18nContextValue {
  const value = useContext(I18nContext);
  if (!value) throw new Error('useI18n must be used inside I18nProvider');
  return value;
}

export type { MessageKey };
export { zhCN };
