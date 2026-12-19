/* Launch bootstrap: static /bootstrap.json with timeout, validated cache and builtin fallback. */

import { httpJson, isRecord } from './api';

export interface BootstrapLegal {
  privacy_url: string;
  terms_url: string;
  support_email: string;
}

export interface BootstrapMaintenance {
  enabled: boolean;
  message: string;
}

export interface BootstrapConfig {
  schema_version: number;
  api_origin: string;
  cdn_origin: string;
  web_origin: string;
  legal: BootstrapLegal;
  min_supported_version: string;
  latest_version: string;
  maintenance: BootstrapMaintenance;
  fallback_playlist_url: string;
  updated_at: string;
}

export const BOOTSTRAP_URL = '/bootstrap.json';
export const BOOTSTRAP_STORAGE_KEY = 'ai-radio.bootstrap.v1';
export const BOOTSTRAP_TIMEOUT_MS = 2500;
/** The release this Web client implements; min_supported_version above it gates the app. */
export const WEB_CLIENT_VERSION = '1.0.0';

/** Same shape as the production /bootstrap.json; used when network and cache are unavailable. */
export const BUILTIN_BOOTSTRAP: BootstrapConfig = {
  schema_version: 1,
  api_origin: 'https://radio-api.lodejs.org',
  cdn_origin: 'https://radio-cdn.lodejs.org',
  web_origin: 'https://radio.lodejs.org',
  legal: {
    privacy_url: 'https://radio.lodejs.org/privacy',
    terms_url: 'https://radio.lodejs.org/terms',
    support_email: 'radio-support@lodejs.org',
  },
  min_supported_version: '1.0.0',
  latest_version: '1.0.0',
  maintenance: { enabled: false, message: '' },
  fallback_playlist_url: 'https://radio-cdn.lodejs.org/manifests/fallback.json',
  updated_at: '2026-12-19T00:00:00Z',
};

export type BootstrapSource = 'network' | 'cache' | 'builtin';

export interface BootstrapSnapshot {
  config: BootstrapConfig;
  source: BootstrapSource;
}

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem(key: string): void;
}

const SEMVER = /^\d+\.\d+\.\d+$/;

export function isLoopbackHost(hostname: string): boolean {
  return hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '[::1]' || hostname === '::1';
}

/** Origin URLs must carry a scheme; plain http is only tolerated for loopback development. */
export function isTrustedOrigin(value: unknown): value is string {
  if (typeof value !== 'string' || value.length === 0) return false;
  try {
    const url = new URL(value);
    if (url.protocol === 'https:') return true;
    if (url.protocol === 'http:') return isLoopbackHost(url.hostname);
    return false;
  } catch {
    return false;
  }
}

function isUrl(value: unknown, allowLoopbackHttp = true): value is string {
  if (typeof value !== 'string' || value.length === 0) return false;
  try {
    const url = new URL(value);
    if (url.protocol === 'https:') return true;
    if (url.protocol === 'http:') return allowLoopbackHttp;
    return false;
  } catch {
    return false;
  }
}

function isEmail(value: unknown): value is string {
  return typeof value === 'string' && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

/** Validate untrusted bootstrap JSON. Returns a normalized, trusted object or null. */
export function parseBootstrap(raw: unknown): BootstrapConfig | null {
  if (!isRecord(raw)) return null;
  if (raw.schema_version !== 1) return null;
  const { api_origin, cdn_origin, web_origin, fallback_playlist_url } = raw;
  if (!isTrustedOrigin(api_origin) || !isTrustedOrigin(cdn_origin) || !isTrustedOrigin(web_origin)) return null;
  if (typeof fallback_playlist_url !== 'string' || !isUrl(fallback_playlist_url)) return null;
  const legal = raw.legal;
  if (!isRecord(legal)) return null;
  if (typeof legal.privacy_url !== 'string' || !isUrl(legal.privacy_url)) return null;
  if (typeof legal.terms_url !== 'string' || !isUrl(legal.terms_url)) return null;
  if (!isEmail(legal.support_email)) return null;
  if (typeof raw.min_supported_version !== 'string' || !SEMVER.test(raw.min_supported_version)) return null;
  if (typeof raw.latest_version !== 'string' || !SEMVER.test(raw.latest_version)) return null;
  const maintenance = raw.maintenance;
  if (!isRecord(maintenance) || typeof maintenance.enabled !== 'boolean' || typeof maintenance.message !== 'string') return null;
  if (typeof raw.updated_at !== 'string' || Number.isNaN(Date.parse(raw.updated_at))) return null;

  return {
    schema_version: 1,
    api_origin: api_origin.replace(/\/+$/, ''),
    cdn_origin: cdn_origin.replace(/\/+$/, ''),
    web_origin: web_origin.replace(/\/+$/, ''),
    legal: {
      privacy_url: legal.privacy_url,
      terms_url: legal.terms_url,
      support_email: legal.support_email,
    },
    min_supported_version: raw.min_supported_version,
    latest_version: raw.latest_version,
    maintenance: { enabled: maintenance.enabled, message: maintenance.message },
    fallback_playlist_url,
    updated_at: raw.updated_at,
  };
}

export interface VersionTriple { major: number; minor: number; patch: number }

export function parseVersion(version: string): VersionTriple | null {
  if (!SEMVER.test(version)) return null;
  const [major, minor, patch] = version.split('.').map(Number);
  return { major, minor, patch };
}

export function compareVersions(a: string, b: string): number {
  const left = parseVersion(a);
  const right = parseVersion(b);
  if (!left || !right) return 0;
  for (const key of ['major', 'minor', 'patch'] as const) {
    if (left[key] !== right[key]) return left[key] - right[key];
  }
  return 0;
}

export function requiresUpdate(config: BootstrapConfig, clientVersion = WEB_CLIENT_VERSION): boolean {
  return compareVersions(config.min_supported_version, clientVersion) > 0;
}

function defaultStorage(): StorageLike | null {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return null;
    return window.localStorage;
  } catch {
    return null;
  }
}

export function readCachedBootstrap(storage: StorageLike | null = defaultStorage()): BootstrapConfig | null {
  if (!storage) return null;
  try {
    const raw = storage.getItem(BOOTSTRAP_STORAGE_KEY);
    if (!raw) return null;
    return parseBootstrap(JSON.parse(raw) as unknown);
  } catch {
    return null;
  }
}

export function writeCachedBootstrap(config: BootstrapConfig, storage: StorageLike | null = defaultStorage()): void {
  if (!storage) return;
  try {
    storage.setItem(BOOTSTRAP_STORAGE_KEY, JSON.stringify(config));
  } catch {
    // Storage quota/private-mode failures are non-fatal: the in-memory config still works.
  }
}

export function clearCachedBootstrap(storage: StorageLike | null = defaultStorage()): void {
  if (!storage) return;
  try {
    storage.removeItem(BOOTSTRAP_STORAGE_KEY);
  } catch {
    // ignore
  }
}

export interface LoadBootstrapOptions {
  fetchImpl?: typeof fetch;
  storage?: StorageLike | null;
  timeoutMs?: number;
  url?: string;
}

/**
 * Load bootstrap with a 2.5s timeout. Order: network -> validated localStorage -> builtin.
 * Never rejects: the app always has a configuration to boot with.
 */
export async function loadBootstrap(options: LoadBootstrapOptions = {}): Promise<BootstrapSnapshot> {
  const fetchImpl = options.fetchImpl ?? fetch;
  const storage = options.storage === undefined ? defaultStorage() : options.storage;
  const timeoutMs = options.timeoutMs ?? BOOTSTRAP_TIMEOUT_MS;
  const url = options.url ?? BOOTSTRAP_URL;

  const result = await httpJson(
    fetchImpl,
    url,
    { method: 'GET', cache: 'no-store', credentials: 'omit' },
    timeoutMs,
  );
  if (result.ok) {
    const config = parseBootstrap(result.data);
    if (config) {
      writeCachedBootstrap(config, storage);
      return { config, source: 'network' };
    }
  }

  const cached = readCachedBootstrap(storage);
  if (cached) return { config: cached, source: 'cache' };

  return { config: BUILTIN_BOOTSTRAP, source: 'builtin' };
}

export function privacyLink(config: BootstrapConfig): string {
  return config.legal.privacy_url;
}

export function termsLink(config: BootstrapConfig): string {
  return config.legal.terms_url;
}

/** Path to the local SPA legal route when the origin is ours; otherwise the configured URL. */
export function legalHref(config: BootstrapConfig, kind: 'privacy' | 'terms'): string {
  const url = kind === 'privacy' ? config.legal.privacy_url : config.legal.terms_url;
  try {
    const parsed = new URL(url);
    const here = typeof window !== 'undefined' ? new URL(window.location.origin) : null;
    if (here && parsed.origin === here.origin) return parsed.pathname + parsed.search + parsed.hash;
  } catch {
    // fall through to absolute URL
  }
  return url;
}
