/* Station settings (/v1/config): validated, cached, refreshed silently with ETag + backoff. */

import { httpJson, isRecord } from './api';
import {
  WEB_CLIENT_VERSION,
  compareVersions,
  type BootstrapConfig,
  type StorageLike,
} from './bootstrap';

export interface RadioPlaybackFlag { enabled: boolean }
export interface TextSongRequestFlag { enabled: boolean; mode: string; max_per_token_per_day: number }
export interface LiveSongGenerationFlag {
  enabled: boolean;
  worker_online: boolean;
  max_global_per_day: number;
  max_queue_depth: number;
  max_per_token_per_day: number;
  eta_sec: number;
  fallback_mode: string;
}
export interface VoiceCallInFlag {
  enabled: boolean;
  provider: string;
  max_duration_sec: number;
  max_global_per_day: number;
  max_concurrent: number;
  require_consent: boolean;
}
export interface AiDjLiveVoiceFlag { enabled: boolean; provider: string; fallback: string }
export interface PrivateRoomFlag { enabled: boolean }
export interface BrowserWebgpuGenerationFlag { enabled: boolean; requires_explicit_consent: boolean }
export interface ToggleFlag { enabled: boolean }

export interface LaunchFlags {
  radio_playback: RadioPlaybackFlag;
  text_song_request: TextSongRequestFlag;
  live_song_generation: LiveSongGenerationFlag;
  voice_call_in: VoiceCallInFlag;
  ai_dj_live_voice: AiDjLiveVoiceFlag;
  private_room: PrivateRoomFlag;
  browser_webgpu_generation: BrowserWebgpuGenerationFlag;
  official_ace_api: ToggleFlag;
  cloud_live_relay: ToggleFlag;
  paid_subscription: ToggleFlag;
  report_button: ToggleFlag;
  library_browse: ToggleFlag;
}

export interface KillSwitch {
  stop_all_ai_generation: boolean;
  stop_voice_call_in: boolean;
  force_library_only: boolean;
}

/** Dynamic station-wide maintenance notice delivered with /v1/config. */
export interface FlagsMaintenance {
  enabled: boolean;
  message: string;
}

/** Dynamic release gates delivered with /v1/config. Null fields fall back to bootstrap. */
export interface FlagsRelease {
  min_supported_version: string | null;
  latest_version: string | null;
  /** Optional mobile store URLs shipped with /v1/config; absent or empty means no link. */
  ios_store_url?: string | null;
  android_store_url?: string | null;
}

export interface LaunchConfig {
  schema_version: 1;
  flags_version: number;
  ttl_sec: number;
  model_provider: string;
  flags: LaunchFlags;
  kill_switch: KillSwitch;
  /** Null when an older server does not send the field; bootstrap is then the fallback. */
  maintenance: FlagsMaintenance | null;
  /** Null when an older server does not send the field; bootstrap is then the fallback. */
  release: FlagsRelease | null;
  server_time_ms: number;
}

/** Safe default matching the frozen contract: all high-cost capabilities are off. */
export const DEFAULT_FLAGS: LaunchFlags = {
  radio_playback: { enabled: true },
  text_song_request: { enabled: true, mode: 'library_match', max_per_token_per_day: 5 },
  live_song_generation: {
    enabled: false,
    worker_online: false,
    max_global_per_day: 20,
    max_queue_depth: 3,
    max_per_token_per_day: 1,
    eta_sec: 45,
    fallback_mode: 'library_match',
  },
  voice_call_in: {
    enabled: false,
    provider: 'moss_live_1_1',
    max_duration_sec: 60,
    max_global_per_day: 10,
    max_concurrent: 1,
    require_consent: true,
  },
  ai_dj_live_voice: { enabled: false, provider: 'moss_live_1_1', fallback: 'prerecorded_clips' },
  private_room: { enabled: false },
  browser_webgpu_generation: { enabled: false, requires_explicit_consent: true },
  official_ace_api: { enabled: false },
  cloud_live_relay: { enabled: false },
  paid_subscription: { enabled: false },
  report_button: { enabled: true },
  library_browse: { enabled: true },
};

export const DEFAULT_KILL_SWITCH: KillSwitch = {
  stop_all_ai_generation: false,
  stop_voice_call_in: false,
  force_library_only: false,
};

/** Refresh cadence floor. The server normally asks for ttl_sec: 60. */
export const DEFAULT_TTL_SEC = 60;
export const MIN_TTL_SEC = 60;

export const DEFAULT_LAUNCH_CONFIG: LaunchConfig = {
  schema_version: 1,
  flags_version: 0,
  ttl_sec: DEFAULT_TTL_SEC,
  model_provider: 'ace_music_v1_flash',
  flags: DEFAULT_FLAGS,
  kill_switch: DEFAULT_KILL_SWITCH,
  maintenance: null,
  release: null,
  server_time_ms: 0,
};

const SEMVER = /^\d+\.\d+\.\d+$/;

function recordOf(value: unknown): Record<string, unknown> {
  return isRecord(value) ? value : {};
}

function readBool(source: Record<string, unknown>, key: string, fallback: boolean): boolean {
  return typeof source[key] === 'boolean' ? (source[key] as boolean) : fallback;
}

function readNumber(source: Record<string, unknown>, key: string, fallback: number): number {
  const value = source[key];
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function readText(source: Record<string, unknown>, key: string, fallback: string): string {
  return typeof source[key] === 'string' ? (source[key] as string) : fallback;
}

export function mergeFlags(raw: unknown): LaunchFlags {
  const src = recordOf(raw);
  const defaults = DEFAULT_FLAGS;
  const radio = recordOf(src.radio_playback);
  const text = recordOf(src.text_song_request);
  const live = recordOf(src.live_song_generation);
  const voice = recordOf(src.voice_call_in);
  const dj = recordOf(src.ai_dj_live_voice);
  const room = recordOf(src.private_room);
  const webgpu = recordOf(src.browser_webgpu_generation);
  const ace = recordOf(src.official_ace_api);
  const relay = recordOf(src.cloud_live_relay);
  const paid = recordOf(src.paid_subscription);
  const report = recordOf(src.report_button);
  const library = recordOf(src.library_browse);
  return {
    radio_playback: { enabled: readBool(radio, 'enabled', defaults.radio_playback.enabled) },
    text_song_request: {
      enabled: readBool(text, 'enabled', defaults.text_song_request.enabled),
      mode: readText(text, 'mode', defaults.text_song_request.mode),
      max_per_token_per_day: readNumber(text, 'max_per_token_per_day', defaults.text_song_request.max_per_token_per_day),
    },
    live_song_generation: {
      enabled: readBool(live, 'enabled', defaults.live_song_generation.enabled),
      worker_online: readBool(live, 'worker_online', defaults.live_song_generation.worker_online),
      max_global_per_day: readNumber(live, 'max_global_per_day', defaults.live_song_generation.max_global_per_day),
      max_queue_depth: readNumber(live, 'max_queue_depth', defaults.live_song_generation.max_queue_depth),
      max_per_token_per_day: readNumber(live, 'max_per_token_per_day', defaults.live_song_generation.max_per_token_per_day),
      eta_sec: readNumber(live, 'eta_sec', defaults.live_song_generation.eta_sec),
      fallback_mode: readText(live, 'fallback_mode', defaults.live_song_generation.fallback_mode),
    },
    voice_call_in: {
      enabled: readBool(voice, 'enabled', defaults.voice_call_in.enabled),
      provider: readText(voice, 'provider', defaults.voice_call_in.provider),
      max_duration_sec: readNumber(voice, 'max_duration_sec', defaults.voice_call_in.max_duration_sec),
      max_global_per_day: readNumber(voice, 'max_global_per_day', defaults.voice_call_in.max_global_per_day),
      max_concurrent: readNumber(voice, 'max_concurrent', defaults.voice_call_in.max_concurrent),
      require_consent: readBool(voice, 'require_consent', defaults.voice_call_in.require_consent),
    },
    ai_dj_live_voice: {
      enabled: readBool(dj, 'enabled', defaults.ai_dj_live_voice.enabled),
      provider: readText(dj, 'provider', defaults.ai_dj_live_voice.provider),
      fallback: readText(dj, 'fallback', defaults.ai_dj_live_voice.fallback),
    },
    private_room: { enabled: readBool(room, 'enabled', defaults.private_room.enabled) },
    browser_webgpu_generation: {
      enabled: readBool(webgpu, 'enabled', defaults.browser_webgpu_generation.enabled),
      requires_explicit_consent: readBool(webgpu, 'requires_explicit_consent', defaults.browser_webgpu_generation.requires_explicit_consent),
    },
    official_ace_api: { enabled: readBool(ace, 'enabled', defaults.official_ace_api.enabled) },
    cloud_live_relay: { enabled: readBool(relay, 'enabled', defaults.cloud_live_relay.enabled) },
    paid_subscription: { enabled: readBool(paid, 'enabled', defaults.paid_subscription.enabled) },
    report_button: { enabled: readBool(report, 'enabled', defaults.report_button.enabled) },
    library_browse: { enabled: readBool(library, 'enabled', defaults.library_browse.enabled) },
  };
}

export function mergeKillSwitch(raw: unknown): KillSwitch {
  const src = recordOf(raw);
  return {
    stop_all_ai_generation: readBool(src, 'stop_all_ai_generation', false),
    stop_voice_call_in: readBool(src, 'stop_voice_call_in', false),
    force_library_only: readBool(src, 'force_library_only', false),
  };
}

export function parseMaintenance(raw: unknown): FlagsMaintenance | null {
  if (!isRecord(raw) || typeof raw.enabled !== 'boolean') return null;
  return { enabled: raw.enabled, message: typeof raw.message === 'string' ? raw.message : '' };
}

export function parseRelease(raw: unknown): FlagsRelease | null {
  if (!isRecord(raw)) return null;
  const min = typeof raw.min_supported_version === 'string' && SEMVER.test(raw.min_supported_version) ? raw.min_supported_version : null;
  const latest = typeof raw.latest_version === 'string' && SEMVER.test(raw.latest_version) ? raw.latest_version : null;
  if (min === null && latest === null) return null;
  return {
    min_supported_version: min,
    latest_version: latest,
    ios_store_url: parseStoreUrl(raw.ios_store_url),
    android_store_url: parseStoreUrl(raw.android_store_url),
  };
}

/** Store links must be absolute https URLs; empty or malformed values are omitted. */
function parseStoreUrl(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  try {
    const url = new URL(trimmed);
    return url.protocol === 'https:' ? url.toString() : null;
  } catch {
    return null;
  }
}

/** Validate GET /v1/config. Missing new fields stay null so older servers keep working. */
export function parseLaunchConfig(raw: unknown): LaunchConfig | null {
  if (!isRecord(raw)) return null;
  if (raw.schema_version !== 1) return null;
  if (!isRecord(raw.flags)) return null;
  const flagsVersion = raw.flags_version;
  if (typeof flagsVersion !== 'number' || !Number.isInteger(flagsVersion) || flagsVersion < 0) return null;
  const ttl = raw.ttl_sec;
  const ttlSec = typeof ttl === 'number' && Number.isFinite(ttl) && ttl > 0
    ? Math.max(MIN_TTL_SEC, Math.min(Math.round(ttl), 86400))
    : DEFAULT_TTL_SEC;
  const serverTime = raw.server_time_ms;
  return {
    schema_version: 1,
    flags_version: flagsVersion,
    ttl_sec: ttlSec,
    model_provider: readText(raw, 'model_provider', DEFAULT_LAUNCH_CONFIG.model_provider),
    flags: mergeFlags(raw.flags),
    kill_switch: mergeKillSwitch(raw.kill_switch),
    maintenance: parseMaintenance(raw.maintenance),
    release: parseRelease(raw.release),
    server_time_ms: typeof serverTime === 'number' && Number.isFinite(serverTime) ? serverTime : 0,
  };
}

// ---------------------------------------------------------------------------
// Dynamic gates: /v1/config wins once it carries the field; bootstrap is the
// initial value and the fallback for older servers.
// ---------------------------------------------------------------------------

export function effectiveMaintenance(config: LaunchConfig | null | undefined, bootstrap: BootstrapConfig): FlagsMaintenance {
  if (config?.maintenance) return config.maintenance;
  return { enabled: bootstrap.maintenance.enabled, message: bootstrap.maintenance.message };
}

export function effectiveRelease(
  config: LaunchConfig | null | undefined,
  bootstrap: BootstrapConfig,
): { min_supported_version: string; latest_version: string; ios_store_url: string | null; android_store_url: string | null } {
  return {
    min_supported_version: config?.release?.min_supported_version ?? bootstrap.min_supported_version,
    latest_version: config?.release?.latest_version ?? bootstrap.latest_version,
    ios_store_url: config?.release?.ios_store_url ?? null,
    android_store_url: config?.release?.android_store_url ?? null,
  };
}

export function effectiveRequiresUpdate(
  config: LaunchConfig | null | undefined,
  bootstrap: BootstrapConfig,
  clientVersion: string = WEB_CLIENT_VERSION,
): boolean {
  const release = effectiveRelease(config, bootstrap);
  return compareVersions(release.min_supported_version, clientVersion) > 0;
}

export const FLAGS_STORAGE_KEY = 'ai-radio.flags.v1';
export const FLAGS_TIMEOUT_MS = 3000;
/** 5s → 15s → 30s → 60s (capped), with ±20% jitter. */
export const FLAGS_BACKOFF_MS = [5000, 15000, 30000, 60000] as const;
export const FLAGS_REFRESH_FLOOR_SEC = 60;

/** Foreground refresh interval: the server TTL, never faster than once a minute. */
export function refreshDelayMs(ttlSec: number): number {
  const safe = typeof ttlSec === 'number' && Number.isFinite(ttlSec) && ttlSec > 0 ? ttlSec : DEFAULT_TTL_SEC;
  return Math.max(FLAGS_REFRESH_FLOOR_SEC, Math.min(safe, 86400)) * 1000;
}

/** Exponential backoff with jitter. `rand` in [0, 1); 0.5 yields the exact base delay. */
export function backoffDelayMs(attempt: number, rand: number = Math.random()): number {
  const index = Math.max(0, Math.min(Math.floor(attempt), FLAGS_BACKOFF_MS.length - 1));
  const base = FLAGS_BACKOFF_MS[index];
  const r = Number.isFinite(rand) ? Math.max(0, Math.min(1, rand)) : 0.5;
  const jittered = base * (0.8 + r * 0.4);
  return Math.min(FLAGS_BACKOFF_MS[FLAGS_BACKOFF_MS.length - 1], Math.round(jittered));
}

interface CachedFlags {
  config: LaunchConfig;
  fetched_at: number;
  etag: string | null;
}

export type FlagsSource = 'network' | 'cache' | 'default';

export interface FlagsSnapshot {
  config: LaunchConfig;
  source: FlagsSource;
  /** Diagnostics only: the snapshot is older than its TTL or the last refresh failed. */
  stale: boolean;
  fetchedAt: number | null;
  error: string | null;
  /** True when the last refresh was confirmed by an HTTP 304. */
  notModified?: boolean;
  /** True when a server response carried an older flags_version and was ignored. */
  ignoredOlder?: boolean;
}

export interface FlagsClientOptions {
  apiOrigin: string;
  fetchImpl?: typeof fetch;
  storage?: StorageLike | null;
  now?: () => number;
  timeoutMs?: number;
}

function defaultStorage(): StorageLike | null {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return null;
    return window.localStorage;
  } catch {
    return null;
  }
}

function defaultSnapshot(error: string | null): FlagsSnapshot {
  return { config: DEFAULT_LAUNCH_CONFIG, source: 'default', stale: true, fetchedAt: null, error };
}

/**
 * Client for /v1/config. Keeps a last-good snapshot in memory and localStorage,
 * uses conditional GETs (If-None-Match) and never replaces a newer version with
 * an older one. It never throws.
 */
export class FlagsClient {
  private readonly apiOrigin: string;
  private readonly fetchImpl: typeof fetch;
  private readonly storage: StorageLike | null;
  private readonly now: () => number;
  private readonly timeoutMs: number;
  private snapshot: FlagsSnapshot | null = null;
  private etag: string | null = null;
  private inflight: Promise<FlagsSnapshot> | null = null;

  constructor(options: FlagsClientOptions) {
    this.apiOrigin = options.apiOrigin;
    this.fetchImpl = options.fetchImpl ?? fetch;
    this.storage = options.storage === undefined ? defaultStorage() : options.storage;
    this.now = options.now ?? (() => Date.now());
    this.timeoutMs = options.timeoutMs ?? FLAGS_TIMEOUT_MS;
  }

  get current(): FlagsSnapshot | null {
    return this.snapshot;
  }

  readCache(): CachedFlags | null {
    if (!this.storage) return null;
    try {
      const raw = this.storage.getItem(FLAGS_STORAGE_KEY);
      if (!raw) return null;
      const parsed: unknown = JSON.parse(raw);
      if (!isRecord(parsed)) return null;
      const config = parseLaunchConfig(parsed.config);
      const fetchedAt = parsed.fetched_at;
      const etag = typeof parsed.etag === 'string' && parsed.etag.length > 0 ? parsed.etag : null;
      if (!config || typeof fetchedAt !== 'number' || !Number.isFinite(fetchedAt)) return null;
      return { config, fetched_at: fetchedAt, etag };
    } catch {
      return null;
    }
  }

  private writeCache(config: LaunchConfig, fetchedAt: number, etag: string | null): void {
    if (!this.storage) return;
    try {
      this.storage.setItem(FLAGS_STORAGE_KEY, JSON.stringify({ config, fetched_at: fetchedAt, etag } satisfies CachedFlags));
    } catch {
      // ignore quota/private-mode errors
    }
  }

  clearCache(): void {
    this.snapshot = null;
    this.etag = null;
    if (!this.storage) return;
    try {
      this.storage.removeItem(FLAGS_STORAGE_KEY);
    } catch {
      // ignore
    }
  }

  /** The best config we already hold: fresh network, retained cache, or saved storage. */
  private goodSnapshot(): FlagsSnapshot | null {
    const current = this.snapshot;
    if (current && current.source === 'network') return { ...current, error: null, stale: false };
    if (current && current.source === 'cache') {
      if (current.config.flags_version > 0 || current.fetchedAt !== null) {
        return { ...current, error: null };
      }
    }
    const cached = this.readCache();
    if (cached) {
      if (this.etag === null) this.etag = cached.etag;
      return { config: cached.config, source: 'cache', stale: false, fetchedAt: cached.fetched_at, error: null };
    }
    return null;
  }

  private accept(config: LaunchConfig, opts: { fetchedAt?: number; etag: string | null; write: boolean; notModified?: boolean }): FlagsSnapshot {
    const fetchedAt = opts.fetchedAt ?? this.now();
    const snapshot: FlagsSnapshot = {
      config,
      source: 'network',
      stale: false,
      fetchedAt,
      error: null,
      notModified: opts.notModified === true,
    };
    this.snapshot = snapshot;
    if (opts.write) this.writeCache(config, fetchedAt, opts.etag);
    return snapshot;
  }

  private fail(error: string): FlagsSnapshot {
    const good = this.goodSnapshot();
    const snapshot: FlagsSnapshot = good
      ? { ...good, source: 'cache', stale: true, error }
      : defaultSnapshot(error);
    this.snapshot = snapshot;
    return snapshot;
  }

  private describeFailure(result: Awaited<ReturnType<typeof httpJson>>): string {
    if (result.error === 'timeout') return 'The settings request timed out.';
    if (result.error === 'network') return 'The settings request could not reach the station.';
    return result.problem?.code ?? result.problem?.title ?? result.error ?? `Settings request failed (${result.status}).`;
  }

  private async doRefresh(): Promise<FlagsSnapshot> {
    const nowMs = this.now();
    const headers: Record<string, string> = {};
    if (this.etag) headers['If-None-Match'] = this.etag;
    const result = await httpJson(
      this.fetchImpl,
      `${this.apiOrigin.replace(/\/+$/, '')}/v1/config`,
      { method: 'GET', cache: 'no-store', headers },
      this.timeoutMs,
    );
    const good = this.goodSnapshot();

    if (result.notModified) {
      if (!good) return this.fail('The station answered with no changes, but no saved settings were found.');
      if (result.etag) this.etag = result.etag;
      return this.accept(good.config, { fetchedAt: nowMs, etag: this.etag, write: true, notModified: true });
    }

    if (result.ok) {
      const config = parseLaunchConfig(result.data);
      if (!config) return this.fail('The station settings could not be read.');
      if (good && config.flags_version < good.config.flags_version) {
        // Never move backwards: ignore older flags_version and keep the newer snapshot.
        const kept: FlagsSnapshot = { ...good, stale: false, error: null, ignoredOlder: true };
        this.snapshot = kept;
        return kept;
      }
      const etag = result.etag ?? null;
      this.etag = etag;
      return this.accept(config, { fetchedAt: nowMs, etag, write: true });
    }

    return this.fail(this.describeFailure(result));
  }

  /**
   * Cold start. A saved snapshot is returned immediately (even if stale, so the
   * caller can revalidate in the background); with nothing saved, wait for the network.
   */
  async load(): Promise<FlagsSnapshot> {
    if (this.snapshot) return this.snapshot;
    const cached = this.readCache();
    if (cached) {
      this.etag = cached.etag;
      const nowMs = this.now();
      const snapshot: FlagsSnapshot = {
        config: cached.config,
        source: 'cache',
        stale: nowMs - cached.fetched_at >= refreshDelayMs(cached.config.ttl_sec),
        fetchedAt: cached.fetched_at,
        error: null,
      };
      this.snapshot = snapshot;
      return snapshot;
    }
    return this.refresh();
  }

  /** Revalidate with the server. Concurrent calls share one in-flight request. */
  refresh(): Promise<FlagsSnapshot> {
    if (this.inflight) return this.inflight;
    let run: Promise<FlagsSnapshot>;
    run = this.doRefresh()
      .catch(() => this.fail('The station settings could not be refreshed.'))
      .finally(() => { if (this.inflight === run) this.inflight = null; });
    this.inflight = run;
    return run;
  }
}

export type FlagsRefreshTrigger = 'startup' | 'timer' | 'visible' | 'online' | 'api-error' | 'manual' | 'debug';

export interface FlagsSyncOptions {
  client: FlagsClient;
  onSnapshot: (snapshot: FlagsSnapshot) => void;
  random?: () => number;
  doc?: Document | null;
  win?: Window | null;
}

/**
 * Silent auto-sync for /v1/config:
 * - cold start: cached snapshot immediately, then background revalidation;
 * - periodic foreground refresh every max(60s, ttl_sec);
 * - immediate refresh when the tab becomes visible, the network returns online,
 *   or the app reports a config-relevant API error;
 * - exponential backoff with jitter on failure, keeping the last good snapshot;
 * - pauses its timer while the page is hidden and resumes when visible.
 */
export class FlagsSync {
  private readonly client: FlagsClient;
  private readonly onSnapshot: (snapshot: FlagsSnapshot) => void;
  private readonly random: () => number;
  private readonly doc: Document | null;
  private readonly win: Window | null;
  private started = false;
  private timer: ReturnType<typeof setTimeout> | null = null;
  private active: Promise<void> | null = null;
  private backoffAttempt = 0;
  private lastTrigger: FlagsRefreshTrigger = 'startup';

  constructor(options: FlagsSyncOptions) {
    this.client = options.client;
    this.onSnapshot = options.onSnapshot;
    this.random = options.random ?? (() => Math.random());
    this.doc = options.doc === undefined ? (typeof document !== 'undefined' ? document : null) : options.doc;
    this.win = options.win === undefined ? (typeof window !== 'undefined' ? window : null) : options.win;
  }

  get running(): boolean {
    return this.started;
  }

  /** Diagnostics for the debug panel only. */
  get diagnostics(): { trigger: FlagsRefreshTrigger; backoffAttempt: number; timerArmed: boolean } {
    return { trigger: this.lastTrigger, backoffAttempt: this.backoffAttempt, timerArmed: this.timer !== null };
  }

  private readonly onVisibility = (): void => {
    if (this.doc?.visibilityState === 'visible') void this.refreshNow('visible');
    else this.clearTimer();
  };

  private readonly onOnline = (): void => {
    void this.refreshNow('online');
  };

  private bind(): void {
    this.doc?.addEventListener('visibilitychange', this.onVisibility);
    this.win?.addEventListener('online', this.onOnline);
  }

  private unbind(): void {
    this.doc?.removeEventListener('visibilitychange', this.onVisibility);
    this.win?.removeEventListener('online', this.onOnline);
  }

  private clearTimer(): void {
    if (this.timer !== null) {
      clearTimeout(this.timer);
      this.timer = null;
    }
  }

  private arm(delayMs: number): void {
    this.clearTimer();
    if (!this.started) return;
    if (this.doc && this.doc.visibilityState === 'hidden') return;
    if (this.win === null) return;
    this.timer = setTimeout(() => {
      this.timer = null;
      void this.refreshNow('timer');
    }, Math.max(0, delayMs));
  }

  private afterRefresh(snapshot: FlagsSnapshot): void {
    if (snapshot.error !== null) {
      const delay = backoffDelayMs(this.backoffAttempt, this.random());
      this.backoffAttempt = Math.min(this.backoffAttempt + 1, FLAGS_BACKOFF_MS.length);
      this.arm(delay);
    } else {
      this.backoffAttempt = 0;
      this.arm(refreshDelayMs(snapshot.config.ttl_sec));
    }
  }

  private async bootstrapRun(): Promise<void> {
    const initial = await this.client.load();
    if (!this.started) return;
    this.onSnapshot(initial);
    if (initial.source === 'cache') {
      // Stale-while-revalidate: the saved snapshot is already on screen; confirm silently.
      const fresh = await this.client.refresh();
      if (!this.started) return;
      this.lastTrigger = 'startup';
      this.onSnapshot(fresh);
      this.afterRefresh(fresh);
    } else {
      this.afterRefresh(initial);
    }
  }

  start(): Promise<void> {
    if (this.started) return this.active ?? Promise.resolve();
    this.started = true;
    this.bind();
    let run: Promise<void>;
    run = this.bootstrapRun()
      .catch(() => undefined)
      .finally(() => { if (this.active === run) this.active = null; });
    this.active = run;
    return run;
  }

  stop(): void {
    this.started = false;
    this.clearTimer();
    this.unbind();
    this.active = null;
  }

  /** Refresh now (timer, visibility, online, API hint or debug). De-duplicated and silent. */
  refreshNow(trigger: FlagsRefreshTrigger = 'manual'): Promise<void> {
    if (!this.started) return Promise.resolve();
    if (this.active) return this.active;
    this.clearTimer();
    let run: Promise<void>;
    run = (async () => {
      const snapshot = await this.client.refresh();
      if (!this.started) return;
      this.lastTrigger = trigger;
      this.onSnapshot(snapshot);
      this.afterRefresh(snapshot);
    })()
      .catch(() => undefined)
      .finally(() => { if (this.active === run) this.active = null; });
    this.active = run;
    return run;
  }
}
