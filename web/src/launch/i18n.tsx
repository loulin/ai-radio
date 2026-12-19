import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from 'react';
import {
  DEFAULT_LOCALE,
  LOCALE_META,
  LOCALES,
  applyDocumentLocale,
  createTranslator,
  detectLocale,
  persistLocale,
  sourceTranslate,
  type CatalogOverrides,
  type Locale,
  type LocaleMeta,
  type Translate,
} from './i18nCore';

export * from './i18nCore';

interface I18nContextValue {
  locale: Locale;
  setLocale: (locale: Locale) => void;
  t: Translate;
  meta: LocaleMeta;
  locales: readonly Locale[];
}

const FallbackI18nContext: I18nContextValue = {
  locale: DEFAULT_LOCALE,
  setLocale: () => {},
  t: sourceTranslate,
  meta: LOCALE_META[DEFAULT_LOCALE],
  locales: LOCALES,
};

const I18nContext = createContext<I18nContextValue>(FallbackI18nContext);

interface I18nProviderProps {
  children: ReactNode;
  initialLocale?: Locale;
  /** Test-only overrides; production catalogs come from the JSON files. */
  messages?: CatalogOverrides;
}

export function I18nProvider({ children, initialLocale, messages }: I18nProviderProps) {
  const [locale, setLocaleState] = useState<Locale>(() => {
    const initial = initialLocale ?? detectLocale();
    applyDocumentLocale(initial);
    return initial;
  });
  const setLocale = useCallback((next: Locale) => setLocaleState(next), []);
  const t = useMemo<Translate>(() => createTranslator(locale, messages), [locale, messages]);

  useEffect(() => {
    applyDocumentLocale(locale);
    persistLocale(locale);
  }, [locale]);

  const value = useMemo<I18nContextValue>(
    () => ({ locale, setLocale, t, meta: LOCALE_META[locale], locales: LOCALES }),
    [locale, setLocale, t],
  );

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}

export function useI18n(): I18nContextValue {
  return useContext(I18nContext);
}

/** Fill {placeholders} with React nodes (for links inside a translated sentence). */
export function interpolateNodes(
  template: string,
  values: Record<string, ReactNode>,
): ReactNode[] {
  return template.split(/(\{[A-Za-z_][A-Za-z0-9_]*\})/g).map((part, index) => {
    const match = /^\{([A-Za-z_][A-Za-z0-9_]*)\}$/.exec(part);
    if (match && Object.prototype.hasOwnProperty.call(values, match[1])) {
      return <span key={`node-${index}`}>{values[match[1]]}</span>;
    }
    return part;
  });
}
