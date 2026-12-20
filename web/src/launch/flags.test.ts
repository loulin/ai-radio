import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import {
  DEFAULT_LAUNCH_CONFIG,
  FLAGS_BACKOFF_MS,
  FLAGS_STORAGE_KEY,
  FlagsClient,
  FlagsSync,
  backoffDelayMs,
  effectiveMaintenance,
  effectiveRelease,
  effectiveRequiresUpdate,
  parseLaunchConfig,
  refreshDelayMs,
  type FlagsSnapshot,
} from './flags';
import { BUILTIN_BOOTSTRAP, type StorageLike } from './bootstrap';

function jsonResponse(data: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(status === 304 ? null : JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', ...headers } });
}

function memoryStorage(): StorageLike & { dump(): Map<string, string> } {
  const map = new Map<string, string>();
  return {
    getItem: (key) => map.get(key) ?? null,
    setItem: (key, value) => { map.set(key, value); },
    removeItem: (key) => { map.delete(key); },
    dump: () => map,
  };
}

interface WireConfig {
  schema_version: number;
  flags_version: number;
  ttl_sec: number;
  model_provider: string;
  flags: Record<string, unknown>;
  kill_switch: Record<string, unknown>;
  maintenance?: { enabled: boolean; message: string };
  release?: { min_supported_version: string; latest_version: string; ios_store_url?: string; android_store_url?: string };
  server_time_ms?: number;
}

function baseFlags(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    ...DEFAULT_LAUNCH_CONFIG.flags,
    live_song_generation: { ...DEFAULT_LAUNCH_CONFIG.flags.live_song_generation },
    text_song_request: { enabled: true, mode: 'library_match' },
    ...overrides,
  };
}

function wireConfig(overrides: Partial<WireConfig> = {}): WireConfig {
  return {
    schema_version: 1,
    flags_version: 7,
    ttl_sec: 60,
    model_provider: 'ace_music_v1_flash',
    flags: baseFlags(),
    kill_switch: { ...DEFAULT_LAUNCH_CONFIG.kill_switch },
    maintenance: { enabled: false, message: '' },
    release: { min_supported_version: '1.0.0', latest_version: '1.0.0' },
    server_time_ms: 1766113902000,
    ...overrides,
  };
}

type FetchCall = { url: string; init: RequestInit | undefined };

describe('safe defaults', () => {
  it('turns off all high-cost capabilities and asks for a 60s refresh', () => {
    const config = DEFAULT_LAUNCH_CONFIG;
    expect(config.flags.radio_playback.enabled).toBe(true);
    expect(config.flags.text_song_request.enabled).toBe(true);
    expect(config.flags.report_button.enabled).toBe(true);
    expect(config.flags.library_browse.enabled).toBe(true);
    expect(config.flags.live_song_generation.enabled).toBe(false);
    expect(config.flags.voice_call_in.enabled).toBe(false);
    expect(config.flags.ai_dj_live_voice.enabled).toBe(false);
    expect(config.flags.private_room.enabled).toBe(false);
    expect(config.flags.browser_webgpu_generation.enabled).toBe(false);
    expect(config.flags.official_ace_api.enabled).toBe(false);
    expect(config.flags.cloud_live_relay.enabled).toBe(false);
    expect(config.flags.paid_subscription.enabled).toBe(false);
    expect(config.kill_switch).toEqual({ stop_all_ai_generation: false, stop_voice_call_in: false, force_library_only: false });
    expect(config.model_provider).toBe('ace_music_v1_flash');
    expect(config.ttl_sec).toBe(60);
    expect(config.maintenance).toBeNull();
    expect(config.release).toBeNull();
  });
});

describe('parseLaunchConfig', () => {
  it('parses the round-2 payload: ttl 60, maintenance and release', () => {
    const parsed = parseLaunchConfig(wireConfig({
      flags_version: 9,
      maintenance: { enabled: true, message: 'Back at dawn.' },
      release: { min_supported_version: '1.2.0', latest_version: '1.5.0' },
    }));
    expect(parsed).not.toBeNull();
    expect(parsed?.flags_version).toBe(9);
    expect(parsed?.ttl_sec).toBe(60);
    expect(parsed?.maintenance).toEqual({ enabled: true, message: 'Back at dawn.' });
    expect(parsed?.release).toEqual({ min_supported_version: '1.2.0', latest_version: '1.5.0', ios_store_url: null, android_store_url: null });
    expect(parsed?.model_provider).toBe('ace_music_v1_flash');
    expect(parsed?.flags.text_song_request).toEqual({ enabled: true, mode: 'library_match' });
    expect(parsed?.flags.live_song_generation.max_per_token_per_day).toBe(1);
  });

  it('tolerates an older server without maintenance, release, ttl or ETag', () => {
    const old = wireConfig({ ttl_sec: 300 });
    delete old.maintenance;
    delete old.release;
    const parsed = parseLaunchConfig(old);
    expect(parsed).not.toBeNull();
    expect(parsed?.ttl_sec).toBe(300);
    expect(parsed?.maintenance).toBeNull();
    expect(parsed?.release).toBeNull();
    expect(parsed?.flags.radio_playback.enabled).toBe(true);
  });

  it('falls back to safe per-flag defaults and clamps the TTL floor to 60s', () => {
    const parsed = parseLaunchConfig({
      ...wireConfig({ ttl_sec: 5 }),
      flags: { text_song_request: { enabled: true }, live_song_generation: { enabled: 'yes' } },
    });
    expect(parsed).not.toBeNull();
    expect(parsed?.ttl_sec).toBe(60);
    expect(parsed?.flags.live_song_generation.enabled).toBe(false);
    expect(parsed?.flags.voice_call_in.enabled).toBe(false);
    expect(parsed?.flags.private_room.enabled).toBe(false);
    expect(parsed?.flags.text_song_request).toEqual({ enabled: true, mode: 'library_match' });
    expect(parsed?.flags.live_song_generation.max_per_token_per_day).toBe(1);
    expect(parsed?.flags.report_button.enabled).toBe(true);
  });

  it('ignores malformed maintenance/release instead of rejecting the config', () => {
    const parsed = parseLaunchConfig({
      ...wireConfig(),
      maintenance: { enabled: 'yes' },
      release: { min_supported_version: 'not-semver', latest_version: 3 },
    });
    expect(parsed).not.toBeNull();
    expect(parsed?.maintenance).toBeNull();
    expect(parsed?.release).toBeNull();
    const partial = parseLaunchConfig({ ...wireConfig(), release: { min_supported_version: '2.0.0' } });
    expect(partial?.release).toEqual({ min_supported_version: '2.0.0', latest_version: null, ios_store_url: null, android_store_url: null });
  });

  it('accepts optional https mobile store URLs and drops empty, insecure or malformed values', () => {
    const withStores = parseLaunchConfig(wireConfig({
      release: {
        min_supported_version: '1.0.0',
        latest_version: '1.0.0',
        ios_store_url: 'https://example.com/app',
        android_store_url: 'https://example.com/play',
      },
    }));
    expect(withStores?.release?.ios_store_url).toBe('https://example.com/app');
    expect(withStores?.release?.android_store_url).toBe('https://example.com/play');
    const bad = parseLaunchConfig(wireConfig({
      release: {
        min_supported_version: '1.0.0',
        latest_version: '1.0.0',
        ios_store_url: 'http://insecure.example/app',
        android_store_url: 'javascript:alert(1)',
      },
    }));
    expect(bad?.release?.ios_store_url).toBeNull();
    expect(bad?.release?.android_store_url).toBeNull();
    const empty = parseLaunchConfig(wireConfig({ release: { min_supported_version: '1.0.0', latest_version: '1.0.0', ios_store_url: '', android_store_url: '   ' } }));
    expect(empty?.release?.ios_store_url).toBeNull();
    expect(empty?.release?.android_store_url).toBeNull();
    expect(effectiveRelease(empty, BUILTIN_BOOTSTRAP).ios_store_url).toBeNull();
  });

  it('rejects wrong schemas and malformed flag versions', () => {
    expect(parseLaunchConfig({ ...wireConfig(), schema_version: 2 })).toBeNull();
    expect(parseLaunchConfig({ ...wireConfig(), flags_version: -1 })).toBeNull();
    expect(parseLaunchConfig({ ...wireConfig(), flags_version: 1.5 })).toBeNull();
    expect(parseLaunchConfig({ ...wireConfig(), flags: null })).toBeNull();
  });
});

describe('dynamic gates: config wins, bootstrap is the fallback', () => {
  it('uses bootstrap values while flags are loading or absent (old server)', () => {
    const boot = { ...BUILTIN_BOOTSTRAP, maintenance: { enabled: true, message: 'Bootstrap break' }, min_supported_version: '2.0.0', latest_version: '2.1.0' };
    expect(effectiveMaintenance(null, boot)).toEqual({ enabled: true, message: 'Bootstrap break' });
    expect(effectiveRequiresUpdate(null, boot)).toBe(true);
    expect(effectiveRelease(null, boot)).toEqual({ min_supported_version: '2.0.0', latest_version: '2.1.0', ios_store_url: null, android_store_url: null });
    const oldServer = { ...DEFAULT_LAUNCH_CONFIG };
    expect(effectiveMaintenance(oldServer, boot).enabled).toBe(true);
    expect(effectiveRelease(oldServer, boot).min_supported_version).toBe('2.0.0');
  });

  it('lets /v1/config turn maintenance on and off and raise/lower the release gate', () => {
    const boot = { ...BUILTIN_BOOTSTRAP };
    const maintenanceOn = parseLaunchConfig(wireConfig({ maintenance: { enabled: true, message: 'Back in five.' } }));
    expect(effectiveMaintenance(maintenanceOn, boot)).toEqual({ enabled: true, message: 'Back in five.' });
    const maintenanceOff = parseLaunchConfig(wireConfig({ maintenance: { enabled: false, message: '' } }));
    expect(effectiveMaintenance(maintenanceOff, boot).enabled).toBe(false);
    const raised = parseLaunchConfig(wireConfig({ release: { min_supported_version: '1.2.0', latest_version: '1.5.0' } }));
    expect(effectiveRequiresUpdate(raised, boot)).toBe(true);
    expect(effectiveRelease(raised, boot)).toEqual({ min_supported_version: '1.2.0', latest_version: '1.5.0', ios_store_url: null, android_store_url: null });
    const lowered = parseLaunchConfig(wireConfig({ release: { min_supported_version: '1.0.0', latest_version: '1.0.0' } }));
    expect(effectiveRequiresUpdate(lowered, boot)).toBe(false);
  });
});

describe('refresh cadence and backoff', () => {
  it('refreshes at max(60s, ttl_sec)', () => {
    expect(refreshDelayMs(60)).toBe(60_000);
    expect(refreshDelayMs(30)).toBe(60_000);
    expect(refreshDelayMs(300)).toBe(300_000);
    expect(refreshDelayMs(Number.NaN)).toBe(60_000);
  });

  it('backs off 5s → 15s → 30s → 60s cap with bounded jitter', () => {
    expect(FLAGS_BACKOFF_MS).toEqual([5000, 15000, 30000, 60000]);
    expect([0, 1, 2, 3, 4, 9].map((attempt) => backoffDelayMs(attempt, 0.5))).toEqual([5000, 15000, 30000, 60000, 60000, 60000]);
    expect(backoffDelayMs(0, 0)).toBe(4000);
    expect(backoffDelayMs(0, 0.999999)).toBe(6000);
    expect(backoffDelayMs(3, 0.999999)).toBe(60000);
    const random = vi.spyOn(Math, 'random').mockReturnValue(0.5);
    expect(backoffDelayMs(2)).toBe(30000);
    random.mockRestore();
  });
});

describe('FlagsClient: cache, ETag/304, ordering and failure handling', () => {
  let storage: ReturnType<typeof memoryStorage>;
  let now: number;
  let serverConfig: WireConfig;
  let calls: FetchCall[];
  let failing: boolean;
  let etag: string | null;
  let notModifiedWhenEtagMatches: boolean;
  let fetchDelay: (() => Promise<void>) | null;

  beforeEach(() => {
    storage = memoryStorage();
    now = 1_000_000;
    serverConfig = wireConfig();
    calls = [];
    failing = false;
    etag = '"cfg-v7"';
    notModifiedWhenEtagMatches = true;
    fetchDelay = null;
  });

  function buildClient(): FlagsClient {
    const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
      calls.push({ url: String(input), init });
      if (fetchDelay) await fetchDelay();
      if (failing) return jsonResponse({ title: 'Unavailable', status: 503, code: 'MAINTENANCE_MODE' }, 503);
      const sent = new Headers(init?.headers).get('If-None-Match');
      if (notModifiedWhenEtagMatches && etag !== null && sent === etag) {
        return jsonResponse(null, 304, { ETag: etag });
      }
      return jsonResponse(serverConfig, 200, etag ? { ETag: etag } : {});
    }) as typeof fetch;
    return new FlagsClient({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl, storage, now: () => now, timeoutMs: 100 });
  }

  it('returns a saved snapshot immediately on cold start (no network in load)', async () => {
    const first = buildClient();
    const net = await first.load();
    expect(net.source).toBe('network');
    expect(net.config.flags_version).toBe(7);
    expect(calls).toHaveLength(1);
    expect(JSON.parse(storage.getItem(FLAGS_STORAGE_KEY) ?? '{}')).toMatchObject({ etag: '"cfg-v7"' });

    const second = buildClient();
    now += 10_000;
    const cached = await second.load();
    expect(cached.source).toBe('cache');
    expect(cached.stale).toBe(false);
    expect(cached.config.flags_version).toBe(7);
    expect(calls).toHaveLength(1);
  });

  it('revalidates in the background with If-None-Match and handles 304 by keeping config and updating fetchedAt', async () => {
    const first = buildClient();
    await first.load();
    await first.refresh();
    expect(calls).toHaveLength(2);
    expect(new Headers(calls[1].init?.headers).get('If-None-Match')).toBe('"cfg-v7"');

    const client = buildClient();
    const cached = await client.load();
    expect(cached.source).toBe('cache');
    const oldFetchedAt = cached.fetchedAt;
    now += 65_000;
    const fresh = await client.refresh();
    expect(calls).toHaveLength(3);
    expect(new Headers(calls[2].init?.headers).get('If-None-Match')).toBe('"cfg-v7"');
    expect(fresh.source).toBe('network');
    expect(fresh.notModified).toBe(true);
    expect(fresh.stale).toBe(false);
    expect(fresh.error).toBeNull();
    expect(fresh.config.flags_version).toBe(7);
    expect(fresh.config.maintenance).toEqual({ enabled: false, message: '' });
    expect(fresh.fetchedAt).toBe(now);
    expect(fresh.fetchedAt).not.toBe(oldFetchedAt);
    const stored = JSON.parse(storage.getItem(FLAGS_STORAGE_KEY) ?? '{}');
    expect(stored.fetched_at).toBe(now);
    expect(stored.etag).toBe('"cfg-v7"');
  });

  it('accepts a changed 200, stores the new ETag and sends it next time', async () => {
    const client = buildClient();
    await client.load();
    serverConfig = wireConfig({ flags_version: 8, maintenance: { enabled: true, message: 'Back soon.' } });
    etag = '"cfg-v8"';
    now += 60_000;
    const next = await client.refresh();
    expect(next.notModified).toBe(false);
    expect(next.config.flags_version).toBe(8);
    expect(next.config.maintenance).toEqual({ enabled: true, message: 'Back soon.' });
    expect(new Headers(calls[0].init?.headers).get('If-None-Match')).toBeNull();
    serverConfig = wireConfig({ flags_version: 9 });
    etag = '"cfg-v9"';
    await client.refresh();
    expect(new Headers(calls[2].init?.headers).get('If-None-Match')).toBe('"cfg-v8"');
  });

  it('ignores an older flags_version from the network and keeps the newer snapshot + ETag', async () => {
    const client = buildClient();
    await client.load();
    serverConfig = wireConfig({ flags_version: 6, maintenance: { enabled: true, message: 'Stale replica' } });
    etag = '"cfg-v6"';
    const kept = await client.refresh();
    expect(kept.config.flags_version).toBe(7);
    expect(kept.config.maintenance?.enabled).toBe(false);
    expect(kept.ignoredOlder).toBe(true);
    expect(kept.error).toBeNull();
    serverConfig = wireConfig({ flags_version: 8 });
    etag = '"cfg-v8"';
    await client.refresh();
    expect(new Headers(calls[calls.length - 1].init?.headers).get('If-None-Match')).toBe('"cfg-v7"');
  });

  it('serves a stale saved snapshot immediately when cold, then refreshes in the background', async () => {
    const first = buildClient();
    await first.load();
    now += 120_000;
    serverConfig = wireConfig({ flags_version: 8 });
    etag = '"cfg-v8"';
    const client = buildClient();
    const cached = await client.load();
    expect(cached.source).toBe('cache');
    expect(cached.stale).toBe(true);
    expect(cached.config.flags_version).toBe(7);
    expect(calls).toHaveLength(1);
    const fresh = await client.refresh();
    expect(fresh.source).toBe('network');
    expect(fresh.config.flags_version).toBe(8);
    expect(calls).toHaveLength(2);
  });

  it('retains the last good snapshot on failure (without clearing the cache) and uses safe defaults only when nothing is saved', async () => {
    const client = buildClient();
    await client.load();
    now += 61_000;
    failing = true;
    const stale = await client.refresh();
    expect(stale.source).toBe('cache');
    expect(stale.stale).toBe(true);
    expect(stale.error).toBeTruthy();
    expect(stale.config.flags_version).toBe(7);
    expect(storage.getItem(FLAGS_STORAGE_KEY)).not.toBeNull();
    now += 5_000;
    const retried = await client.refresh();
    expect(retried.config.flags_version).toBe(7);
    expect(retried.stale).toBe(true);

    storage.removeItem(FLAGS_STORAGE_KEY);
    const bare = buildClient();
    const defaults = await bare.load();
    expect(defaults.source).toBe('default');
    expect(defaults.stale).toBe(true);
    expect(defaults.error).toBeTruthy();
    expect(defaults.config.flags_version).toBe(0);
    expect(defaults.config.flags.live_song_generation.enabled).toBe(false);
  });

  it('deduplicates concurrent refreshes into a single request', async () => {
    const gate: { release: (() => void) | null } = { release: null };
    fetchDelay = () => new Promise<void>((resolve) => { gate.release = resolve; });
    const client = buildClient();
    const a = client.refresh();
    const b = client.refresh();
    const c = client.refresh();
    expect(calls).toHaveLength(1);
    await Promise.resolve();
    gate.release?.();
    const [ra, rb, rc] = await Promise.all([a, b, c]);
    expect(calls).toHaveLength(1);
    expect(ra.config.flags_version).toBe(7);
    expect(rb).toBe(ra);
    expect(rc).toBe(ra);
  });

  it('works with an old server that sends no ETag and old TTL', async () => {
    etag = null;
    serverConfig = wireConfig({ ttl_sec: 300 });
    delete serverConfig.maintenance;
    delete serverConfig.release;
    const client = buildClient();
    const first = await client.load();
    expect(first.config.ttl_sec).toBe(300);
    expect(first.config.maintenance).toBeNull();
    now += 300_000;
    const again = await client.refresh();
    expect(new Headers(calls[1].init?.headers).get('If-None-Match')).toBeNull();
    expect(again.config.flags_version).toBe(7);
    expect(JSON.parse(storage.getItem(FLAGS_STORAGE_KEY) ?? '{}').etag).toBeNull();
  });

  it('ignores corrupt cache entries', async () => {
    storage.setItem(FLAGS_STORAGE_KEY, '{not json');
    const client = buildClient();
    const snapshot = await client.load();
    expect(snapshot.source).toBe('network');
    expect(calls).toHaveLength(1);
  });

  it('treats 304 without any saved config as a failure and falls back to safe defaults', async () => {
    etag = null;
    const fetchImpl = (async () => jsonResponse(null, 304)) as typeof fetch;
    const client = new FlagsClient({ apiOrigin: 'http://127.0.0.1:3300', fetchImpl, storage, now: () => now, timeoutMs: 100 });
    const snapshot = await client.load();
    expect(snapshot.source).toBe('default');
    expect(snapshot.error).toBeTruthy();
  });
});

describe('FlagsSync: silent auto-sync, ETag, events and backoff', () => {
  let storage: ReturnType<typeof memoryStorage>;
  let now: number;
  let serverConfig: WireConfig;
  let calls: FetchCall[];
  let failing: boolean;
  let etag: string | null;
  let client: FlagsClient;
  let snapshots: FlagsSnapshot[];
  let sync: FlagsSync;
  let visibility: DocumentVisibilityState;
  let wait: Promise<void> | null;
  let releaseWait: (() => void) | null;

  function buildSync(options: { random?: () => number; seedStorage?: boolean } = {}): FlagsSync {
    client = new FlagsClient({
      apiOrigin: 'http://127.0.0.1:3300',
      fetchImpl: (async (input: RequestInfo | URL, init?: RequestInit) => {
        calls.push({ url: String(input), init });
        if (wait) await wait;
        if (failing) return jsonResponse({ title: 'Unavailable', status: 503, code: 'MAINTENANCE_MODE' }, 503);
        const sent = new Headers(init?.headers).get('If-None-Match');
        if (etag !== null && sent === etag) return jsonResponse(null, 304, { ETag: etag });
        return jsonResponse(serverConfig, 200, etag ? { ETag: etag } : {});
      }) as typeof fetch,
      storage,
      now: () => now,
      timeoutMs: 100,
    });
    snapshots = [];
    sync = new FlagsSync({
      client,
      onSnapshot: (snapshot) => { snapshots.push(snapshot); },
      random: options.random ?? (() => 0.5),
    });
    return sync;
  }

  beforeEach(() => {
    vi.useFakeTimers();
    storage = memoryStorage();
    now = 1_800_000_000_000;
    serverConfig = wireConfig();
    calls = [];
    failing = false;
    etag = '"cfg-v7"';
    snapshots = [];
    visibility = 'visible';
    wait = null;
    releaseWait = null;
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => visibility });
  });

  afterEach(() => {
    sync?.stop();
    Reflect.deleteProperty(document, 'visibilityState');
    vi.useRealTimers();
  });

  it('cold start: cached snapshot shown immediately, background revalidation applies, then a 60s timer', async () => {
    const warmer = new FlagsClient({
      apiOrigin: 'http://127.0.0.1:3300',
      fetchImpl: (async () => jsonResponse(wireConfig({ flags_version: 7 }), 200, { ETag: '"cfg-v7"' })) as typeof fetch,
      storage,
      now: () => now,
    });
    await warmer.load();
    calls = [];
    now += 65_000;
    serverConfig = wireConfig({ flags_version: 8, release: { min_supported_version: '1.0.0', latest_version: '1.4.0' } });
    etag = '"cfg-v8"';
    buildSync();
    wait = new Promise<void>((resolve) => { releaseWait = resolve; });
    const started = sync.start();
    await vi.advanceTimersByTimeAsync(0);
    expect(snapshots).toHaveLength(1);
    expect(snapshots[0]?.source).toBe('cache');
    expect(snapshots[0]?.stale).toBe(true);
    expect(snapshots[0]?.config.flags_version).toBe(7);
    expect(new Headers(calls[0].init?.headers).get('If-None-Match')).toBe('"cfg-v7"');
    (releaseWait as unknown as (() => void))();
    wait = null;
    await started;
    expect(snapshots).toHaveLength(2);
    expect(snapshots[1].source).toBe('network');
    expect(snapshots[1].config.flags_version).toBe(8);
    expect(snapshots[1].config.release?.latest_version).toBe('1.4.0');
    expect(calls).toHaveLength(1);
    // Next automatic refresh is 60s later; it revalidates with the new ETag and accepts a 304.
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(calls).toHaveLength(2);
    expect(new Headers(calls[1].init?.headers).get('If-None-Match')).toBe('"cfg-v8"');
    expect(snapshots[snapshots.length - 1].notModified).toBe(true);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(8);
    expect(snapshots[snapshots.length - 1].fetchedAt).toBe(now);
  });

  it('no cache: fetches on start, then refreshes every 60s while foreground', async () => {
    buildSync();
    await sync.start();
    expect(snapshots).toHaveLength(1);
    expect(snapshots[0].source).toBe('network');
    expect(calls).toHaveLength(1);
    now += 60_000;
    serverConfig = wireConfig({ flags_version: 8 });
    etag = '"cfg-v8"';
    await vi.advanceTimersByTimeAsync(59_999);
    expect(calls).toHaveLength(1);
    await vi.advanceTimersByTimeAsync(1);
    expect(calls).toHaveLength(2);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(8);
  });

  it('keeps last good snapshot on failure and retries with 5s → 15s → 30s → 60s jittered backoff', async () => {
    buildSync();
    await sync.start();
    expect(calls).toHaveLength(1);
    failing = true;
    // First periodic attempt fails at +60s.
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(calls).toHaveLength(2);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(7);
    expect(snapshots[snapshots.length - 1].stale).toBe(true);
    expect(snapshots[snapshots.length - 1].error).toBeTruthy();
    // Backoff sequence with random = 0.5: 5s, 15s, 30s, 60s, 60s.
    const delays = [5000, 15000, 30000, 60000, 60000];
    let expectedCalls = 2;
    for (const delay of delays) {
      await vi.advanceTimersByTimeAsync(delay - 1);
      expect(calls).toHaveLength(expectedCalls);
      await vi.advanceTimersByTimeAsync(1);
      expectedCalls += 1;
      expect(calls).toHaveLength(expectedCalls);
      expect(snapshots[snapshots.length - 1].config.flags_version).toBe(7);
    }
    // Recovery resets the backoff and returns to the 60s cadence.
    failing = false;
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(calls).toHaveLength(expectedCalls + 1);
    expect(snapshots[snapshots.length - 1].error).toBeNull();
    now += 5000;
    await vi.advanceTimersByTimeAsync(5000);
    expect(calls).toHaveLength(expectedCalls + 1);
    now += 55_000;
    await vi.advanceTimersByTimeAsync(55_000);
    expect(calls).toHaveLength(expectedCalls + 2);
  });

  it('refreshes immediately on window online and on visibilitychange → visible, and pauses the timer while hidden', async () => {
    buildSync();
    await sync.start();
    expect(calls).toHaveLength(1);
    serverConfig = wireConfig({ flags_version: 8 });
    etag = '"cfg-v8"';
    window.dispatchEvent(new Event('online'));
    await vi.advanceTimersByTimeAsync(0);
    expect(calls).toHaveLength(2);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(8);

    // Hidden: the periodic timer must not fire.
    visibility = 'hidden';
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => visibility });
    document.dispatchEvent(new Event('visibilitychange'));
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(calls).toHaveLength(2);

    // Back to visible: immediate refresh, even though the interval had not elapsed.
    serverConfig = wireConfig({ flags_version: 9 });
    etag = '"cfg-v9"';
    visibility = 'visible';
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => visibility });
    document.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(0);
    expect(calls).toHaveLength(3);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(9);
    // And the 60s timer is re-armed.
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    expect(calls).toHaveLength(4);
  });

  it('refreshes immediately when the app reports a config-relevant API error, and clears maintenance automatically', async () => {
    serverConfig = wireConfig({ flags_version: 7, maintenance: { enabled: true, message: 'Back soon.' } });
    buildSync();
    await sync.start();
    expect(snapshots[snapshots.length - 1].config.maintenance?.enabled).toBe(true);
    // Server clears maintenance before the 60s timer; an API error hint asks for an immediate refresh.
    serverConfig = wireConfig({ flags_version: 8, maintenance: { enabled: false, message: '' } });
    etag = '"cfg-v8"';
    await sync.refreshNow('api-error');
    expect(calls).toHaveLength(2);
    expect(snapshots[snapshots.length - 1].config.maintenance?.enabled).toBe(false);
    expect(snapshots[snapshots.length - 1].config.flags_version).toBe(8);
    // Duplicate hints while a refresh is in flight are de-duplicated.
    const p1 = sync.refreshNow('api-error');
    const p2 = sync.refreshNow('online');
    expect(calls).toHaveLength(3);
    await Promise.all([p1, p2]);
    expect(calls).toHaveLength(3);
  });

  it('ignores an older flags_version during periodic sync and never downgrades', async () => {
    buildSync();
    await sync.start();
    serverConfig = wireConfig({ flags_version: 5, maintenance: { enabled: true, message: 'Stale' } });
    etag = '"cfg-v5"';
    now += 60_000;
    await vi.advanceTimersByTimeAsync(60_000);
    const last = snapshots[snapshots.length - 1];
    expect(last.config.flags_version).toBe(7);
    expect(last.config.maintenance?.enabled).toBe(false);
    expect(last.ignoredOlder).toBe(true);
  });

  it('stop() clears timers and listeners', async () => {
    buildSync();
    await sync.start();
    expect(calls).toHaveLength(1);
    sync.stop();
    now += 600_000;
    await vi.advanceTimersByTimeAsync(600_000);
    window.dispatchEvent(new Event('online'));
    await vi.advanceTimersByTimeAsync(0);
    expect(calls).toHaveLength(1);
  });
});
