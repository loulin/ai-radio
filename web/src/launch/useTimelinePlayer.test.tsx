import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import type { BootstrapConfig } from './bootstrap';
import { useTimelinePlayer, SLEEP_FADE_MS, SLEEP_TICK_MS, type TimelinePlayerApi } from './useTimelinePlayer';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const API = 'http://127.0.0.1:3300';
const NOW_MS = 1_800_000_000_000;
const bootstrap: BootstrapConfig = {
  schema_version: 1,
  api_origin: API,
  cdn_origin: API,
  web_origin: 'http://127.0.0.1:3320',
  legal: {
    privacy_url: 'http://127.0.0.1:3320/privacy',
    terms_url: 'http://127.0.0.1:3320/terms',
    support_email: 'radio-support@lodejs.org',
  },
  min_supported_version: '1.0.0',
  latest_version: '1.0.0',
  maintenance: { enabled: false, message: '' },
  fallback_playlist_url: `${API}/manifests/fallback.json`,
  updated_at: '2026-12-19T00:00:00Z',
};

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
}

function nowFor(trackId = 'track-1', title = 'Track One', startedOffsetSec = 10, durationSec = 180): Record<string, unknown> {
  const startedAt = NOW_MS - startedOffsetSec * 1000;
  return {
    schema_version: 1,
    server_time_ms: NOW_MS,
    schedule_version: 1,
    track: {
      id: trackId,
      track_no: 1,
      title,
      caption: `Caption for ${title}`,
      duration_sec: durationSec,
      is_ai_generated: true,
      audio_path: `/tracks/${trackId}.m4a`,
    },
    started_at_ms: startedAt,
    offset_sec: startedOffsetSec,
    ends_at_ms: NOW_MS + (durationSec - startedOffsetSec) * 1000,
    next_track: { id: 'next-track', title: 'Next Track' },
    next_track_id: 'next-track',
  };
}

let api: TimelinePlayerApi | null = null;
function Harness() {
  const value = useTimelinePlayer(bootstrap);
  api = value;
  return <audio ref={value.audioRef} data-testid="harness-audio" />;
}

let container: HTMLDivElement;
let root: Root | null = null;
let fetchMock: ReturnType<typeof vi.fn>;
let currentNow: Record<string, unknown>;
let mediaPaused = true;
let playImpl: ReturnType<typeof vi.fn>;
let pauseImpl: ReturnType<typeof vi.fn>;
let loadImpl: ReturnType<typeof vi.fn>;

async function flush(ms = 3): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function waitFor(condition: () => boolean, tries = 120): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(3);
  }
  throw new Error('waitFor timed out');
}

async function flushFake(times = 8): Promise<void> {
  for (let i = 0; i < times; i += 1) {
    await act(async () => { await vi.advanceTimersByTimeAsync(0); });
  }
}

async function waitForFake(condition: () => boolean, tries = 160): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flushFake(1);
  }
  throw new Error('waitForFake timed out');
}

async function mount(): Promise<void> {
  await act(async () => { root = createRoot(container); root.render(<Harness />); });
}

async function unmount(): Promise<void> {
  await act(async () => { root?.unmount(); });
  root = null;
  api = null;
}

function nowCalls(): number {
  return fetchMock.mock.calls.filter(([input]) => String(input).endsWith('/v1/station/now')).length;
}

beforeAll(() => {
  playImpl = vi.fn(function (this: HTMLMediaElement) {
    mediaPaused = false;
    this.dispatchEvent(new Event('play'));
    this.dispatchEvent(new Event('playing'));
    return Promise.resolve();
  });
  pauseImpl = vi.fn(function (this: HTMLMediaElement) {
    mediaPaused = true;
    this.dispatchEvent(new Event('pause'));
  });
  loadImpl = vi.fn();
  Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: playImpl });
  Object.defineProperty(HTMLMediaElement.prototype, 'pause', { configurable: true, value: pauseImpl });
  Object.defineProperty(HTMLMediaElement.prototype, 'load', { configurable: true, value: loadImpl });
  Object.defineProperty(HTMLMediaElement.prototype, 'paused', { configurable: true, get() { return mediaPaused; } });
  Object.defineProperty(HTMLMediaElement.prototype, 'currentTime', {
    configurable: true,
    get(this: HTMLMediaElement & { _testCurrentTime?: number }) { return this._testCurrentTime ?? 0; },
    set(this: HTMLMediaElement & { _testCurrentTime?: number }, value: number) { this._testCurrentTime = value; },
  });
});

afterAll(() => { vi.restoreAllMocks(); });

beforeEach(() => {
  vi.useRealTimers();
  mediaPaused = true;
  currentNow = nowFor();
  playImpl.mockClear();
  pauseImpl.mockClear();
  loadImpl.mockClear();
  fetchMock = vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.endsWith('/v1/station/now')) return json(currentNow);
    if (url.endsWith('/manifests/fallback.json')) return json({ title: 'Not Found', status: 404 }, 404);
    return json({ title: 'Not Found', status: 404 }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
  document.body.innerHTML = '<div id="app"></div>';
  container = document.getElementById('app') as HTMLDivElement;
});

afterEach(async () => {
  if (root) { await act(async () => { root?.unmount(); }); root = null; }
  api = null;
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('useTimelinePlayer strict live and audio graph', () => {
  it('starts in the enter gesture, pauses locally, then fetches fresh now to rejoin the new live track', async () => {
    await mount();
    await waitFor(() => api?.state.track?.id === 'track-1');
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { api?.enter(); });
    expect(playImpl).toHaveBeenCalledTimes(1);
    expect(api?.state.playing).toBe(true);
    expect(api?.state.phase).toBe('playing');

    await act(async () => { api?.pause(); });
    expect(pauseImpl).toHaveBeenCalled();
    expect(api?.state.playing).toBe(false);
    expect(api?.state.phase).toBe('paused');

    currentNow = nowFor('track-2', 'Track Two', 40, 180);
    const nowBefore = nowCalls();
    const playsBefore = playImpl.mock.calls.length;
    await act(async () => { api?.play(); });
    await waitFor(() => api?.state.track?.id === 'track-2');
    expect(nowCalls()).toBe(nowBefore + 1);
    expect(playImpl.mock.calls.length).toBe(playsBefore + 1);
    expect(api?.state.playing).toBe(true);
    expect(api?.state.phase).toBe('playing');
    expect(audio.src).toContain('/tracks/track-2.m4a');
    expect(audio.currentTime).toBeGreaterThan(39);
    expect(audio.currentTime).toBeLessThan(42);
    expect(api?.state.positionSec).toBeGreaterThan(39);
  });

  it('wires a real WebAudio analyser graph and schedules the fade on its gain node', async () => {
    const source = { connect: vi.fn(), disconnect: vi.fn() };
    const gain = {
      gain: { value: 1, cancelScheduledValues: vi.fn(), setValueAtTime: vi.fn(), linearRampToValueAtTime: vi.fn() },
      connect: vi.fn(),
      disconnect: vi.fn(),
    };
    const analyser = {
      fftSize: 0,
      smoothingTimeConstant: 0,
      frequencyBinCount: 128,
      connect: vi.fn(),
      disconnect: vi.fn(),
      getByteFrequencyData: vi.fn(),
    };
    const created: Array<{ context: unknown }> = [];
    class FakeAudioContext {
      state = 'running';
      currentTime = 5;
      destination = {};
      resume = vi.fn(async () => {});
      close = vi.fn(async () => {});
      constructor() { created.push({ context: this }); }
      createGain() { return gain; }
      createAnalyser() { return analyser; }
      createMediaElementSource() { return source; }
    }
    vi.stubGlobal('AudioContext', FakeAudioContext);
    await mount();
    await waitFor(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    expect(api?.analyser).toBe(analyser);
    expect(created).toHaveLength(1);
    expect(source.connect).toHaveBeenCalledWith(gain);
    expect(gain.connect).toHaveBeenCalledWith(analyser);
    expect(analyser.connect).toHaveBeenCalledWith((created[0].context as { destination: unknown }).destination);

    await act(async () => { api?.setSleepTimer(15); });
    expect(gain.gain.linearRampToValueAtTime).toHaveBeenCalledWith(0, expect.closeTo(5 + 900, 3));
    await act(async () => { api?.cancelSleepTimer(); });
    expect(gain.gain.cancelScheduledValues).toHaveBeenCalled();
    expect(gain.gain.setValueAtTime).toHaveBeenLastCalledWith(1, 5);
    await unmount();
    expect((created[0].context as { close: ReturnType<typeof vi.fn> }).close).toHaveBeenCalled();
  });

  it('falls back cleanly when the browser has no AudioContext', async () => {
    await mount();
    await waitFor(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    expect(api?.analyser).toBeNull();
    expect(playImpl).toHaveBeenCalled();
    expect(api?.state.playing).toBe(true);
  });
});

describe('useTimelinePlayer sleep timer', () => {
  async function startPlayingWithFakeTimers(): Promise<void> {
    vi.useFakeTimers();
    vi.setSystemTime(NOW_MS);
    await mount();
    await flushFake(8);
    await waitForFake(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    await flushFake(2);
    expect(api?.state.playing).toBe(true);
  }

  it('counts down, fades over the last 30 seconds to silence, pauses and never auto-rejoins', async () => {
    await startPlayingWithFakeTimers();
    const audio = api?.audioRef.current as HTMLAudioElement;
    expect(audio.volume).toBeCloseTo(0.8, 3);
    await act(async () => { api?.setSleepTimer(15); });
    expect(api?.state.sleepEndsAtMs).toBe(NOW_MS + 15 * 60_000);
    expect(api?.state.sleepRemainingSec).toBe(900);
    expect(api?.state.sleepFading).toBe(false);

    // 30.75 seconds left: still at full user volume, not yet fading.
    vi.setSystemTime(NOW_MS + 15 * 60_000 - 30_750);
    await act(async () => { await vi.advanceTimersByTimeAsync(SLEEP_TICK_MS); });
    expect(api?.state.sleepRemainingSec).toBe(31);
    expect(api?.state.sleepFading).toBe(false);
    expect(audio.volume).toBeCloseTo(0.8, 3);

    // About half way through the fade window: volume should be near half.
    vi.setSystemTime(NOW_MS + 15 * 60_000 - SLEEP_FADE_MS / 2);
    await act(async () => { await vi.advanceTimersByTimeAsync(SLEEP_TICK_MS); });
    expect(api?.state.sleepFading).toBe(true);
    expect(api?.state.sleepRemainingSec).toBe(15);
    expect(audio.volume).toBeGreaterThan(0.37);
    expect(audio.volume).toBeLessThan(0.42);

    const playsBeforeEnd = playImpl.mock.calls.length;
    vi.setSystemTime(NOW_MS + 15 * 60_000 + 50);
    await act(async () => { await vi.advanceTimersByTimeAsync(SLEEP_TICK_MS); });
    await flushFake(4);
    expect(pauseImpl).toHaveBeenCalled();
    expect(api?.state.playing).toBe(false);
    expect(api?.state.phase).toBe('paused');
    expect(api?.state.sleepEnded).toBe(true);
    expect(api?.state.sleepRemainingSec).toBeNull();
    expect(api?.state.sleepEnded).toBe(true);
    expect(audio.volume).toBeCloseTo(0.8, 3);

    // The periodic poll after the timer ended must not start playback again.
    await act(async () => { await vi.advanceTimersByTimeAsync(20_000); });
    await flushFake(4);
    expect(playImpl.mock.calls.length).toBe(playsBeforeEnd);
    expect(api?.state.playing).toBe(false);
    expect(api?.state.sleepEnded).toBe(true);

    // Manual play after the timer ended fetches fresh now, restores volume and rejoins live.
    currentNow = nowFor('track-2', 'Track Two', 25, 180);
    const nowBefore = nowCalls();
    await act(async () => { api?.play(); });
    await flushFake(8);
    await waitForFake(() => api?.state.track?.id === 'track-2');
    expect(nowCalls()).toBeGreaterThan(nowBefore);
    expect(api?.state.playing).toBe(true);
    expect(api?.state.sleepEnded).toBe(false);
    expect(audio.volume).toBeCloseTo(0.8, 3);
    expect(playImpl.mock.calls.length).toBeGreaterThan(playsBeforeEnd);
  });

  it('cancelling mid-fade restores the user volume immediately and does not pause at the old end', async () => {
    await startPlayingWithFakeTimers();
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { api?.setSleepTimer(30); });
    vi.setSystemTime(NOW_MS + 30 * 60_000 - 15_000);
    await act(async () => { await vi.advanceTimersByTimeAsync(SLEEP_TICK_MS); });
    expect(api?.state.sleepFading).toBe(true);
    expect(audio.volume).toBeGreaterThan(0.37);
    expect(audio.volume).toBeLessThan(0.42);

    await act(async () => { api?.setVolume(0.5); });
    expect(api?.state.volume).toBe(0.5);
    expect(audio.volume).toBeGreaterThan(0.23);
    expect(audio.volume).toBeLessThan(0.27);

    await act(async () => { api?.cancelSleepTimer(); });
    expect(api?.state.sleepRemainingSec).toBeNull();
    expect(api?.state.sleepFading).toBe(false);
    expect(api?.state.sleepEnded).toBe(false);
    expect(api?.state.volume).toBe(0.5);
    expect(audio.volume).toBeCloseTo(0.5, 3);
    const pauses = pauseImpl.mock.calls.length;

    vi.setSystemTime(NOW_MS + 31 * 60_000);
    await act(async () => { await vi.advanceTimersByTimeAsync(1_000); });
    expect(pauseImpl.mock.calls.length).toBe(pauses);
    expect(api?.state.playing).toBe(true);
  });
});
