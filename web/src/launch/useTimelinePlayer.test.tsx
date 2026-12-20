import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import type { BootstrapConfig } from './bootstrap';
import {
  FALLBACK_STORAGE_KEY,
  MAX_AUDIO_RECOVERY_ATTEMPTS,
  NOW_POLL_MS,
  SLEEP_FADE_MS,
  SLEEP_TICK_MS,
  useTimelinePlayer,
  type TimelinePlayerApi,
} from './useTimelinePlayer';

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
    // First call is the muted synchronous gesture unlock; second is the real join after fresh /now.
    expect(playImpl).toHaveBeenCalledTimes(2);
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
    expect(playImpl.mock.calls.length).toBe(playsBefore + 2);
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

  it('joins with a fresh now instead of a stale Welcome anchor', async () => {
    await mount();
    await waitFor(() => api?.state.track?.id === 'track-1');
    const audio = api?.audioRef.current as HTMLAudioElement;
    currentNow = nowFor('track-2', 'Track Two', 70, 180);
    const nowBefore = nowCalls();
    await act(async () => { api?.enter(); });
    await waitFor(() => api?.state.track?.id === 'track-2');
    expect(nowCalls()).toBeGreaterThan(nowBefore);
    expect(audio.src).toContain('/tracks/track-2.m4a');
    expect(api?.state.playing).toBe(true);
    expect(api?.state.positionSec).toBeGreaterThan(69);
    expect(api?.state.positionSec).toBeLessThan(72);
  });

  it('unlocks the existing audio element synchronously inside enter so a later async play is allowed', async () => {
    await mount();
    await waitFor(() => api?.state.track?.id === 'track-1');
    const audio = api?.audioRef.current as HTMLAudioElement;
    const originalPlay = HTMLMediaElement.prototype.play;
    let gestureActive = false;
    let unlocked = false;
    let laterOutsideCalls = 0;
    const gesturePlay = vi.fn(function (this: HTMLMediaElement) {
      if (!gestureActive) {
        if (!unlocked) return Promise.reject(new DOMException('Playback blocked without a gesture', 'NotAllowedError'));
        laterOutsideCalls += 1;
      } else {
        unlocked = true;
      }
      mediaPaused = false;
      this.dispatchEvent(new Event('play'));
      this.dispatchEvent(new Event('playing'));
      return Promise.resolve();
    });
    Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: gesturePlay });
    try {
      currentNow = nowFor('track-2', 'Track Two', 70, 180);
      let callsInsideGesture = 0;
      await act(async () => {
        gestureActive = true;
        api?.enter();
        // Counted in the very same synchronous stack as the click, before any await resolves.
        callsInsideGesture = gesturePlay.mock.calls.length;
        gestureActive = false;
      });
      expect(callsInsideGesture).toBe(1);
      expect(unlocked).toBe(true);
      await waitFor(() => api?.state.track?.id === 'track-2');
      await waitFor(() => api?.state.playing === true && api?.state.phase === 'playing');
      // The real join happened after the async /now returned, yet inherited the gesture unlock.
      expect(laterOutsideCalls).toBeGreaterThanOrEqual(1);
      expect(api?.state.playing).toBe(true);
      expect(api?.state.phase).toBe('playing');
      expect(audio.muted).toBe(false);
      expect(audio.volume).toBeCloseTo(0.8, 3);
      expect(api?.state.positionSec).toBeGreaterThan(69);
      expect(api?.state.positionSec).toBeLessThan(72);
      expect(api?.state.blocked).toBe(false);
    } finally {
      Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: originalPlay });
    }
  });

  it('unlocks with a silent WAV inside the gesture when /now has not returned yet, then joins fresh and ignores the stale first response', async () => {
    let releaseFirstNow: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.endsWith('/v1/station/now')) {
        if (!releaseFirstNow) return await new Promise<Response>((resolve) => { releaseFirstNow = resolve; });
        return json(currentNow);
      }
      return json({ title: 'Not Found', status: 404 }, 404);
    });
    await mount();
    await waitFor(() => releaseFirstNow !== null);
    const audio = api?.audioRef.current as HTMLAudioElement;
    expect(audio.getAttribute('src')).toBeNull();

    const originalPlay = HTMLMediaElement.prototype.play;
    let gestureActive = false;
    let unlocked = false;
    let laterOutsideCalls = 0;
    let srcAtGesturePlay = '';
    const gesturePlay = vi.fn(function (this: HTMLMediaElement) {
      if (!gestureActive) {
        if (!unlocked) return Promise.reject(new DOMException('Playback blocked without a gesture', 'NotAllowedError'));
        laterOutsideCalls += 1;
      } else {
        unlocked = true;
        srcAtGesturePlay = this.getAttribute('src') ?? '';
      }
      mediaPaused = false;
      this.dispatchEvent(new Event('play'));
      this.dispatchEvent(new Event('playing'));
      return Promise.resolve();
    });
    Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: gesturePlay });
    try {
      currentNow = nowFor('track-2', 'Track Two', 70, 180);
      let callsInsideGesture = 0;
      await act(async () => {
        gestureActive = true;
        api?.enter();
        callsInsideGesture = gesturePlay.mock.calls.length;
        gestureActive = false;
      });
      expect(callsInsideGesture).toBe(1);
      expect(srcAtGesturePlay.startsWith('data:audio/wav;base64,')).toBe(true);
      expect(unlocked).toBe(true);
      await waitFor(() => api?.state.track?.id === 'track-2');
      await waitFor(() => api?.state.playing === true && api?.state.phase === 'playing');
      expect(laterOutsideCalls).toBeGreaterThanOrEqual(1);
      expect(audio.src).toContain('/tracks/track-2.m4a');
      expect(api?.state.positionSec).toBeGreaterThan(69);
      expect(api?.state.positionSec).toBeLessThan(72);

      // The first request finally answers with the old track: it is stale and must be dropped.
      await act(async () => {
        releaseFirstNow?.(json(nowFor('track-1', 'Track One', 10, 180)));
        await Promise.resolve();
        await Promise.resolve();
      });
      await flush(12);
      expect(api?.state.track?.id).toBe('track-2');
      expect(api?.state.playing).toBe(true);
    } finally {
      Object.defineProperty(HTMLMediaElement.prototype, 'play', { configurable: true, value: originalPlay });
    }
  });
});

describe('useTimelinePlayer pause latch, race guard and bounded audio recovery', () => {
  async function startWithFakeTimers(): Promise<void> {
    vi.useFakeTimers();
    vi.setSystemTime(NOW_MS);
    await mount();
    await flushFake(10);
    await waitForFake(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    await flushFake(12);
    await waitForFake(() => api?.state.playing === true);
  }

  it('freezes track, position and source while paused across polls, then rejoins fresh on play', async () => {
    await startWithFakeTimers();
    await act(async () => { api?.pause(); });
    const paused = api!.state;
    expect(paused.phase).toBe('paused');
    currentNow = nowFor('track-2', 'Track Two', 40, 180);
    const playsBefore = playImpl.mock.calls.length;
    const nowBefore = nowCalls();
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS + 200); });
    await flushFake(10);
    expect(nowCalls()).toBe(nowBefore);
    expect(api?.state.track?.id).toBe('track-1');
    expect(api?.state.source).toBe('live');
    expect(api?.state.positionSec).toBeCloseTo(paused.positionSec, 1);
    expect(api?.state.playing).toBe(false);
    expect(playImpl.mock.calls.length).toBe(playsBefore);

    await act(async () => { api?.play(); });
    await flushFake(14);
    await waitForFake(() => api?.state.track?.id === 'track-2');
    expect(nowCalls()).toBeGreaterThan(nowBefore);
    expect(api?.state.playing).toBe(true);
    expect(api?.state.positionSec).toBeGreaterThan(39);
    expect(api?.state.positionSec).toBeLessThan(43);
  });

  it('drops a poll response that arrives after the listener paused', async () => {
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let release: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/v1/station/now')) {
        return await new Promise<Response>((resolve) => { release = resolve; });
      }
      return baseFetch(input, init);
    });
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS); });
    expect(release).not.toBeNull();
    await act(async () => { api?.pause(); });
    const staleNow = nowFor('track-2', 'Track Two', 40, 180);
    await act(async () => {
      release?.(json(staleNow));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(12);
    expect(api?.state.track?.id).toBe('track-1');
    expect(api?.state.playing).toBe(false);
    expect(api?.state.phase).toBe('paused');
    expect(api?.state.positionSec).toBeLessThan(20);
  });

  it('stops retrying a bad live URL after the per-instance limit and enters the backup playlist', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    vi.useFakeTimers();
    vi.setSystemTime(NOW_MS);
    const backup = {
      schema_version: 1, schedule_version: 3, generated_at: '2026-12-19T00:00:00Z',
      epoch_ms: NOW_MS - 10_000, gap_ms: 0,
      tracks: [{ id: 'backup-1', title: 'Backup One', caption: 'Backup', duration_sec: 180, is_ai_generated: true, audio_path: '/tracks/backup-1.m4a' }],
    };
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/manifests/fallback.json')) return json(backup);
      return baseFetch(input, init);
    });
    await mount();
    await flushFake(12);
    await waitForFake(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    await flushFake(12);
    await waitForFake(() => api?.state.playing === true);
    const audio = api?.audioRef.current as HTMLAudioElement;
    for (let attempt = 0; attempt <= MAX_AUDIO_RECOVERY_ATTEMPTS; attempt += 1) {
      await act(async () => {
        audio.dispatchEvent(new Event('error'));
        await vi.advanceTimersByTimeAsync(720);
        await flushFake(12);
      });
    }
    await flushFake(16);
    expect(api?.state.source).toBe('fallback');
    expect(api?.state.track?.id).toBe('backup-1');
    expect(api?.state.playing).toBe(true);
    expect(audio.src).toContain('/tracks/backup-1.m4a');
  });

  it('shows an explicit error instead of Paused when the boundary and backup are both unavailable', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let failNow = false;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (failNow && String(input).endsWith('/v1/station/now')) throw new Error('offline');
      return baseFetch(input, init);
    });
    failNow = true;
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => {
      audio.dispatchEvent(new Event('ended'));
      await vi.advanceTimersByTimeAsync(0);
    });
    await flushFake(16);
    expect(api?.state.phase).toBe('error');
    expect(api?.state.error).toBeTruthy();
    expect(api?.state.playing).toBe(false);

    failNow = false;
    currentNow = nowFor('track-2', 'Track Two', 30, 180);
    await act(async () => { api?.play(); });
    await flushFake(16);
    await waitForFake(() => api?.state.track?.id === 'track-2');
    expect(api?.state.playing).toBe(true);
    expect(api?.state.error).toBeNull();
  });

  it('clears a pending 700ms error retry when Play takes over, and Try again works after that join fails', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let holdNow = false;
    const heldNow: Array<(reason: unknown) => void> = [];
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (holdNow && String(input).endsWith('/v1/station/now')) {
        return await new Promise<Response>((_resolve, reject) => { heldNow.push(reject); });
      }
      return baseFetch(input, init);
    });
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { audio.dispatchEvent(new Event('error')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('error');

    // The listener presses Play inside the old 700ms error-retry window; that fresh join is still in flight when the old deadline passes.
    holdNow = true;
    const callsBeforePlay = nowCalls();
    await act(async () => {
      api?.play();
      await vi.advanceTimersByTimeAsync(0);
    });
    await flushFake(4);
    expect(nowCalls()).toBe(callsBeforePlay + 1);
    await act(async () => { await vi.advanceTimersByTimeAsync(800); });
    await flushFake(10);
    // The old timer must have been cleared by Play: no hidden second /now request took ownership.
    expect(nowCalls()).toBe(callsBeforePlay + 1);

    // Now the fresh join actually fails; its own finally must release the in-flight ownership.
    await act(async () => {
      for (const reject of heldNow) reject(new Error('offline'));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(20);
    expect(api?.state.phase).toBe('error');
    expect(api?.state.playing).toBe(false);

    holdNow = false;
    currentNow = nowFor('track-2', 'Track Two', 30, 180);
    const callsBeforeRetry = nowCalls();
    await act(async () => { await api?.retry(); });
    await flushFake(20);
    await waitForFake(() => api?.state.track?.id === 'track-2');
    expect(nowCalls()).toBeGreaterThan(callsBeforeRetry);
    expect(api?.state.playing).toBe(true);
    expect(api?.state.phase).toBe('playing');
  });

  it('keeps a 700ms error retry alive when an in-flight poll later returns the same track 200', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let releasePoll: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/v1/station/now') && releasePoll === null) {
        return await new Promise<Response>((resolve) => { releasePoll = resolve; });
      }
      return baseFetch(input, init);
    });
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS); });
    expect(releasePoll).not.toBeNull();
    const nowAtPoll = nowCalls();
    const playsBefore = playImpl.mock.calls.length;

    await act(async () => { audio.dispatchEvent(new Event('error')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('error');

    // 100ms after the error the in-flight poll answers with the SAME track 200.
    await act(async () => { await vi.advanceTimersByTimeAsync(100); });
    await act(async () => {
      releasePoll?.(json(currentNow));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(12);
    expect(nowCalls()).toBe(nowAtPoll);
    expect(api?.state.phase).toBe('error');
    expect(api?.state.playing).toBe(false);
    expect(playImpl.mock.calls.length).toBe(playsBefore);

    // The 700ms watchdog must still fire; a same-track 200 does not restart audio.
    await act(async () => { await vi.advanceTimersByTimeAsync(620); });
    await flushFake(24);
    expect(nowCalls()).toBeGreaterThan(nowAtPoll);
    expect(playImpl.mock.calls.length).toBeGreaterThan(playsBefore);
    await waitForFake(() => api?.state.playing === true && api?.state.phase === 'playing');
  });

  it('keeps a 4s stall watchdog alive when an in-flight poll later returns the same track 200', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let releasePoll: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/v1/station/now') && releasePoll === null) {
        return await new Promise<Response>((resolve) => { releasePoll = resolve; });
      }
      return baseFetch(input, init);
    });
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS); });
    expect(releasePoll).not.toBeNull();
    const nowAtPoll = nowCalls();
    const playsBefore = playImpl.mock.calls.length;

    await act(async () => { audio.dispatchEvent(new Event('waiting')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('buffering');

    // 1s later the in-flight poll answers with the SAME track 200 while the watchdog is pending.
    await act(async () => { await vi.advanceTimersByTimeAsync(1000); });
    await act(async () => {
      releasePoll?.(json(currentNow));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(12);
    expect(nowCalls()).toBe(nowAtPoll);
    expect(api?.state.phase).toBe('buffering');
    expect(playImpl.mock.calls.length).toBe(playsBefore);

    // Remaining ~3s to the 4s stall deadline: the watchdog still performs recovery.
    await act(async () => { await vi.advanceTimersByTimeAsync(3050); });
    await flushFake(24);
    expect(nowCalls()).toBeGreaterThan(nowAtPoll);
    expect(playImpl.mock.calls.length).toBeGreaterThan(playsBefore);
    await waitForFake(() => api?.state.playing === true && api?.state.phase === 'playing');
  });

  it('does not skip polling forever after a pending watchdog: a poll waits, recovery fires, then polling resumes', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const audio = api?.audioRef.current as HTMLAudioElement;
    const playsBefore = playImpl.mock.calls.length;
    // Error 100ms before the regular poll is due: that poll must not clear the pending retry.
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS - 100); });
    await act(async () => { audio.dispatchEvent(new Event('error')); });
    await flushFake(2);
    const nowAtError = nowCalls();
    await act(async () => { await vi.advanceTimersByTimeAsync(150); });
    await flushFake(10);
    // The poll early-returned while the watchdog was pending; no poll fetch was sent.
    expect(nowCalls()).toBe(nowAtError);
    expect(api?.state.phase).toBe('error');
    await act(async () => { await vi.advanceTimersByTimeAsync(600); });
    await flushFake(24);
    expect(nowCalls()).toBeGreaterThan(nowAtError);
    expect(playImpl.mock.calls.length).toBeGreaterThan(playsBefore);
    await waitForFake(() => api?.state.playing === true && api?.state.phase === 'playing');
    // The next regular interval is still scheduled and can poll normally after recovery.
    const nowAfterRecovery = nowCalls();
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS); });
    await flushFake(16);
    expect(nowCalls()).toBe(nowAfterRecovery + 1);
  });

  it('retires an error retry scheduled during an in-flight poll once the poll fresh-applies a new track', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let releasePoll: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/v1/station/now') && releasePoll === null) {
        return await new Promise<Response>((resolve) => { releasePoll = resolve; });
      }
      return baseFetch(input, init);
    });
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS); });
    expect(releasePoll).not.toBeNull();
    const nowAtPoll = nowCalls();
    const playsBefore = playImpl.mock.calls.length;
    await act(async () => { audio.dispatchEvent(new Event('error')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('error');

    currentNow = nowFor('track-2', 'Track Two', 45, 180);
    await act(async () => {
      releasePoll?.(json(currentNow));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(24);
    await waitForFake(() => api?.state.track?.id === 'track-2');
    await waitForFake(() => api?.state.playing === true && api?.state.phase === 'playing');
    const nowAfterApply = nowCalls();
    const playsAfterApply = playImpl.mock.calls.length;
    expect(nowAfterApply).toBe(nowAtPoll);
    expect(playsAfterApply).toBeGreaterThan(playsBefore);

    await act(async () => { await vi.advanceTimersByTimeAsync(900); });
    await flushFake(24);
    expect(nowCalls()).toBe(nowAfterApply);
    expect(playImpl.mock.calls.length).toBe(playsAfterApply);
    expect(api?.state.track?.id).toBe('track-2');
    expect(api?.state.playing).toBe(true);
  });

  it('retires an error retry scheduled while a resume fetch is in flight once that fetch fresh-applies', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    await startWithFakeTimers();
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => { api?.pause(); });
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let releaseResume: ((response: Response) => void) | null = null;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/v1/station/now') && releaseResume === null) {
        return await new Promise<Response>((resolve) => { releaseResume = resolve; });
      }
      return baseFetch(input, init);
    });
    // Fresh now describes the SAME track instance as before the pause (same anchor key),
    // so only applyLive retiring the timer (not the anchor-key check) can cancel the old retry.
    currentNow = nowFor('track-1', 'Track One', 10, 180);
    const nowBeforeResume = nowCalls();
    await act(async () => { api?.play(); });
    await flushFake(4);
    expect(releaseResume).not.toBeNull();
    expect(nowCalls()).toBe(nowBeforeResume + 1);
    const playsBeforeResume = playImpl.mock.calls.length;

    // Audio error arrives while the resume /now is still in flight.
    await act(async () => { audio.dispatchEvent(new Event('error')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('error');
    await act(async () => {
      releaseResume?.(json(currentNow));
      await Promise.resolve();
      await Promise.resolve();
    });
    await flushFake(24);
    await waitForFake(() => api?.state.playing === true && api?.state.phase === 'playing');
    const nowAfterApply = nowCalls();
    const playsAfterApply = playImpl.mock.calls.length;
    expect(playsAfterApply).toBeGreaterThan(playsBeforeResume);

    await act(async () => { await vi.advanceTimersByTimeAsync(900); });
    await flushFake(24);
    expect(nowCalls()).toBe(nowAfterApply);
    expect(playImpl.mock.calls.length).toBe(playsAfterApply);
    expect(api?.state.track?.id).toBe('track-1');
    expect(api?.state.playing).toBe(true);
  });

  it('keeps the fallback gap deadline across canplay and a failed poll, then starts on time', async () => {
    window.localStorage.removeItem(FALLBACK_STORAGE_KEY);
    vi.useFakeTimers();
    vi.setSystemTime(NOW_MS);
    const gapManifest = {
      schema_version: 1, schedule_version: 4, generated_at: '2026-12-19T00:00:00Z',
      epoch_ms: NOW_MS - 100_000, gap_ms: 20_000,
      tracks: [
        { id: 'gap-a', title: 'Gap A', caption: '', duration_sec: 100, is_ai_generated: true, audio_path: '/tracks/gap-a.m4a' },
        { id: 'gap-b', title: 'Gap B', caption: '', duration_sec: 50, is_ai_generated: true, audio_path: '/tracks/gap-b.m4a' },
      ],
    };
    const baseFetch = fetchMock.getMockImplementation() as (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;
    let failNow = false;
    fetchMock.mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
      if (String(input).endsWith('/manifests/fallback.json')) return json(gapManifest);
      if (failNow && String(input).endsWith('/v1/station/now')) throw new Error('offline');
      return baseFetch(input, init);
    });
    await mount();
    await flushFake(12);
    await waitForFake(() => api?.state.track?.id === 'track-1');
    await act(async () => { api?.enter(); });
    await flushFake(12);
    await waitForFake(() => api?.state.playing === true);
    const playsBefore = playImpl.mock.calls.length;
    failNow = true;
    const audio = api?.audioRef.current as HTMLAudioElement;
    await act(async () => {
      audio.dispatchEvent(new Event('ended'));
      await vi.advanceTimersByTimeAsync(0);
    });
    await flushFake(20);
    expect(api?.state.source).toBe('fallback');
    expect(api?.state.track?.id).toBe('gap-b');
    expect(api?.state.phase).toBe('buffering');
    expect(api?.state.playing).toBe(false);
    expect(playImpl.mock.calls.length).toBe(playsBefore);

    // A preloaded track firing canplay must not flip the room to Paused and stop polling/timer state.
    await act(async () => { audio.dispatchEvent(new Event('canplay')); });
    await flushFake(2);
    expect(api?.state.phase).toBe('buffering');
    expect(api?.state.playing).toBe(false);

    // A regular 15s live poll fails once inside the 20s gap. It advances the live op token,
    // but the fallback deadline is anchored to the manifest and must still fire.
    const nowBeforePoll = nowCalls();
    await act(async () => { await vi.advanceTimersByTimeAsync(NOW_POLL_MS + 200); });
    await flushFake(20);
    expect(nowCalls()).toBeGreaterThan(nowBeforePoll);
    expect(api?.state.source).toBe('fallback');
    expect(api?.state.track?.id).toBe('gap-b');
    expect(api?.state.phase).toBe('buffering');
    expect(api?.state.playing).toBe(false);
    expect(playImpl.mock.calls.length).toBe(playsBefore);

    await act(async () => { await vi.advanceTimersByTimeAsync(6000); });
    await flushFake(20);
    expect(api?.state.track?.id).toBe('gap-b');
    expect(api?.state.playing).toBe(true);
    expect(api?.state.positionSec).toBeLessThan(4);
    expect(playImpl.mock.calls.length).toBeGreaterThan(playsBefore);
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
