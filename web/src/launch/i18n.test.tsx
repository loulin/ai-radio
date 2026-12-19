import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { LaunchApp } from './LaunchApp';
import {
  EN_MESSAGES,
  I18nProvider,
  LOCALES,
  LOCALE_META,
  LOCALE_STORAGE_KEY,
  MESSAGES,
  applyDocumentLocale,
  createTranslator,
  initLaunchLocale,
  matchLocale,
  resolveLocale,
  translateMessage,
  useI18n,
  type Locale,
} from './i18n';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const SOURCE_FILES = import.meta.glob('./*.{ts,tsx}', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;
const CATALOG_FILES = Object.keys(import.meta.glob('./i18n/messages/*.json'));

function placeholders(text: string): string[] {
  return [...text.matchAll(/\{(\w+)\}/g)].map((match) => match[1]).sort();
}

describe('launch i18n catalog contract', () => {
  it('ships exactly the ten locales with native labels and only Arabic RTL', () => {
    expect([...LOCALES]).toEqual(['en', 'zh-CN', 'ja', 'ko', 'es', 'fr', 'de', 'pt', 'ru', 'ar']);
    expect(LOCALES).toHaveLength(10);
    expect(new Set(LOCALES).size).toBe(10);
    expect(LOCALE_META['zh-CN'].nativeName).toBe('简体中文');
    expect(LOCALE_META.ja.nativeName).toBe('日本語');
    expect(LOCALE_META.ar.nativeName).toBe('العربية');
    expect(LOCALE_META.en.nativeName).toBe('English');
    expect(LOCALES.filter((locale) => LOCALE_META[locale].dir === 'rtl')).toEqual(['ar']);
  });

  it('keeps en.json as the canonical source: every key maps to itself', () => {
    const keys = Object.keys(EN_MESSAGES);
    expect(keys.length).toBeGreaterThan(200);
    for (const key of keys) expect(EN_MESSAGES[key], key).toBe(key);
  });

  it('has catalog files for exactly the ten locales and never invents a key', () => {
    const files = CATALOG_FILES.map((name) => name.slice(name.lastIndexOf('/') + 1)).sort();
    expect(files).toEqual(['ar.json', 'de.json', 'en.json', 'es.json', 'fr.json', 'ja.json', 'ko.json', 'pt.json', 'ru.json', 'zh-CN.json'].sort());
    for (const locale of LOCALES) {
      for (const key of Object.keys(MESSAGES[locale])) {
        expect(EN_MESSAGES, `${locale}: ${key}`).toHaveProperty(key);
        expect(placeholders(MESSAGES[locale][key]), `${locale}: ${key}`).toEqual(placeholders(EN_MESSAGES[key]));
      }
    }
  });

  it('interpolates named values, fills missing placeholders intact, and falls back to English', () => {
    expect(translateMessage('en', '{count} songs', { count: 3 })).toBe('3 songs');
    expect(translateMessage('ja', '{count} songs', { count: 3 })).toBe(
      MESSAGES.ja['{count} songs'].replace('{count}', '3'),
    );
    expect(translateMessage('ja', 'Nothing defined here')).toBe('Nothing defined here');
    const incomplete = createTranslator('ja', {
      ja: { 'about {hours} hr {minutes} min': '約 {hours}時間 {minutes}分' },
    });
    expect(incomplete('about {hours} hr {minutes} min', { hours: 1 })).toBe('約 1時間 {minutes}分');
    const t = createTranslator('ja', { ja: { Settings: '設定テスト', 'about {count} sec': '約 {count} 秒' } });
    expect(t('Settings')).toBe('設定テスト');
    expect(t('Language')).toBe('言語');
    expect(t('A key that is not in any catalog')).toBe('A key that is not in any catalog');
    expect(t('about {count} sec', { count: 45 })).toBe('約 45 秒');
  });

  it('uses ?lang= > stored choice > navigator languages prefix > en and matches regional tags', () => {
    expect(resolveLocale({ search: '?lang=ja', stored: 'fr', languages: ['de-DE'] })).toBe('ja');
    expect(resolveLocale({ search: '?lang=xx', stored: 'fr', languages: ['de-DE'] })).toBe('fr');
    expect(resolveLocale({ search: '', stored: 'not-a-locale', languages: ['pt-BR', 'de-DE'] })).toBe('pt');
    expect(resolveLocale({ search: '', stored: null, languages: ['zh-TW'] })).toBe('zh-CN');
    expect(resolveLocale({ search: '', stored: null, languages: ['nl-NL', 'es-419'] })).toBe('es');
    expect(resolveLocale({ search: '', stored: null, languages: [] })).toBe('en');
    expect(matchLocale('zh-Hant')).toBe('zh-CN');
    expect(matchLocale('pt_BR')).toBe('pt');
    expect(matchLocale('fr-CA')).toBe('fr');
    expect(matchLocale('nl-NL')).toBeNull();
  });

  it('has no raw English JSX text or string attributes left in localized screens and all t() literals exist', () => {
    const screens = ['LaunchApp.tsx', 'RadioRoom.tsx', 'RequestDrawer.tsx', 'LibraryDrawer.tsx', 'ReportDialog.tsx', 'SettingsDrawer.tsx', 'Footer.tsx', 'TrackLanding.tsx', 'DebugPanel.tsx'];
    const allSources = Object.entries(SOURCE_FILES).filter(([name]) => !name.includes('.test.')).map(([, source]) => source);
    const literalKeys = new Set<string>();
    for (const source of allSources) {
      for (const match of source.matchAll(/\bt\(\s*(['"])((?:\\.|(?!\1).)*)\1/g)) {
        literalKeys.add(match[2].replace(/\\(['"\\])/g, '$1'));
      }
    }
    for (const key of literalKeys) expect(EN_MESSAGES, key).toHaveProperty(key);
    for (const key of Object.keys(EN_MESSAGES)) {
      expect(allSources.some((source) => source.includes(key)), `manifest key is not referenced: ${key}`).toBe(true);
    }

    for (const file of screens) {
      const source = SOURCE_FILES[`./${file}`];
      expect(typeof source, file).toBe('string');
      for (const line of source.split('\n')) {
        const match = />\s*([A-Z][A-Za-z'’.,!?…— -]*)\s*</.exec(line);
        if (!match) continue;
        const text = match[1].replace(/\s+/g, ' ').trim();
        expect(['MIDNIGHT', 'FM'], `${file}: ${text}`).toContain(text);
      }
      for (const match of source.matchAll(/\b(?:aria-label|placeholder|title|alt)="([^"]*)"/g)) {
        expect(['Midnight FM'], `${file}: ${match[0]}`).toContain(match[1]);
      }
    }
  });
});

class ProbeLocale {
  next: Locale = 'ar';
}

function LocaleProbe({ probe }: { probe: ProbeLocale }) {
  const { locale, setLocale } = useI18n();
  return (
    <button type="button" data-testid="test-set-locale" data-locale={locale} onClick={() => setLocale(probe.next)}>
      set locale
    </button>
  );
}

const SMOKE = {
  ja: {
    Settings: '設定テスト',
    Language: '言語テスト',
    'Start listening': 'テストで聴く',
    'Request a song': 'テスト曲依頼',
  },
  ar: {
    Settings: '[ar] Settings',
    Language: '[ar] Language',
    'Start listening': '[ar] Start listening',
    'Request a song': '[ar] Request a song',
    'More options': '[ar] More options',
    'Fewer options': '[ar] Fewer options',
    'Live progress': '[ar] Live progress',
    'Your song is in the studio.': '[ar] Your song is in the studio.',
    "We'll add it to the show as soon as it's ready.": '[ar] Will add when ready.',
    'about {count} sec': '[ar] {count} sec',
    '#{position} in line · {eta}': '[ar] {position} / {eta}',
  },
} as const;

const nowMs = 1_800_000_000_000;
const bootstrap = {
  schema_version: 1,
  api_origin: 'http://127.0.0.1:3300',
  cdn_origin: 'http://127.0.0.1:3300',
  web_origin: 'http://127.0.0.1:3320',
  legal: {
    privacy_url: 'http://127.0.0.1:3320/privacy',
    terms_url: 'http://127.0.0.1:3320/terms',
    support_email: 'radio-support@lodejs.org',
  },
  min_supported_version: '1.0.0',
  latest_version: '1.0.0',
  maintenance: { enabled: false, message: '' },
  fallback_playlist_url: 'http://127.0.0.1:3300/manifests/fallback.json',
  updated_at: '2026-12-19T00:00:00Z',
};

const config = {
  schema_version: 1,
  flags_version: 9,
  ttl_sec: 60,
  model_provider: 'ace_music_v1_flash',
  flags: {},
  kill_switch: {},
  maintenance: { enabled: false, message: '' },
  release: { min_supported_version: '1.0.0', latest_version: '1.0.0' },
  server_time_ms: nowMs,
};

const nowPayload = {
  schema_version: 1,
  server_time_ms: nowMs,
  schedule_version: 12,
  track: {
    id: 'test-track-1', track_no: 231, title: 'Test Track One', caption: 'A quiet test', duration_sec: 180,
    is_ai_generated: true, audio_path: '/tracks/test-track-1.m4a',
  },
  started_at_ms: nowMs - 30_000,
  offset_sec: 30,
  ends_at_ms: nowMs + 150_000,
  next_track: { id: 'test-next', title: 'Next Track' },
  next_track_id: 'test-next',
};

const queued = {
  schema_version: 1, outcome: 'queued', request_id: 'req-1', degraded: false, disabled_reason: null,
  message: 'Your song request is queued for live generation.',
  track: null, queue_position: 2, eta_seconds: 45, scheduled_start_at_ms: null,
  request: { id: 'req-1', status: 'queued', prompt: 'A quiet test', queue_position: 2, eta_seconds: 45 },
  similar_tracks: [],
};

const json = (data: unknown, status = 200, headers: Record<string, string> = {}): Response =>
  new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', ...headers } });

let container: HTMLDivElement;
let root: Root | null = null;
let fetchMock: ReturnType<typeof vi.fn>;
const playMock = vi.fn(() => Promise.resolve());
const pauseMock = vi.fn();
const loadMock = vi.fn();
const probe = new ProbeLocale();
let navigatorLanguages: PropertyDescriptor | undefined;

function installFetch(): void {
  fetchMock = vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url === '/bootstrap.json') return json(bootstrap);
    if (url.endsWith('/v1/config')) return json(config, 200, { ETag: '"cfg-test"' });
    if (url.endsWith('/v1/station/now')) return json(nowPayload);
    if (url.endsWith('/v1/session')) return json({ schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' });
    if (url.endsWith('/v1/requests')) return json(queued);
    if (url.includes('/v1/library')) return json({ items: [], total: 0 });
    return json({ title: 'Not Found' }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
}

async function flush(ms = 5): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function waitFor(condition: () => boolean, tries = 200): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(5);
  }
  throw new Error('waitFor timed out');
}

function el<T extends Element = HTMLElement>(selector: string): T {
  const node = container.querySelector<T>(selector);
  if (!node) throw new Error(`missing ${selector}`);
  return node;
}

function setTextarea(selector: string, value: string): void {
  const area = el<HTMLTextAreaElement>(selector);
  const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')?.set;
  setter?.call(area, value);
  area.dispatchEvent(new Event('input', { bubbles: true }));
}

function setSelect(selector: string, value: string): void {
  const select = el<HTMLSelectElement>(selector);
  const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')?.set;
  setter?.call(select, value);
  select.dispatchEvent(new Event('change', { bubbles: true }));
}

async function mount(initialLocale: Locale = 'en'): Promise<void> {
  container = document.getElementById('app') as HTMLDivElement;
  root = createRoot(container);
  await act(async () => {
    root?.render(
      <I18nProvider initialLocale={initialLocale} messages={SMOKE}>
        <LaunchApp />
        <LocaleProbe probe={probe} />
      </I18nProvider>,
    );
  });
}

beforeAll(() => {
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(() => null as never);
  Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: playMock });
  Object.defineProperty(HTMLMediaElement.prototype, 'pause', { configurable: true, value: pauseMock });
  Object.defineProperty(HTMLMediaElement.prototype, 'load', { configurable: true, value: loadMock });
});

beforeEach(() => {
  probe.next = 'ar';
  playMock.mockClear(); pauseMock.mockClear(); loadMock.mockClear();
  window.localStorage.clear();
  window.history.replaceState(null, '', '/');
  window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
  document.documentElement.lang = 'en';
  document.documentElement.dir = 'ltr';
  document.body.innerHTML = '<div id="app"></div>';
  installFetch();
});

afterEach(async () => {
  if (root) { await act(async () => { root?.unmount(); }); root = null; }
  if (navigatorLanguages) { Object.defineProperty(navigator, 'languages', navigatorLanguages); navigatorLanguages = undefined; }
  document.documentElement.lang = 'en';
  document.documentElement.dir = 'ltr';
  vi.unstubAllGlobals();
  window.localStorage.clear();
});

describe('launch locale bootstrap and persistence', () => {
  it('applies ?lang before first render and keeps ?track and ?debug when persisting', async () => {
    window.history.replaceState(null, '', '/?lang=ar&track=11111111-1111-4111-8111-111111111111&debug=1');
    window.localStorage.setItem(LOCALE_STORAGE_KEY, 'fr');
    navigatorLanguages = Object.getOwnPropertyDescriptor(navigator, 'languages');
    Object.defineProperty(navigator, 'languages', { configurable: true, value: ['de-DE'] });

    const initial = initLaunchLocale();
    expect(initial).toBe('ar');
    expect(document.documentElement.lang).toBe('ar');
    expect(document.documentElement.dir).toBe('rtl');

    await mount(initial);
    expect(window.localStorage.getItem(LOCALE_STORAGE_KEY)).toBe('ar');
    const params = new URLSearchParams(window.location.search);
    expect(params.get('lang')).toBe('ar');
    expect(params.get('track')).toBe('11111111-1111-4111-8111-111111111111');
    expect(params.get('debug')).toBe('1');

    await act(async () => { el<HTMLButtonElement>('[data-testid="test-set-locale"]').click(); });
    await flush();
    expect(document.documentElement.lang).toBe('ar');
    expect(document.documentElement.dir).toBe('rtl');
  });

  it('updates html lang/dir, storage and ?lang (keeping other params) when the locale changes, with fallback English', async () => {
    window.history.replaceState(null, '', '/?debug=1');
    await mount('en');
    await waitFor(() => container.querySelector('[data-testid="welcome"]') !== null);
    expect(document.documentElement.lang).toBe('en');
    expect(document.documentElement.dir).toBe('ltr');

    await act(async () => { el<HTMLButtonElement>('[data-testid="test-set-locale"]').click(); });
    await flush();
    expect(document.documentElement.lang).toBe('ar');
    expect(document.documentElement.dir).toBe('rtl');
    expect(window.localStorage.getItem(LOCALE_STORAGE_KEY)).toBe('ar');
    const params = new URLSearchParams(window.location.search);
    expect(params.get('lang')).toBe('ar');
    expect(params.get('debug')).toBe('1');
  });

  it('lets the settings drawer language selector change locale and updates main UI immediately', async () => {
    await mount('en');
    await waitFor(() => container.querySelector('[data-testid="welcome"]') !== null);
    await act(async () => { el<HTMLButtonElement>('[data-testid="settings-button"]').click(); });
    await waitFor(() => container.querySelector('[data-testid="settings-language"]') !== null);

    const select = el<HTMLSelectElement>('[data-testid="settings-language"]');
    expect(select.tagName).toBe('SELECT');
    expect(select.value).toBe('en');
    expect(Array.from(select.options).map((option) => option.value)).toEqual([...LOCALES]);
    expect(Array.from(select.options).map((option) => option.textContent)).toEqual(LOCALES.map((code) => LOCALE_META[code].nativeName));
    expect(container.querySelector('label[for="settings-language"]')?.textContent).toContain('Language');

    await act(async () => { setSelect('[data-testid="settings-language"]', 'ja'); });
    await flush();
    expect(select.value).toBe('ja');
    expect(document.documentElement.lang).toBe('ja');
    expect(document.documentElement.dir).toBe('ltr');
    expect(window.localStorage.getItem(LOCALE_STORAGE_KEY)).toBe('ja');
    expect(new URLSearchParams(window.location.search).get('lang')).toBe('ja');
    expect(el('#settings-drawer-title').textContent).toBe('設定テスト');
    expect(el('[data-testid="settings-button"]').textContent).toBe('設定テスト');
    expect(el('[data-testid="start-listening"]').textContent).toContain('テストで聴く');
    expect(container.querySelector('[data-testid="settings-drawer"]')).not.toBeNull();

    // Another native select change in the other direction also switches layout direction instantly.
    await act(async () => { setSelect('[data-testid="settings-language"]', 'ar'); });
    await flush();
    expect(document.documentElement.dir).toBe('rtl');
    expect(el('[data-testid="start-listening"]').textContent).toContain('[ar] Start listening');
    expect(container.querySelector('label[for="settings-language"]')?.textContent).toContain('[ar] Language');
  });
});

describe('locale switching inside the live request flow', () => {
  it('updates welcome/on-air chrome, drawer copy and request outcomes immediately without dropping playback', async () => {
    await mount('en');
    await waitFor(() => container.querySelector('[data-testid="welcome"]') !== null);
    expect(el('[data-testid="start-listening"]').textContent).toContain('Start listening');

    await act(async () => { el<HTMLButtonElement>('[data-testid="start-listening"]').click(); });
    await waitFor(() => container.querySelector('[data-testid="on-air"]') !== null);
    await act(async () => { el<HTMLAudioElement>('[data-testid="radio-audio"]').dispatchEvent(new Event('playing')); });
    expect(el('[data-testid="launch-app"]').getAttribute('data-playing')).toBe('true');
    expect(el('[data-testid="track-title"]').textContent).toBe('Test Track One');
    const playsBeforeSwitch = playMock.mock.calls.length;

    await act(async () => { el<HTMLButtonElement>('[data-testid="request-open"]').click(); });
    await waitFor(() => container.querySelector('[data-testid="request-drawer"]') !== null);
    expect(el('#request-drawer-title').textContent).toBe('Request a song');
    await act(async () => { el<HTMLButtonElement>('[data-testid="request-more"]').click(); });
    expect(el('[data-testid="request-more"]').textContent).toContain('Fewer options');

    await act(async () => { setTextarea('[data-testid="request-prompt"]', 'A quiet test'); });
    await act(async () => { el<HTMLButtonElement>('[data-testid="request-submit"]').click(); });
    await waitFor(() => container.querySelector('[data-testid="request-result-title"]') !== null);
    expect(el('[data-testid="request-result-title"]').textContent).toBe('Your song is in the studio.');
    expect(el('[data-testid="request-result-description"]').textContent).toBe("We'll add it to the show as soon as it's ready.");
    expect(el('[data-testid="request-result-eta"]').textContent).toBe('#2 in line · about 45 sec');

    await act(async () => { el<HTMLButtonElement>('[data-testid="test-set-locale"]').click(); });
    await flush();
    expect(document.documentElement.lang).toBe('ar');
    expect(document.documentElement.dir).toBe('rtl');
    expect(el('#request-drawer-title').textContent).toBe('[ar] Request a song');
    expect(el('[data-testid="request-more"]').textContent).toContain('[ar] Fewer options');
    expect(el('[data-testid="request-result-title"]').textContent).toBe('[ar] Your song is in the studio.');
    expect(el('[data-testid="request-result-description"]').textContent).toBe('[ar] Will add when ready.');
    expect(el('[data-testid="request-result-eta"]').textContent).toBe('[ar] 2 / [ar] 45 sec');
    expect(el('[data-testid="settings-button"]').textContent).toBe('[ar] Settings');
    expect(el('[data-testid="live-progress"]').getAttribute('aria-label')).toBe('[ar] Live progress');
    expect(el('[data-testid="launch-app"]').getAttribute('data-playing')).toBe('true');
    expect(el('[data-testid="track-title"]').textContent).toBe('Test Track One');
    expect(playMock.mock.calls.length).toBe(playsBeforeSwitch);
  });
});

// Keep applyDocumentLocale referenced so accidental removal from the public surface is caught.
it('exposes the document-locale helper used before first paint', () => {
  applyDocumentLocale('ar');
  expect(document.documentElement.dir).toBe('rtl');
  applyDocumentLocale('en');
  expect(document.documentElement.dir).toBe('ltr');
});
