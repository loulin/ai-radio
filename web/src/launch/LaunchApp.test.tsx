import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { LaunchApp } from './LaunchApp';
import { FAVOURITES_STORAGE_KEY, RECENT_STORAGE_KEY } from './localLibrary';
import { RECENT_PLAY_THRESHOLD_MS, deriveLaunchStatus } from './RadioRoom';
import { INITIAL_PLAYER_STATE, SLEEP_FADE_MS, type PlayerState } from './useTimelinePlayer';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const BANNED_IN_NORMAL_UI = /Feature flags|Flags version|flags_version|Resync|\bTTL\b|\bRTT\b|schedule v|FALLBACK SCHEDULE|LIVE TIMELINE|DEGRADED|disabled_reason|FEATURE_DISABLED|WORKER_OFFLINE|ace[_ -]?music|\/v1\/config|Bootstrap|Music engine|\bModel\b|Fetched|Station status|guest session|live generation|TEXT SONG REQUEST|No\. \d{3}|OPEN THE FREQUENCY|PINNED/i;

const json = (data: unknown, status = 200, headers: Record<string, string> = {}): Response =>
  new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', ...headers } });

const nowMs = 1_800_000_000_000;
const localBootstrap = {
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

function baseConfig(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    schema_version: 1,
    flags_version: 9,
    ttl_sec: 60,
    model_provider: 'ace_music_v1_flash',
    flags: {},
    kill_switch: {},
    maintenance: { enabled: false, message: '' },
    release: { min_supported_version: '1.0.0', latest_version: '1.0.0' },
    server_time_ms: nowMs,
    ...overrides,
  };
}

const nowPayload = {
  schema_version: 1,
  server_time_ms: nowMs,
  schedule_version: 12,
  track: {
    id: 'test-track-1',
    track_no: 231,
    title: 'Test Track One',
    caption: 'A quiet test',
    duration_sec: 180,
    is_ai_generated: true,
    audio_path: '/tracks/test-track-1.m4a',
  },
  started_at_ms: nowMs - 30_000,
  offset_sec: 30,
  ends_at_ms: nowMs + 150_000,
  next_track: { id: 'test-next', title: 'Next Track' },
  next_track_id: 'test-next',
};

const TRACK_ID = '11111111-1111-4111-8111-111111111111';
const landingTrack = {
  id: TRACK_ID,
  track_no: 512,
  title: 'Night Train Home',
  caption: 'A slow song for the last train.',
  duration_sec: 185,
  tags: ['night', 'train'],
  language: 'en',
  vocal_style: 'Warm female vocal',
  lyrics: null,
  play_count: 0,
  is_pinned: false,
  audio_path: `/tracks/${TRACK_ID}.m4a`,
  is_ai_generated: true,
};

function makeNow(nowOverrides: Record<string, unknown> = {}, trackOverrides: Record<string, unknown> = {}): Record<string, unknown> {
  return { ...nowPayload, ...nowOverrides, track: { ...nowPayload.track, ...trackOverrides } };
}

const manifest = {
  schema_version: 1,
  schedule_version: 12,
  generated_at: '2026-12-19T00:00:00Z',
  epoch_ms: nowMs - 30_000,
  gap_ms: 0,
  tracks: [
    { id: 'test-track-1', title: 'Test Track One', caption: 'A quiet test', duration_sec: 180, is_ai_generated: true, audio_path: '/tracks/test-track-1.m4a' },
  ],
};

let configResponse: Record<string, unknown>;
let nowFailsWithMaintenance: boolean;
let nowResponse: Record<string, unknown>;
let trackResponse: Record<string, unknown> | null;
let trackStatus: number;
let fetchMock: ReturnType<typeof vi.fn>;
const playMock = vi.fn(function (this: HTMLMediaElement) {
  // Behave like a real media element so status labels follow actual play events.
  this.dispatchEvent(new Event('play'));
  this.dispatchEvent(new Event('playing'));
  return Promise.resolve();
});
const pauseMock = vi.fn();
const loadMock = vi.fn();
let container: HTMLDivElement;
let root: Root | null = null;

function installFetch(): void {
  fetchMock = vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url === '/bootstrap.json') return json(localBootstrap);
    if (url.endsWith('/v1/config')) return json(configResponse, 200, { ETag: '"cfg-test"' });
    if (url.endsWith('/v1/station/now')) {
      if (nowFailsWithMaintenance) return json({ title: 'Maintenance', status: 503, code: 'MAINTENANCE_MODE' }, 503);
      return json(nowResponse);
    }
    if (url.includes('/v1/tracks/')) {
      if (trackResponse) return json(trackResponse, trackStatus);
      return json({ title: 'Not Found', status: 404, code: 'TRACK_NOT_FOUND' }, 404);
    }
    if (url.includes('/v1/library')) return json({ items: [], total: 0 });
    if (url.endsWith('/manifests/fallback.json')) return json(manifest);
    if (url.endsWith('/v1/session')) return json({ schema_version: 1, token_id: 'tid-1', expires_at: '2027-01-18T00:00:00Z' });
    return json({ title: 'Not Found', status: 404 }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
}

async function flush(ms = 0): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function flushFake(times = 6): Promise<void> {
  for (let i = 0; i < times; i += 1) {
    await act(async () => { await vi.advanceTimersByTimeAsync(0); });
  }
}

async function waitFor(condition: () => boolean, tries = 240): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(5);
  }
  throw new Error('waitFor timed out');
}

async function waitForFake(condition: () => boolean, tries = 120): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flushFake(1);
  }
  throw new Error('waitForFake timed out');
}

interface DebugFlagsView {
  config?: { flags_version?: number; release?: { latest_version?: string }; maintenance?: { enabled?: boolean } };
  source?: string;
}

interface DebugView {
  flags?: DebugFlagsView;
  player?: {
    track?: { id?: string; title?: string } | null;
    sleepRemainingSec?: number | null;
    sleepFading?: boolean;
    sleepEnded?: boolean;
  };
  entered?: boolean;
  analyser?: boolean;
}

function debugState(): DebugView | undefined {
  return (window as unknown as { __launchDebug?: DebugView }).__launchDebug;
}

const navRestores: Array<() => void> = [];

function stubNavigatorProperty(key: string, value: unknown): void {
  const descriptor = Object.getOwnPropertyDescriptor(navigator, key);
  Object.defineProperty(navigator, key, { configurable: true, writable: true, value });
  navRestores.push(() => {
    if (descriptor) Object.defineProperty(navigator, key, descriptor);
    else delete (navigator as unknown as Record<string, unknown>)[key];
  });
}

function nowCallCount(): number {
  return fetchMock.mock.calls.filter(([input]) => String(input).endsWith('/v1/station/now')).length;
}

async function mountApp(): Promise<void> {
  await act(async () => { root?.render(<LaunchApp />); });
}

async function unmountApp(): Promise<void> {
  await act(async () => { root?.unmount(); });
  root = null;
}

beforeAll(() => {
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(() => null as never);
  Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: playMock });
  Object.defineProperty(HTMLMediaElement.prototype, 'pause', { configurable: true, value: pauseMock });
  Object.defineProperty(HTMLMediaElement.prototype, 'load', { configurable: true, value: loadMock });
});

afterAll(() => {
  vi.restoreAllMocks();
});

beforeEach(() => {
  vi.useRealTimers();
  configResponse = baseConfig();
  nowFailsWithMaintenance = false;
  nowResponse = makeNow();
  trackResponse = { schema_version: 1, track: landingTrack };
  trackStatus = 200;
  installFetch();
  fetchMock.mockClear();
  playMock.mockClear();
  pauseMock.mockClear();
  loadMock.mockClear();
  window.localStorage.clear();
  window.history.replaceState(null, '', '/');
  window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
  document.body.innerHTML = '<div id="app"></div>';
  container = document.getElementById('app') as HTMLDivElement;
  root = createRoot(container);
});

afterEach(async () => {
  if (root) { await act(async () => { root?.unmount(); }); root = null; }
  while (navRestores.length > 0) navRestores.pop()?.();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('LaunchApp welcome, on-air and settings (normal UI)', () => {
  it('is minimal, starts in one click without an 18+ gate, shows strict live status/pause and hides all ops chrome', async () => {
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="welcome"]') !== null);
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');

    const welcome = container.querySelector('[data-testid="welcome"]') as HTMLElement;
    const welcomeText = welcome.textContent ?? '';
    expect(welcomeText).toContain('AI-generated music');
    expect(welcomeText).toContain('Start listening');
    expect(welcomeText).toContain('No account needed · No name or email required');
    expect(welcome.querySelector('[data-testid="confirm-18"]')).toBeNull();
    expect(welcome.querySelector('input[type="checkbox"]')).toBeNull();
    expect(welcomeText).not.toContain("I'm 18 or older");
    expect(container.querySelector('[data-testid="site-footer"]')?.textContent).toContain('18+');
    expect(welcomeText).not.toMatch(/OPEN THE FREQUENCY|AI-GENERATED|18\+ · LATE NIGHT|Request a song.+Browse the library.+Request a song/s);
    expect(welcomeText.match(/AI-generated music/gi)).toHaveLength(1);
    expect(welcomeText).not.toMatch(BANNED_IN_NORMAL_UI);
    expect(welcome.querySelector('[data-testid="ai-disclosure"]')).not.toBeNull();
    expect(welcome.querySelector('[data-testid="debug-panel"]')).toBeNull();
    const links = Array.from(welcome.querySelectorAll('a')).map((a) => a.getAttribute('href') ?? '');
    expect(links.some((href) => href.endsWith('/privacy'))).toBe(true);
    expect(links.some((href) => href.endsWith('/terms'))).toBe(true);
    expect(container.querySelector('[data-testid="footer-privacy"]')?.getAttribute('href')).toMatch(/\/privacy$/);
    expect(container.querySelector('[data-testid="footer-terms"]')?.getAttribute('href')).toMatch(/\/terms$/);
    expect(container.querySelectorAll('[data-testid="settings-button"]')).toHaveLength(1);
    expect(container.querySelector('[data-testid="settings-open"]')).toBeNull();

    const start = container.querySelector<HTMLButtonElement>('[data-testid="start-listening"]') as HTMLButtonElement;
    expect(start.disabled).toBe(false);
    expect(playMock).not.toHaveBeenCalled();

    await act(async () => {
      start.click();
    });
    // Enter is a fresh /now join, so playback starts once that fresh anchor lands (not from the old preload).
    await waitFor(() => playMock.mock.calls.length > 0);
    expect(fetchMock.mock.calls.some(([input]) => String(input).endsWith('/v1/station/now'))).toBe(true);
    await waitFor(() => container.querySelector('[data-testid="on-air"]') !== null);
    const room = container.querySelector('[data-testid="launch-app"]') as HTMLElement;
    expect(room.getAttribute('data-stage')).toBe('onair');
    expect(room.getAttribute('data-track-id')).toBe('test-track-1');
    expect(container.querySelector('[data-testid="track-title"]')?.textContent).toBe('Test Track One');
    expect(container.querySelector('[data-testid="ai-label"]')?.textContent).toBe('AI-generated music');
    expect((container.querySelector('[data-testid="on-air"]')?.textContent ?? '').match(/AI-generated music/gi)).toHaveLength(1);
    expect(container.querySelector('[data-testid="next-track"]')).toBeNull();
    expect(container.querySelector('[aria-label="Next track"]')).toBeNull();
    expect(container.querySelector('[data-testid="next-track-label"]')?.textContent).toContain('Up next');
    expect(container.querySelector('[data-testid="next-track-label"]')?.textContent).toContain('Next Track');
    expect(container.querySelector('[data-testid="on-air"]')?.textContent).not.toMatch(/No\. \d{3}|UP NEXT|ON AIR\s*·/);
    const onAirCopy = container.querySelector('[data-testid="on-air"]')?.textContent ?? '';
    expect(onAirCopy.toLowerCase()).not.toContain('seek');
    expect(container.querySelector('[data-testid="seek-slider"]')).toBeNull();
    const progress = container.querySelector('[data-testid="live-progress"]') as HTMLElement;
    expect(progress.getAttribute('role')).toBe('progressbar');
    expect(progress.getAttribute('aria-label')).toBe('Live progress');
    expect(progress.tagName).not.toBe('INPUT');
    expect(progress.getAttribute('tabindex')).toBeNull();
    const ranges = Array.from(container.querySelectorAll<HTMLInputElement>('[data-testid="on-air"] input[type="range"]'));
    expect(ranges.map((input) => input.getAttribute('data-testid'))).toEqual(['volume-slider']);
    expect(container.querySelector('[data-testid="signal-wave"]')?.getAttribute('data-analyser')).toBe('fallback');
    // Report lives in the More menu, not on the primary control row.
    expect(container.querySelector('[data-testid="report-button"]')).toBeNull();
    const moreButton = container.querySelector<HTMLButtonElement>('[data-testid="more-button"]') as HTMLButtonElement;
    expect(moreButton.getAttribute('aria-haspopup')).toBe('menu');
    await act(async () => { moreButton.click(); });
    expect(container.querySelector('[data-testid="more-menu"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="report-button"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="sleep-15"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="sleep-30"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="sleep-60"]')).not.toBeNull();
    await act(async () => { moreButton.click(); });
    expect(container.querySelector('[data-testid="more-menu"]')).toBeNull();
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Live');
    expect(container.querySelector('[data-testid="launch-app"]')?.getAttribute('data-status')).toBe('live');
    const onAirText = container.querySelector('[data-testid="on-air"]')?.textContent ?? '';
    expect(onAirText).not.toMatch(BANNED_IN_NORMAL_UI);
    expect(container.querySelector('[data-testid="settings-open"]')).toBeNull();
    const actionIds = Array.from(container.querySelectorAll('.launch-action')).map((el) => el.getAttribute('data-testid'));
    expect(actionIds).toEqual(['request-open', 'library-open']);

    // Honest local state: playing → Live; paused → Paused with a strict-live hint.
    const audio = container.querySelector('[data-testid="radio-audio"]') as HTMLAudioElement;
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    expect(container.querySelector('[data-testid="launch-app"]')?.getAttribute('data-playing')).toBe('true');
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Live');
    const playButton = container.querySelector<HTMLButtonElement>('[data-testid="play-toggle"]') as HTMLButtonElement;
    expect(playButton.getAttribute('aria-label')).toBe('Pause');
    await act(async () => { playButton.click(); });
    expect(pauseMock).toHaveBeenCalled();
    expect(container.querySelector('[data-testid="launch-app"]')?.getAttribute('data-playing')).toBe('false');
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Paused');
    expect(container.querySelector('[data-testid="source-status"]')?.getAttribute('data-status')).toBe('paused');
    expect(container.querySelector('[data-testid="paused-note"]')?.textContent).toBe('Play rejoins the live station.');
    expect(playButton.getAttribute('aria-label')).toBe('Play');

    // Settings: only a short AI note, privacy line, legal links and version 1.0.0.
    const settingsButton = container.querySelector<HTMLButtonElement>('[data-testid="settings-button"]') as HTMLButtonElement;
    await act(async () => { settingsButton.click(); });
    const settings = container.querySelector('[data-testid="settings-drawer"]') as HTMLElement;
    expect(settings).not.toBeNull();
    const settingsText = settings.textContent ?? '';
    expect(settingsText).toContain('Every song and every lyric on Midnight FM is made with AI.');
    expect(settingsText).toContain('No account needed · No name or email required.');
    expect(settingsText).toContain('Privacy Policy');
    expect(settingsText).toContain('Terms of Use');
    expect(settingsText).toContain('radio-support@lodejs.org');
    expect(settingsText).toContain('Version 1.0.0');
    expect(settingsText).not.toMatch(BANNED_IN_NORMAL_UI);
    expect(settingsText).not.toContain('ace_music');
    expect(container.querySelector('[data-testid="flags-version"]')).toBeNull();
    expect(container.querySelector('[data-testid="resync-flags"]')).toBeNull();
    expect(container.querySelector('[data-testid="settings-drawer"] button[type="button"]:not([aria-label])')).toBeNull();
    expect(settings.querySelectorAll('a')).toHaveLength(3);
    await act(async () => { (container.querySelector('[aria-label="Close settings drawer"]') as HTMLButtonElement).click(); });
    expect(container.querySelector('[data-testid="settings-drawer"]')).toBeNull();
  });

  it('renders Privacy Policy and Terms of Use with the updated, non-absolute wording', async () => {
    window.history.replaceState(null, '', '/privacy');
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="legal-privacy"]') !== null);
    const privacy = container.textContent ?? '';
    expect(privacy).toContain('Privacy Policy');
    expect(privacy).toContain('radio-support@lodejs.org');
    expect(privacy).toContain('No account needed · No name or email required.');
    expect(privacy).toContain('guest pass');
    expect(privacy).toContain('HttpOnly');
    expect(privacy).toContain('18');
    expect(privacy).toContain('liked tracks');
    expect(privacy).toContain('recently played');
    expect(privacy).toContain('Voice call-in is not offered in this release');
    expect(privacy).toContain('does not request microphone access');
    expect(privacy).toContain('store the prompt text');
    expect(privacy).toContain('track identifier');
    expect(privacy).not.toMatch(/optional fields|style or voice|language or length/i);
    expect(privacy).not.toMatch(/host voices/i);
    expect(privacy).not.toMatch(/anonymous/i);
    await unmountApp();

    window.history.replaceState(null, '', '/terms');
    root = createRoot(container);
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="legal-terms"]') !== null);
    const terms = container.textContent ?? '';
    expect(terms).toContain('Terms of Use');
    expect(terms).toMatch(/acceptable use/i);
    expect(terms).toMatch(/warranty/i);
    expect(terms).toContain('display-only');
    expect(terms).toContain('rejoins whatever is on air');
    expect(terms).toContain('All vocals are synthetic; there are no live human hosts or live callers.');
    expect(terms).not.toMatch(/host voices/i);
    expect(terms.toLowerCase()).not.toContain('seek');
    expect(terms).not.toMatch(/pause, seek/i);
    expect(terms).not.toMatch(/anonymous/i);
  });

  it('renders diagnostics only with ?debug=1 and keeps window.__launchDebug for tests', async () => {
    window.history.replaceState(null, '', '/?debug=1');
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="debug-panel"]') !== null);
    const panel = container.querySelector('[data-testid="debug-panel"]')?.textContent ?? '';
    for (const label of ['Flags version', 'Source', 'TTL', 'Model', 'Schedule version', 'RTT', 'Fetched']) {
      expect(panel).toContain(label);
    }
    expect(panel).toContain('ace_music_v1_flash');
    expect(debugState()?.flags?.config?.flags_version).toBe(9);
    await unmountApp();

    window.history.replaceState(null, '', '/');
    root = createRoot(container);
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="welcome"]') !== null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    expect(container.querySelector('[data-testid="debug-panel"]')).toBeNull();
    expect(container.textContent ?? '').not.toMatch(BANNED_IN_NORMAL_UI);
    expect(typeof debugState()?.player).toBe('object');
  });
});

describe('launch status derivation', () => {
  const track = { id: 't1', track_no: 1, title: 'Quiet Train', caption: '', duration_sec: 120, is_ai_generated: true, audio_path: '/tracks/t1.m4a' };
  const state = (patch: Partial<PlayerState>): PlayerState => ({ ...INITIAL_PLAYER_STATE, track, durationSec: 120, source: 'live', ...patch });

  it('never labels error, loading, buffering or a source-less state as Live', () => {
    expect(deriveLaunchStatus(state({ phase: 'error', error: 'The stream is quiet right now. Trying again shortly.', source: null, track: null }))).toEqual({ key: 'offair', label: 'Off air' });
    expect(deriveLaunchStatus(state({ phase: 'loading', playing: false })).label).toBe('Tuning in…');
    expect(deriveLaunchStatus(state({ phase: 'buffering', playing: false })).label).toBe('Buffering…');
    expect(deriveLaunchStatus(state({ phase: 'playing', playing: true, source: null })).key).toBe('tuning');
    expect(deriveLaunchStatus({ ...INITIAL_PLAYER_STATE })).toEqual({ key: 'tuning', label: 'Tuning in…' });
    expect(deriveLaunchStatus(state({ phase: 'playing', playing: true }))).toEqual({ key: 'live', label: 'Live' });
    expect(deriveLaunchStatus(state({ phase: 'paused', playing: false }))).toEqual({ key: 'paused', label: 'Paused' });
    expect(deriveLaunchStatus(state({ phase: 'playing', playing: true, source: 'fallback' }))).toEqual({ key: 'backup', label: 'Backup playlist' });
  });
});

describe('LaunchApp dynamic maintenance / release gates and silent auto-sync', () => {
  it('drives gates from /v1/config, keeps syncing while gated, reacts to API errors/online and recovers automatically', async () => {
    vi.useFakeTimers();
    configResponse = baseConfig({
      flags_version: 9,
      maintenance: { enabled: true, message: 'Back in a moment.' },
      release: { min_supported_version: '2.0.0', latest_version: '2.4.0' },
    });
    await mountApp();
    await flushFake(12);
    await waitForFake(() => container.querySelector('[data-testid="maintenance-gate"]') !== null);
    const gateText = container.querySelector('[data-testid="maintenance-gate"]')?.textContent ?? '';
    expect(gateText).toContain('The station is taking a little break.');
    expect(gateText).toContain('Back in a moment.');
    expect(gateText).toContain('This page will reopen on its own.');
    expect(gateText).not.toMatch(/Try again|Refresh|maintenance mode|flags/i);
    expect(container.querySelector('[data-testid="update-gate"]')).toBeNull();
    expect(debugState()?.flags?.config?.flags_version).toBe(9);
    expect(container.querySelector('[data-testid="welcome"]')).toBeNull();

    // Server clears maintenance; the 60s foreground refresh closes the gate on its own.
    configResponse = baseConfig({
      flags_version: 10,
      maintenance: { enabled: false, message: '' },
      release: { min_supported_version: '1.0.0', latest_version: '1.4.0' },
    });
    await flushFake(4);
    expect(container.querySelector('[data-testid="welcome"]')).toBeNull();
    await act(async () => { await vi.advanceTimersByTimeAsync(60_000); });
    await waitForFake(() => container.querySelector('[data-testid="welcome"]') !== null);
    expect(container.querySelector('[data-testid="maintenance-gate"]')).toBeNull();
    expect(debugState()?.flags?.config?.flags_version).toBe(10);
    expect(debugState()?.flags?.config?.release?.latest_version).toBe('1.4.0');
    await waitForFake(() => debugState()?.player?.track != null);

    // A playback API error (503 MAINTENANCE_MODE) refreshes settings immediately: gate appears without waiting 60s.
    configResponse = baseConfig({
      flags_version: 11,
      maintenance: { enabled: true, message: 'Just a moment.' },
      release: { min_supported_version: '1.0.0', latest_version: '1.4.0' },
    });
    nowFailsWithMaintenance = true;
    await act(async () => { await vi.advanceTimersByTimeAsync(15_000); });
    await waitForFake(() => container.querySelector('[data-testid="maintenance-gate"]') !== null);
    expect(container.querySelector('[data-testid="maintenance-gate"]')?.textContent).toContain('Just a moment.');
    expect(debugState()?.flags?.config?.flags_version).toBe(11);

    // The gate keeps syncing. An immediate online refresh picks up a raised minimum version → update gate.
    configResponse = baseConfig({
      flags_version: 12,
      maintenance: { enabled: false, message: '' },
      release: { min_supported_version: '2.0.0', latest_version: '2.4.0' },
    });
    nowFailsWithMaintenance = false;
    await act(async () => { window.dispatchEvent(new Event('online')); await vi.advanceTimersByTimeAsync(0); });
    await waitForFake(() => container.querySelector('[data-testid="update-gate"]') !== null);
    const updateText = container.querySelector('[data-testid="update-gate"]')?.textContent ?? '';
    expect(updateText).toContain('A newer version is ready.');
    expect(updateText).toContain('Latest version 2.4.0.');
    expect(updateText).not.toContain('Try again');
    expect(container.querySelector('[data-testid="update-store-links"]')).toBeNull();
    expect(debugState()?.flags?.config?.flags_version).toBe(12);

    // While the update gate is visible the periodic sync keeps running; lowering the minimum recovers automatically.
    configResponse = baseConfig({
      flags_version: 13,
      maintenance: { enabled: false, message: '' },
      release: { min_supported_version: '1.0.0', latest_version: '2.4.0' },
    });
    await act(async () => { await vi.advanceTimersByTimeAsync(60_000); });
    await waitForFake(() => container.querySelector('[data-testid="welcome"]') !== null);
    expect(container.querySelector('[data-testid="update-gate"]')).toBeNull();
    expect(debugState()?.flags?.config?.flags_version).toBe(13);
    expect(debugState()?.flags?.config?.release?.latest_version).toBe('2.4.0');
    expect(fetchMock.mock.calls.filter(([input]) => String(input).endsWith('/v1/config')).length).toBeGreaterThanOrEqual(4);
  });

  it('shows optional store links on the update gate only when release URLs exist', async () => {
    vi.useFakeTimers();
    configResponse = baseConfig({
      release: {
        min_supported_version: '2.0.0',
        latest_version: '2.4.0',
        ios_store_url: 'https://example.com/app',
        android_store_url: 'https://example.com/play',
      },
    });
    await mountApp();
    await flushFake(12);
    await waitForFake(() => container.querySelector('[data-testid="update-gate"]') !== null);
    const links = Array.from(container.querySelectorAll<HTMLAnchorElement>('[data-testid="update-store-links"] a'));
    expect(links.map((link) => link.textContent)).toEqual(['Open the App Store', 'Open Google Play']);
    expect(links.map((link) => link.getAttribute('href'))).toEqual(['https://example.com/app', 'https://example.com/play']);
    expect(links.every((link) => link.getAttribute('target') === '_blank' && link.getAttribute('rel') === 'noopener noreferrer')).toBe(true);
  });
});

describe('LaunchApp strict live, sleep, share, local library and landing', () => {
  it('pauses on this device and resumes by fetching fresh now to rejoin the new live track', async () => {
    await mountApp();
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    const start = container.querySelector<HTMLButtonElement>('[data-testid="start-listening"]') as HTMLButtonElement;
    await act(async () => { start.click(); });
    const audio = container.querySelector('[data-testid="radio-audio"]') as HTMLAudioElement;
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Live');

    const pauseButton = container.querySelector<HTMLButtonElement>('[data-testid="play-toggle"]') as HTMLButtonElement;
    expect(pauseButton.getAttribute('aria-label')).toBe('Pause');
    await act(async () => { pauseButton.click(); });
    expect(pauseMock).toHaveBeenCalled();
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Paused');
    expect(container.querySelector('[data-testid="paused-note"]')?.textContent).toBe('Play rejoins the live station.');

    // The track boundary passes while paused: resume must fetch now and rejoin the current live track.
    nowResponse = makeNow(
      { started_at_ms: nowMs - 40_000, schedule_version: 13 },
      { id: 'test-track-2', title: 'Second Live Song', audio_path: '/tracks/test-track-2.m4a' },
    );
    const nowCallsBefore = nowCallCount();
    const playsBefore = playMock.mock.calls.length;
    await act(async () => { (container.querySelector('[data-testid="play-toggle"]') as HTMLButtonElement).click(); });
    await waitFor(() => container.querySelector('[data-testid="track-title"]')?.textContent === 'Second Live Song');
    expect(nowCallCount()).toBeGreaterThan(nowCallsBefore);
    expect(playMock.mock.calls.length).toBeGreaterThan(playsBefore);
    expect(container.querySelector('[data-testid="launch-app"]')?.getAttribute('data-track-id')).toBe('test-track-2');
    expect(audio.src).toContain('/tracks/test-track-2.m4a');
    const position = (debugState()?.player as { positionSec?: number } | undefined)?.positionSec ?? 0;
    expect(position).toBeGreaterThan(39);
    expect(position).toBeLessThan(42);
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Live');
    expect(container.querySelector('[data-testid="paused-note"]')).toBeNull();
  });

  it('offers 15/30/60 in the More menu with a countdown and direct cancel', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(nowMs);
    await mountApp();
    await flushFake(10);
    await waitForFake(() => debugState()?.player?.track != null);
    await waitForFake(() => debugState()?.flags?.source === 'network');
    const start = container.querySelector<HTMLButtonElement>('[data-testid="start-listening"]') as HTMLButtonElement;
    const audio = container.querySelector('[data-testid="radio-audio"]') as HTMLAudioElement;
    await act(async () => { start.click(); });
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    await flushFake(1);
    await act(async () => { (container.querySelector('[data-testid="more-button"]') as HTMLButtonElement).click(); });
    await act(async () => { (container.querySelector('[data-testid="sleep-15"]') as HTMLButtonElement).click(); });
    await flushFake(1);
    expect(container.querySelector('[data-testid="more-menu"]')).toBeNull();
    expect(container.querySelector('[data-testid="sleep-status"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="sleep-countdown"]')?.textContent).toBe('15:00');
    expect(debugState()?.player?.sleepRemainingSec).toBe(900);
    await act(async () => { await vi.advanceTimersByTimeAsync(60_000); });
    expect(container.querySelector('[data-testid="sleep-countdown"]')?.textContent).toBe('14:00');
    await act(async () => { (container.querySelector('[data-testid="sleep-cancel"]') as HTMLButtonElement).click(); });
    await flushFake(1);
    expect(container.querySelector('[data-testid="sleep-status"]')).toBeNull();
    expect(debugState()?.player?.sleepRemainingSec).toBeNull();
    const playsAfterCancel = playMock.mock.calls.length;
    await act(async () => { await vi.advanceTimersByTimeAsync(60_000); });
    expect(pauseMock).toHaveBeenCalled();
    expect(playMock.mock.calls.length).toBe(playsAfterCancel);
  });

  it('keeps liked and recently played lists on this device and shows them in Library tabs', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(nowMs);
    await mountApp();
    await flushFake(10);
    await waitForFake(() => debugState()?.player?.track != null);
    await waitForFake(() => debugState()?.flags?.source === 'network');
    const start = container.querySelector<HTMLButtonElement>('[data-testid="start-listening"]') as HTMLButtonElement;
    const audio = container.querySelector('[data-testid="radio-audio"]') as HTMLAudioElement;
    await act(async () => { start.click(); });
    await flushFake(1);
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    await flushFake(1);

    const heart = container.querySelector<HTMLButtonElement>('[data-testid="favorite-toggle"]') as HTMLButtonElement;
    expect(heart.getAttribute('aria-pressed')).toBe('false');
    await act(async () => { heart.click(); });
    await flushFake(1);
    expect(heart.getAttribute('aria-pressed')).toBe('true');
    const favouritesRaw = JSON.parse(window.localStorage.getItem(FAVOURITES_STORAGE_KEY) ?? 'null') as { schema_version?: number; items?: Array<{ id: string }> } | null;
    expect(favouritesRaw?.schema_version).toBe(1);
    expect(favouritesRaw?.items?.map((item) => item.id)).toEqual(['test-track-1']);

    expect(window.localStorage.getItem(RECENT_STORAGE_KEY)).toBeNull();
    await act(async () => { await vi.advanceTimersByTimeAsync(RECENT_PLAY_THRESHOLD_MS - 1); });
    expect(window.localStorage.getItem(RECENT_STORAGE_KEY)).toBeNull();
    await act(async () => { await vi.advanceTimersByTimeAsync(1); });
    await flushFake(1);
    const recentRaw = JSON.parse(window.localStorage.getItem(RECENT_STORAGE_KEY) ?? 'null') as { schema_version?: number; items?: Array<{ id: string }> } | null;
    expect(recentRaw?.schema_version).toBe(1);
    expect(recentRaw?.items?.map((item) => item.id)).toEqual(['test-track-1']);

    await act(async () => { (container.querySelector('[data-testid="library-open"]') as HTMLButtonElement).click(); });
    await flushFake(8);
    expect(container.querySelector('[data-testid="library-drawer"]')).not.toBeNull();
    expect(container.querySelector('[data-testid="library-drawer"]')?.textContent).toContain('Likes and recent plays stay on this device.');
    await act(async () => { (container.querySelector('[data-testid="library-tab-liked"]') as HTMLButtonElement).click(); });
    const likedList = container.querySelector('[data-testid="liked-list"]');
    expect(likedList?.getAttribute('aria-label')).toBe('Liked tracks on this device');
    expect(likedList?.textContent).toContain('Test Track One');
    await act(async () => { (container.querySelector('[data-testid="library-tab-recent"]') as HTMLButtonElement).click(); });
    const recentList = container.querySelector('[data-testid="recent-list"]');
    expect(recentList?.getAttribute('aria-label')).toBe('Recently played on this device');
    expect(recentList?.textContent).toContain('Test Track One');
    expect(recentList?.querySelectorAll('[data-testid="recent-item"]')).toHaveLength(1);
    await act(async () => { await vi.advanceTimersByTimeAsync(RECENT_PLAY_THRESHOLD_MS); });
    await flushFake(1);
    const deduped = JSON.parse(window.localStorage.getItem(RECENT_STORAGE_KEY) ?? 'null') as { items?: Array<{ id: string }> } | null;
    expect(deduped?.items).toHaveLength(1);
  });

  it('shares the current track URL through the native share sheet', async () => {
    const share = vi.fn(async () => {});
    stubNavigatorProperty('share', share);
    await mountApp();
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    await act(async () => { (container.querySelector('[data-testid="start-listening"]') as HTMLButtonElement).click(); });
    const shareButton = container.querySelector<HTMLButtonElement>('[data-testid="share-button"]') as HTMLButtonElement;
    await act(async () => { shareButton.click(); await Promise.resolve(); });
    await waitFor(() => share.mock.calls.length > 0);
    expect(share).toHaveBeenCalledWith(expect.objectContaining({
      url: 'http://127.0.0.1:3320/?track=test-track-1',
    }));
    await waitFor(() => container.querySelector('[data-testid="share-note"]')?.textContent === 'Shared.');
  });

  it('falls back to copying the share URL when no native share sheet is available', async () => {
    const writeText = vi.fn(async () => {});
    stubNavigatorProperty('share', undefined);
    stubNavigatorProperty('clipboard', { writeText });
    await mountApp();
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    await act(async () => { (container.querySelector('[data-testid="start-listening"]') as HTMLButtonElement).click(); });
    const shareButton = container.querySelector<HTMLButtonElement>('[data-testid="share-button"]') as HTMLButtonElement;
    await act(async () => { shareButton.click(); await Promise.resolve(); });
    await waitFor(() => container.querySelector('[data-testid="share-note"]')?.textContent === 'Link copied.');
    expect(writeText).toHaveBeenCalledWith('http://127.0.0.1:3320/?track=test-track-1');
  });

  it('publishes Media Session metadata and resumes live from the media play handler', async () => {
    const handlers = new Map<string, (() => void) | null>();
    const mediaSession = {
      metadata: null as unknown,
      playbackState: 'none',
      setActionHandler: vi.fn((action: string, handler: (() => void) | null) => { handlers.set(action, handler); }),
    };
    stubNavigatorProperty('mediaSession', mediaSession);
    class FakeMediaMetadata { title?: string; artist?: string; album?: string; constructor(init: { title?: string; artist?: string; album?: string }) { Object.assign(this, init); } }
    vi.stubGlobal('MediaMetadata', FakeMediaMetadata);

    await mountApp();
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    await waitFor(() => (mediaSession.metadata as { title?: string } | null)?.title === 'Test Track One');
    expect((mediaSession.metadata as { artist?: string }).artist).toBe('Midnight FM');
    expect(typeof handlers.get('play')).toBe('function');
    expect(typeof handlers.get('pause')).toBe('function');

    await act(async () => { (container.querySelector('[data-testid="start-listening"]') as HTMLButtonElement).click(); });
    const audio = container.querySelector('[data-testid="radio-audio"]') as HTMLAudioElement;
    await act(async () => { audio.dispatchEvent(new Event('playing')); });
    await waitFor(() => mediaSession.playbackState === 'playing');

    await act(async () => { handlers.get('pause')?.(); });
    expect(pauseMock).toHaveBeenCalled();
    expect(container.querySelector('[data-testid="source-status"]')?.textContent).toBe('Paused');
    await waitFor(() => mediaSession.playbackState === 'paused');

    nowResponse = makeNow(
      { started_at_ms: nowMs - 20_000, schedule_version: 14 },
      { id: 'test-track-3', title: 'Third Live Song', audio_path: '/tracks/test-track-3.m4a' },
    );
    const nowCalls = nowCallCount();
    const plays = playMock.mock.calls.length;
    await act(async () => { handlers.get('play')?.(); });
    await waitFor(() => container.querySelector('[data-testid="track-title"]')?.textContent === 'Third Live Song');
    expect(nowCallCount()).toBeGreaterThan(nowCalls);
    expect(playMock.mock.calls.length).toBeGreaterThan(plays);
    await waitFor(() => (mediaSession.metadata as { title?: string } | null)?.title === 'Third Live Song');

    await unmountApp();
    expect(handlers.get('play')).toBeNull();
    expect(handlers.get('pause')).toBeNull();
    expect(mediaSession.metadata).toBeNull();
  });

  it('routes audio through a real WebAudio analyser when available', async () => {
    class FakeGain {
      gain = { value: 1, cancelScheduledValues: vi.fn(), setValueAtTime: vi.fn(), linearRampToValueAtTime: vi.fn() };
      connect = vi.fn();
      disconnect = vi.fn();
    }
    class FakeAnalyser {
      fftSize = 0;
      smoothingTimeConstant = 0;
      frequencyBinCount = 128;
      connect = vi.fn();
      disconnect = vi.fn();
      getByteFrequencyData = vi.fn();
    }
    let created: FakeAudioContext | null = null;
    class FakeAudioContext {
      state = 'running';
      currentTime = 0;
      destination = {};
      gain = new FakeGain();
      analyser = new FakeAnalyser();
      source = { connect: vi.fn(), disconnect: vi.fn() };
      resume = vi.fn(async () => {});
      close = vi.fn(async () => {});
      constructor() { created = this; }
      createGain() { return this.gain; }
      createAnalyser() { return this.analyser; }
      createMediaElementSource() { return this.source; }
    }
    vi.stubGlobal('AudioContext', FakeAudioContext);
    await mountApp();
    await waitFor(() => debugState()?.player?.track != null);
    await waitFor(() => debugState()?.flags?.source === 'network');
    await act(async () => { (container.querySelector('[data-testid="start-listening"]') as HTMLButtonElement).click(); });
    await waitFor(() => debugState()?.analyser === true);
    expect(created).not.toBeNull();
    const context = created as unknown as FakeAudioContext;
    expect(context.source.connect).toHaveBeenCalledWith(context.gain);
    expect(context.gain.connect).toHaveBeenCalledWith(context.analyser);
    expect(context.analyser.connect).toHaveBeenCalledWith(context.destination);
    expect(container.querySelector('[data-testid="signal-wave"]')?.getAttribute('data-analyser')).toBe('live');
    await unmountApp();
    expect(context.close).toHaveBeenCalled();
  });

  it('renders a share landing by track id, says when it is on air and starts the live station in one click', async () => {
    window.history.replaceState(null, '', `/?track=${TRACK_ID}`);
    nowResponse = makeNow(
      { schedule_version: 14 },
      { id: TRACK_ID, title: 'Night Train Home', audio_path: landingTrack.audio_path },
    );
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="landing-title"]')?.textContent === 'Night Train Home');
    expect(container.querySelector('[data-testid="landing-caption"]')?.textContent).toBe('A slow song for the last train.');
    expect(container.querySelector('[data-testid="landing-on-air"]')?.textContent).toContain('On air now');
    expect(container.querySelector('[data-testid="landing-off-air"]')).toBeNull();
    expect(container.querySelector('[data-testid="welcome"]')).toBeNull();
    expect(fetchMock.mock.calls.some(([input]) => String(input).endsWith(`/v1/tracks/${TRACK_ID}`))).toBe(true);
    // The landing is public metadata: it must never create a guest session or spend its quota.
    expect(fetchMock.mock.calls.some(([input]) => String(input).endsWith('/v1/session'))).toBe(false);
    const playsBefore = playMock.mock.calls.length;
    await act(async () => { (container.querySelector('[data-testid="landing-listen"]') as HTMLButtonElement).click(); });
    await waitFor(() => playMock.mock.calls.length > playsBefore);
    expect(playMock.mock.calls.length).toBeGreaterThan(playsBefore);
    await waitFor(() => container.querySelector('[data-testid="on-air"]') !== null);
    expect(container.querySelector('[data-testid="launch-app"]')?.getAttribute('data-stage')).toBe('onair');
    expect(window.location.search).toBe('');
  });

  it('keeps the share landing useful when the track is no longer on air or has been taken down', async () => {
    window.history.replaceState(null, '', `/?track=${TRACK_ID}`);
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="landing-title"]')?.textContent === 'Night Train Home');
    await waitFor(() => container.querySelector('[data-testid="landing-off-air"]') !== null);
    expect(container.querySelector('[data-testid="landing-off-air"]')?.textContent).toContain('Not on air right now');
    expect(container.querySelector('[data-testid="landing-on-air"]')).toBeNull();
    expect(container.querySelector('[data-testid="landing-listen"]')).not.toBeNull();
    await unmountApp();

    trackResponse = null;
    window.history.replaceState(null, '', `/?track=${TRACK_ID}`);
    root = createRoot(container);
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="landing-error"]') !== null);
    expect(container.querySelector('[data-testid="landing-error"]')?.textContent).toContain("isn't on the station anymore");
    expect(container.querySelector('[data-testid="landing-listen"]')).not.toBeNull();
    await act(async () => { (container.querySelector('[data-testid="landing-listen"]') as HTMLButtonElement).click(); });
    await waitFor(() => container.querySelector('[data-testid="on-air"]') !== null);
  });

  it('rejects an invalid ?track= value without calling the track endpoint and still offers live radio', async () => {
    window.history.replaceState(null, '', '/?track=not-a-uuid');
    await mountApp();
    await waitFor(() => container.querySelector('[data-testid="landing-error"]') !== null);
    expect(container.querySelector('[data-testid="landing-error"]')?.textContent).toBe("This link doesn't point to a track.");
    expect(fetchMock.mock.calls.some(([input]) => String(input).includes('/v1/tracks/'))).toBe(false);
    expect(container.querySelector('[data-testid="landing-listen"]')).not.toBeNull();
  });
});
