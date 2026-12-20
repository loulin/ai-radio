/**
 * Pure launch runtime config: safe defaults, deep merge, validation and
 * effective config assembly. No NestJS / database imports so it can be reused
 * by unit tests and the artifact export script.
 */

import { createHash } from 'node:crypto';

export interface RadioPlaybackFlag {
  enabled: boolean;
}

export interface TextSongRequestFlag {
  enabled: boolean;
  mode: 'library_match';
}

export interface LiveSongGenerationFlag {
  enabled: boolean;
  worker_online: boolean;
  max_global_per_day: number;
  max_queue_depth: number;
  max_per_token_per_day: number;
  eta_sec: number;
  fallback_mode: 'library_match';
}

export interface VoiceCallInFlag {
  enabled: boolean;
  provider: 'moss_live_1_1';
  max_duration_sec: number;
  max_global_per_day: number;
  max_concurrent: number;
  require_consent: boolean;
}

export interface AiDjLiveVoiceFlag {
  enabled: boolean;
  provider: 'moss_live_1_1';
  fallback: 'prerecorded_clips';
}

export interface ToggleFlag {
  enabled: boolean;
}

export interface BrowserWebgpuGenerationFlag {
  enabled: boolean;
  requires_explicit_consent: boolean;
}

export interface LaunchFlags {
  radio_playback: RadioPlaybackFlag;
  text_song_request: TextSongRequestFlag;
  live_song_generation: LiveSongGenerationFlag;
  voice_call_in: VoiceCallInFlag;
  ai_dj_live_voice: AiDjLiveVoiceFlag;
  private_room: ToggleFlag;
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

export interface MaintenanceConfig {
  enabled: boolean;
  message: string;
}

export interface ReleaseConfig {
  min_supported_version: string;
  latest_version: string;
  /** Optional store links for the client update gate; empty means hide Update. */
  ios_store_url: string;
  android_store_url: string;
}

export interface LaunchRuntimeConfig {
  flags: LaunchFlags;
  kill_switch: KillSwitch;
  maintenance: MaintenanceConfig;
  release: ReleaseConfig;
}

export type DeepPartial<T> = {
  [K in keyof T]?: T[K] extends object ? DeepPartial<T[K]> : T[K];
};

export interface ConfigUpdatePatch {
  flags?: DeepPartial<LaunchFlags>;
  kill_switch?: Partial<KillSwitch>;
  maintenance?: Partial<MaintenanceConfig>;
  release?: Partial<ReleaseConfig>;
  expected_flags_version?: number;
}

export interface LaunchConfigResponse {
  schema_version: 1;
  flags_version: number;
  ttl_sec: number;
  model_provider: string;
  flags: LaunchFlags;
  kill_switch: KillSwitch;
  maintenance: MaintenanceConfig;
  release: ReleaseConfig;
  server_time_ms: number;
}

export const MODEL_PROVIDERS = ['ace_music_v1_flash', 'acestep_v15_xl_turbo'] as const;
export type MusicModelProvider = (typeof MODEL_PROVIDERS)[number];
export const DEFAULT_MODEL_PROVIDER: MusicModelProvider = 'ace_music_v1_flash';
export const CONFIG_TTL_SEC = 60;
export const DEFAULT_RELEASE_VERSION = '1.0.0';

// Semantic version as defined by semver.org (major.minor.patch with optional
// prerelease/build identifiers). No leading zeroes, no loose prefixes.
const SEMVER_RE =
  /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/;

export function isValidSemver(value: unknown): value is string {
  return typeof value === 'string' && value.length <= 64 && SEMVER_RE.test(value);
}

function resolveReleaseVersion(
  name: 'PUBLIC_MIN_SUPPORTED_VERSION' | 'PUBLIC_LATEST_VERSION',
  raw: string | undefined,
): string {
  const value = (raw ?? '').trim();
  if (value.length === 0) return DEFAULT_RELEASE_VERSION;
  if (!isValidSemver(value)) {
    throw new Error(`${name} must be a valid semver version (for example 1.0.0); got '${value}'`);
  }
  return value;
}

export function isValidHttpsStoreUrl(value: unknown): value is string {
  if (typeof value !== 'string' || value.length === 0 || value.length > 2048) return false;
  if (value.trim() !== value || /\s/.test(value)) return false;
  try {
    const parsed = new URL(value);
    return parsed.protocol === 'https:' && parsed.hostname.length > 0;
  } catch {
    return false;
  }
}

/** Store URL config accepts either an empty string (disabled) or an absolute https URL. */
export function isValidStoreUrlOrEmpty(value: unknown): value is string {
  return value === '' || isValidHttpsStoreUrl(value);
}

function resolveStoreUrl(
  name: 'PUBLIC_IOS_STORE_URL' | 'PUBLIC_ANDROID_STORE_URL',
  raw: string | undefined,
): string {
  const value = (raw ?? '').trim();
  if (value.length === 0) return '';
  if (!isValidHttpsStoreUrl(value)) {
    throw new Error(`${name} must be empty or an absolute https URL; got '${value}'`);
  }
  return value;
}

/** Resolves dynamic release thresholds/links from PUBLIC_* env vars. */
export function resolveReleaseConfig(
  env: Record<string, string | undefined> = process.env,
): ReleaseConfig {
  return {
    min_supported_version: resolveReleaseVersion('PUBLIC_MIN_SUPPORTED_VERSION', env.PUBLIC_MIN_SUPPORTED_VERSION),
    latest_version: resolveReleaseVersion('PUBLIC_LATEST_VERSION', env.PUBLIC_LATEST_VERSION),
    ios_store_url: resolveStoreUrl('PUBLIC_IOS_STORE_URL', env.PUBLIC_IOS_STORE_URL),
    android_store_url: resolveStoreUrl('PUBLIC_ANDROID_STORE_URL', env.PUBLIC_ANDROID_STORE_URL),
  };
}

export function resolveModelProvider(raw: string | undefined = process.env.AI_RADIO_MUSIC_MODEL_PROVIDER): MusicModelProvider {
  const value = (raw ?? '').trim() || DEFAULT_MODEL_PROVIDER;
  if (!(MODEL_PROVIDERS as readonly string[]).includes(value)) {
    throw new Error(
      `AI_RADIO_MUSIC_MODEL_PROVIDER must be one of ${MODEL_PROVIDERS.join(', ')}; got '${value}'`,
    );
  }
  return value as MusicModelProvider;
}

export function createDefaultRuntimeConfig(): LaunchRuntimeConfig {
  return {
    flags: {
      radio_playback: { enabled: true },
      text_song_request: { enabled: true, mode: 'library_match' },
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
    },
    kill_switch: {
      stop_all_ai_generation: false,
      stop_voice_call_in: false,
      force_library_only: false,
    },
    maintenance: { enabled: false, message: '' },
    release: resolveReleaseConfig(),
  };
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function deepMergeObjects(base: Record<string, unknown>, patch: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...base };
  for (const [key, value] of Object.entries(patch)) {
    if (value === undefined) continue;
    const current = out[key];
    if (isPlainObject(value) && isPlainObject(current)) {
      out[key] = deepMergeObjects(current, value);
    } else if (isPlainObject(value)) {
      out[key] = deepMergeObjects({}, value);
    } else {
      out[key] = value;
    }
  }
  return out;
}

export function mergeRuntimeConfig(
  base: LaunchRuntimeConfig,
  patch: ConfigUpdatePatch,
): LaunchRuntimeConfig {
  const merged = deepMergeObjects(structuredClone(base) as unknown as Record<string, unknown>, {
    flags: patch.flags ?? {},
    kill_switch: patch.kill_switch ?? {},
    maintenance: patch.maintenance ?? {},
    release: patch.release ?? {},
  });
  return merged as unknown as LaunchRuntimeConfig;
}

/** Structural equality for validated runtime config snapshots. */
export function runtimeConfigsEqual(a: LaunchRuntimeConfig, b: LaunchRuntimeConfig): boolean {
  return JSON.stringify(a) === JSON.stringify(b);
}

type FlagFieldSchema =
  | { type: 'boolean' }
  | { type: 'int'; min: number; max: number }
  | { type: 'enum'; values: readonly string[] };

const FLAG_SCHEMAS: Record<keyof LaunchFlags, Record<string, FlagFieldSchema>> = {
  radio_playback: { enabled: { type: 'boolean' } },
  text_song_request: {
    enabled: { type: 'boolean' },
    mode: { type: 'enum', values: ['library_match'] },
  },
  live_song_generation: {
    enabled: { type: 'boolean' },
    worker_online: { type: 'boolean' },
    max_global_per_day: { type: 'int', min: 0, max: 100000 },
    max_queue_depth: { type: 'int', min: 1, max: 100 },
    max_per_token_per_day: { type: 'int', min: 0, max: 100 },
    eta_sec: { type: 'int', min: 1, max: 600 },
    fallback_mode: { type: 'enum', values: ['library_match'] },
  },
  voice_call_in: {
    enabled: { type: 'boolean' },
    provider: { type: 'enum', values: ['moss_live_1_1'] },
    max_duration_sec: { type: 'int', min: 15, max: 300 },
    max_global_per_day: { type: 'int', min: 0, max: 100000 },
    max_concurrent: { type: 'int', min: 1, max: 100 },
    require_consent: { type: 'boolean' },
  },
  ai_dj_live_voice: {
    enabled: { type: 'boolean' },
    provider: { type: 'enum', values: ['moss_live_1_1'] },
    fallback: { type: 'enum', values: ['prerecorded_clips'] },
  },
  private_room: { enabled: { type: 'boolean' } },
  browser_webgpu_generation: {
    enabled: { type: 'boolean' },
    requires_explicit_consent: { type: 'boolean' },
  },
  official_ace_api: { enabled: { type: 'boolean' } },
  cloud_live_relay: { enabled: { type: 'boolean' } },
  paid_subscription: { enabled: { type: 'boolean' } },
  report_button: { enabled: { type: 'boolean' } },
  library_browse: { enabled: { type: 'boolean' } },
};

const KILL_SWITCH_FIELDS: Record<keyof KillSwitch, true> = {
  stop_all_ai_generation: true,
  stop_voice_call_in: true,
  force_library_only: true,
};

export type ConfigValidationResult =
  | { ok: true; value: ConfigUpdatePatch }
  | { ok: false; code: string; message: string };

function validationError(message: string): ConfigValidationResult {
  return { ok: false, code: 'VALIDATION_ERROR', message };
}

function validateFlagField(flag: string, prop: string, schema: FlagFieldSchema, value: unknown): string | null {
  if (schema.type === 'boolean') {
    return typeof value === 'boolean' ? null : `flags.${flag}.${prop} must be a boolean`;
  }
  if (schema.type === 'int') {
    if (typeof value !== 'number' || !Number.isInteger(value) || value < schema.min || value > schema.max) {
      return `flags.${flag}.${prop} must be an integer between ${schema.min} and ${schema.max}`;
    }
    return null;
  }
  if (typeof value !== 'string' || !schema.values.includes(value)) {
    return `flags.${flag}.${prop} must be one of: ${schema.values.join(', ')}`;
  }
  return null;
}

/**
 * Validates an internal update body. `live_song_generation.worker_online` is
 * a server-derived field: external values are ignored and never stored.
 */
export function validateConfigUpdate(body: unknown): ConfigValidationResult {
  if (!isPlainObject(body)) return validationError('Request body must be a JSON object');

  const allowedTopLevel = new Set([
    'flags',
    'kill_switch',
    'maintenance',
    'release',
    'expected_flags_version',
  ]);
  for (const key of Object.keys(body)) {
    if (!allowedTopLevel.has(key)) return validationError(`Unknown config field '${key}'`);
  }

  const patch: ConfigUpdatePatch = {};

  if (body.expected_flags_version !== undefined) {
    if (
      typeof body.expected_flags_version !== 'number' ||
      !Number.isInteger(body.expected_flags_version) ||
      body.expected_flags_version < 1
    ) {
      return validationError('expected_flags_version must be a positive integer');
    }
    patch.expected_flags_version = body.expected_flags_version;
  }

  if (body.flags !== undefined) {
    if (!isPlainObject(body.flags)) return validationError('flags must be an object');
    const flagsPatch: Record<string, Record<string, unknown>> = {};
    for (const [flagName, rawFlag] of Object.entries(body.flags)) {
      if (!(flagName in FLAG_SCHEMAS)) return validationError(`Unknown feature flag '${flagName}'`);
      if (!isPlainObject(rawFlag)) return validationError(`flags.${flagName} must be an object`);
      const schema = FLAG_SCHEMAS[flagName as keyof LaunchFlags];
      const target: Record<string, unknown> = {};
      for (const [prop, value] of Object.entries(rawFlag)) {
        if (prop === 'worker_online') continue; // derived from worker heartbeats only
        const fieldSchema = schema[prop];
        if (!fieldSchema) return validationError(`Unknown property flags.${flagName}.${prop}`);
        const error = validateFlagField(flagName, prop, fieldSchema, value);
        if (error) return validationError(error);
        target[prop] = value;
      }
      if (Object.keys(target).length > 0) flagsPatch[flagName] = target;
    }
    patch.flags = flagsPatch as DeepPartial<LaunchFlags>;
  }

  if (body.kill_switch !== undefined) {
    if (!isPlainObject(body.kill_switch)) return validationError('kill_switch must be an object');
    const ks: Record<string, boolean> = {};
    for (const [key, value] of Object.entries(body.kill_switch)) {
      if (!(key in KILL_SWITCH_FIELDS)) return validationError(`Unknown kill_switch field '${key}'`);
      if (typeof value !== 'boolean') return validationError(`kill_switch.${key} must be a boolean`);
      ks[key] = value;
    }
    patch.kill_switch = ks;
  }

  if (body.maintenance !== undefined) {
    if (!isPlainObject(body.maintenance)) return validationError('maintenance must be an object');
    for (const key of Object.keys(body.maintenance)) {
      if (key !== 'enabled' && key !== 'message') {
        return validationError(`Unknown maintenance field '${key}'`);
      }
    }
    const maintenance: Partial<MaintenanceConfig> = {};
    if (body.maintenance.enabled !== undefined) {
      if (typeof body.maintenance.enabled !== 'boolean') return validationError('maintenance.enabled must be a boolean');
      maintenance.enabled = body.maintenance.enabled;
    }
    if (body.maintenance.message !== undefined) {
      if (typeof body.maintenance.message !== 'string' || [...body.maintenance.message].length > 500) {
        return validationError('maintenance.message must be a string of at most 500 characters');
      }
      maintenance.message = body.maintenance.message;
    }
    patch.maintenance = maintenance;
  }

  if (body.release !== undefined) {
    if (!isPlainObject(body.release)) return validationError('release must be an object');
    const release: Partial<ReleaseConfig> = {};
    for (const [key, value] of Object.entries(body.release)) {
      if (key === 'min_supported_version' || key === 'latest_version') {
        if (!isValidSemver(value)) {
          return validationError(`release.${key} must be a valid semver version (for example 1.0.0)`);
        }
        release[key] = value;
        continue;
      }
      if (key === 'ios_store_url' || key === 'android_store_url') {
        if (!isValidStoreUrlOrEmpty(value)) {
          return validationError(`release.${key} must be empty or an absolute https URL`);
        }
        release[key] = value;
        continue;
      }
      return validationError(`Unknown release field '${key}'`);
    }
    patch.release = release;
  }

  return { ok: true, value: patch };
}

/** Parses a persisted runtime config, safely falling back to defaults per field. */
export function parseStoredRuntimeConfig(raw: unknown): LaunchRuntimeConfig {
  const defaults = createDefaultRuntimeConfig();
  if (!isPlainObject(raw)) return defaults;
  const normalizedRaw = stripRetiredStoredFields(raw);
  const validated = validateConfigUpdate({
    flags: normalizedRaw.flags,
    kill_switch: normalizedRaw.kill_switch,
    maintenance: normalizedRaw.maintenance,
    release: normalizedRaw.release,
  });
  if (!validated.ok) return defaults;
  const merged = mergeRuntimeConfig(defaults, validated.value);
  merged.flags.live_song_generation.worker_online = false;
  return merged;
}

/**
 * The old text-request per-token counter was retired (library matching is free
 * and only the per-IP cap remains). Drop just that historical persisted field
 * while still rejecting arbitrary unknown fields in stored/external configs.
 */
function stripRetiredStoredFields(raw: Record<string, unknown>): Record<string, unknown> {
  if (!isPlainObject(raw.flags) || !isPlainObject(raw.flags.text_song_request)) return raw;
  const textFlag = raw.flags.text_song_request;
  if (!Object.prototype.hasOwnProperty.call(textFlag, 'max_per_token_per_day')) return raw;
  const normalizedTextFlag: Record<string, unknown> = { ...textFlag };
  delete normalizedTextFlag.max_per_token_per_day;
  return {
    ...raw,
    flags: { ...raw.flags, text_song_request: normalizedTextFlag },
  };
}

export function buildConfigResponse(params: {
  runtime: LaunchRuntimeConfig;
  flagsVersion: number;
  workerOnline: boolean;
  modelProvider: MusicModelProvider;
  nowMs: number;
}): LaunchConfigResponse {
  const config = mergeRuntimeConfig(params.runtime, {});
  config.flags.live_song_generation.worker_online = params.workerOnline;
  return {
    schema_version: 1,
    flags_version: params.flagsVersion,
    ttl_sec: CONFIG_TTL_SEC,
    model_provider: params.modelProvider,
    flags: config.flags,
    kill_switch: config.kill_switch,
    maintenance: config.maintenance,
    release: config.release,
    server_time_ms: params.nowMs,
  };
}

function canonicalJson(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map((item) => canonicalJson(item)).join(',')}]`;
  if (isPlainObject(value)) {
    const entries = Object.keys(value)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${canonicalJson(value[key])}`);
    return `{${entries.join(',')}}`;
  }
  return JSON.stringify(value) ?? 'null';
}

/**
 * Deterministic strong ETag derived from flags_version + the effective runtime
 * config (including live worker_online/model provider). Excludes server_time_ms
 * so repeated polls with unchanged config can revalidate with 304.
 */
export function computeConfigEtag(
  config: Pick<
    LaunchConfigResponse,
    'flags_version' | 'model_provider' | 'flags' | 'kill_switch' | 'maintenance' | 'release'
  >,
): string {
  const payload = canonicalJson({
    flags_version: config.flags_version,
    model_provider: config.model_provider,
    flags: config.flags,
    kill_switch: config.kill_switch,
    maintenance: config.maintenance,
    release: config.release,
  });
  const digest = createHash('sha256').update(payload).digest('hex').slice(0, 32);
  return `"cfg-${digest}"`;
}

function normalizeEtag(tag: string): string {
  const trimmed = tag.trim();
  return trimmed.startsWith('W/') ? trimmed.slice(2).trim() : trimmed;
}

/** RFC 9110 weak comparison for If-None-Match against our ETag. */
export function ifNoneMatchMatches(
  header: string | string[] | undefined,
  etag: string,
): boolean {
  if (header === undefined) return false;
  const raw = Array.isArray(header) ? header.join(',') : header;
  if (raw.trim().length === 0) return false;
  const target = normalizeEtag(etag);
  for (const part of raw.split(',')) {
    const candidate = part.trim();
    if (candidate === '*') return true;
    if (normalizeEtag(candidate) === target) return true;
  }
  return false;
}
