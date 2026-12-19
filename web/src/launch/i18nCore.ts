/* Runtime-neutral localization core for the mounted launch app.
 * Message keys are the exact English source strings; en.json is the canonical manifest. */

import enMessages from './i18n/messages/en.json';
import zhCNMessages from './i18n/messages/zh-CN.json';
import jaMessages from './i18n/messages/ja.json';
import koMessages from './i18n/messages/ko.json';
import esMessages from './i18n/messages/es.json';
import frMessages from './i18n/messages/fr.json';
import deMessages from './i18n/messages/de.json';
import ptMessages from './i18n/messages/pt.json';
import ruMessages from './i18n/messages/ru.json';
import arMessages from './i18n/messages/ar.json';

export const LOCALES = ['en', 'zh-CN', 'ja', 'ko', 'es', 'fr', 'de', 'pt', 'ru', 'ar'] as const;
export type Locale = (typeof LOCALES)[number];
export const DEFAULT_LOCALE: Locale = 'en';
export const LOCALE_STORAGE_KEY = 'midnight_fm_locale';

export interface LocaleMeta {
  nativeName: string;
  short: string;
  dir: 'ltr' | 'rtl';
}

export const LOCALE_META: Record<Locale, LocaleMeta> = {
  en: { nativeName: 'English', short: 'EN', dir: 'ltr' },
  'zh-CN': { nativeName: '简体中文', short: '中', dir: 'ltr' },
  ja: { nativeName: '日本語', short: '日', dir: 'ltr' },
  ko: { nativeName: '한국어', short: '한', dir: 'ltr' },
  es: { nativeName: 'Español', short: 'ES', dir: 'ltr' },
  fr: { nativeName: 'Français', short: 'FR', dir: 'ltr' },
  de: { nativeName: 'Deutsch', short: 'DE', dir: 'ltr' },
  pt: { nativeName: 'Português', short: 'PT', dir: 'ltr' },
  ru: { nativeName: 'Русский', short: 'RU', dir: 'ltr' },
  ar: { nativeName: 'العربية', short: 'ع', dir: 'rtl' },
};

export type Catalog = Readonly<Record<string, string>>;
export type Translate = (key: string, vars?: Record<string, string | number>) => string;

export const EN_MESSAGES: Catalog = enMessages;

/** Bundled catalogs. Non-English files start as {} placeholders; missing keys fall back to English. */
export const MESSAGES: Record<Locale, Catalog> = {
  en: EN_MESSAGES,
  'zh-CN': zhCNMessages,
  ja: jaMessages,
  ko: koMessages,
  es: esMessages,
  fr: frMessages,
  de: deMessages,
  pt: ptMessages,
  ru: ruMessages,
  ar: arMessages,
};

export type CatalogOverrides = Partial<Record<Locale, Catalog>>;

export function isLocale(value: unknown): value is Locale {
  return typeof value === 'string' && (LOCALES as readonly string[]).includes(value);
}

/** Match a browser language tag such as es-419, pt-BR or zh-Hant to a supported locale. */
export function matchLocale(tag: string): Locale | null {
  const normalized = tag.trim().toLowerCase().replace(/_/g, '-');
  if (!normalized) return null;
  const prefix = normalized.split('-')[0];
  if (prefix === 'zh') return 'zh-CN';
  return LOCALES.find((locale) => locale.toLowerCase() === prefix) ?? null;
}

function localeFromTag(tag: string | null | undefined): Locale | null {
  if (!tag) return null;
  const trimmed = tag.trim();
  if (!trimmed) return null;
  if (isLocale(trimmed)) return trimmed;
  return matchLocale(trimmed);
}

export function interpolate(text: string, vars?: Record<string, string | number>): string {
  if (!vars) return text;
  return text.replace(/\{(\w+)\}/g, (placeholder, name: string) => {
    const value = vars[name];
    return value === undefined ? placeholder : String(value);
  });
}

/** Used where no provider is present (tests, pure helpers): English source keys as-is. */
export const sourceTranslate: Translate = (key, vars) => interpolate(key, vars);

export function translateMessage(
  locale: Locale,
  key: string,
  vars?: Record<string, string | number>,
  overrides?: CatalogOverrides,
): string {
  const override = overrides?.[locale]?.[key];
  const local = override || MESSAGES[locale]?.[key];
  const text = local || EN_MESSAGES[key] || key;
  return interpolate(text, vars);
}

export function createTranslator(locale: Locale, overrides?: CatalogOverrides): Translate {
  return (key, vars) => translateMessage(locale, key, vars, overrides);
}

export interface LocaleSources {
  /** window.location.search, e.g. ?lang=ja */
  search?: string | null;
  /** localStorage value for midnight_fm_locale */
  stored?: string | null;
  /** navigator.languages (or [navigator.language]) */
  languages?: readonly (string | null | undefined)[] | null;
}

/** ?lang= (valid tags only) > stored choice > browser language prefix > en. */
export function resolveLocale(sources: LocaleSources): Locale {
  let query: string | null = null;
  try {
    query = new URLSearchParams(sources.search ?? '').get('lang');
  } catch {
    query = null;
  }
  const fromQuery = localeFromTag(query);
  if (fromQuery) return fromQuery;
  const fromStorage = localeFromTag(sources.stored);
  if (fromStorage) return fromStorage;
  for (const language of sources.languages ?? []) {
    if (!language) continue;
    const matched = localeFromTag(language);
    if (matched) return matched;
  }
  return DEFAULT_LOCALE;
}

export function readLocaleSources(): LocaleSources {
  let search: string | null = null;
  let stored: string | null = null;
  try {
    if (typeof window !== 'undefined') {
      search = window.location.search;
      stored = window.localStorage.getItem(LOCALE_STORAGE_KEY);
    }
  } catch {
    // Storage and location can be unavailable in privacy-restricted contexts.
  }
  let languages: readonly string[] = [];
  try {
    if (typeof navigator !== 'undefined') {
      languages = navigator.languages?.length ? navigator.languages : navigator.language ? [navigator.language] : [];
    }
  } catch {
    languages = [];
  }
  return { search, stored, languages };
}

export function detectLocale(): Locale {
  return resolveLocale(readLocaleSources());
}

/** Set <html lang> and <html dir> before the first React render (no page flash). */
export function applyDocumentLocale(locale: Locale): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  root.lang = locale;
  root.dir = LOCALE_META[locale].dir;
}

/** Persist the choice and mirror it into ?lang= while keeping every other query param. */
export function persistLocale(locale: Locale): void {
  try {
    window.localStorage.setItem(LOCALE_STORAGE_KEY, locale);
  } catch {
    // Keep the in-memory preference when storage is unavailable.
  }
  try {
    const url = new URL(window.location.href);
    url.searchParams.set('lang', locale);
    window.history.replaceState(window.history.state, '', `${url.pathname}${url.search}${url.hash}`);
  } catch {
    // The URL mirror is a convenience; the in-memory locale still applies.
  }
}

/** Sync the HTML lang/dir immediately; the Provider persists after render. */
export function initLaunchLocale(): Locale {
  const locale = detectLocale();
  applyDocumentLocale(locale);
  return locale;
}
