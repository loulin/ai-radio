import { describe, expect, it } from 'vitest';
import {
  BOOTSTRAP_STORAGE_KEY,
  BUILTIN_BOOTSTRAP,
  compareVersions,
  deriveBuiltinBootstrap,
  legalHref,
  loadBootstrap,
  parseBootstrap,
  requiresUpdate,
  type StorageLike,
} from './bootstrap';

function jsonResponse(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json' } });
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

describe('parseBootstrap', () => {
  it('accepts the production bootstrap and normalizes origins', () => {
    const production = {
      ...BUILTIN_BOOTSTRAP,
      api_origin: 'https://radio-api.lodejs.org/',
      cdn_origin: 'https://radio-cdn.lodejs.org',
      web_origin: 'https://radio.lodejs.org',
      fallback_playlist_url: 'https://radio-cdn.lodejs.org/manifests/fallback.json',
      legal: { privacy_url: 'https://radio.lodejs.org/privacy', terms_url: 'https://radio.lodejs.org/terms', support_email: 'radio-support@lodejs.org' },
    };
    const parsed = parseBootstrap(production);
    expect(parsed).not.toBeNull();
    expect(parsed?.api_origin).toBe('https://radio-api.lodejs.org');
    expect(parsed?.legal.support_email).toBe('radio-support@lodejs.org');
    expect(parsed?.fallback_playlist_url).toBe('https://radio-cdn.lodejs.org/manifests/fallback.json');
  });

  it('accepts loopback http origins for local development', () => {
    const local = {
      ...BUILTIN_BOOTSTRAP,
      api_origin: 'http://127.0.0.1:3300',
      cdn_origin: 'http://127.0.0.1:3300',
      web_origin: 'http://127.0.0.1:3320',
      legal: { privacy_url: 'http://127.0.0.1:3320/privacy', terms_url: 'http://127.0.0.1:3320/terms', support_email: 'radio-support@lodejs.org' },
      fallback_playlist_url: 'http://127.0.0.1:3300/manifests/fallback.json',
    };
    expect(parseBootstrap(local)).not.toBeNull();
  });

  it('rejects the wrong schema, insecure non-loopback origins, relative fallbacks, bad legal and bad versions', () => {
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, schema_version: 2 })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, api_origin: 'http://radio-api.lodejs.org' })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, fallback_playlist_url: '/manifests/fallback.json' })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, legal: { ...BUILTIN_BOOTSTRAP.legal, support_email: 'nope' } })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, min_supported_version: 'v1' })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, fallback_playlist_url: 'http://cdn.example.com/manifests/fallback.json' })).toBeNull();
    expect(parseBootstrap({ ...BUILTIN_BOOTSTRAP, legal: { ...BUILTIN_BOOTSTRAP.legal, privacy_url: 'http://radio.lodejs.org/privacy' } })).toBeNull();
    expect(parseBootstrap(null)).toBeNull();
  });
});

describe('builtin bootstrap origin derivation', () => {
  it('derives local API/CDN for loopback and same-origin for other deployments', () => {
    const local = deriveBuiltinBootstrap('http://127.0.0.1:3320');
    expect(local.api_origin).toBe('http://127.0.0.1:3300');
    expect(local.cdn_origin).toBe('http://127.0.0.1:3300');
    expect(local.web_origin).toBe('http://127.0.0.1:3320');
    expect(local.fallback_playlist_url).toBe('http://127.0.0.1:3300/manifests/fallback.json');
    const other = deriveBuiltinBootstrap('https://radio.example.org');
    expect(other.api_origin).toBe('https://radio.example.org');
    expect(other.legal.privacy_url).toBe('https://radio.example.org/privacy');
    expect(parseBootstrap(other)).not.toBeNull();
  });
});

describe('loadBootstrap', () => {
  it('fetches /bootstrap.json with no-store, validates it and caches the result', async () => {
    const storage = memoryStorage();
    const calls: Array<{ url: string; init: RequestInit | undefined }> = [];
    const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
      calls.push({ url: String(input), init });
      return jsonResponse(BUILTIN_BOOTSTRAP);
    }) as typeof fetch;
    const snapshot = await loadBootstrap({ fetchImpl, storage, timeoutMs: 200 });
    expect(snapshot.source).toBe('network');
    expect(snapshot.config.api_origin).toBe(BUILTIN_BOOTSTRAP.api_origin);
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toBe('/bootstrap.json');
    expect(calls[0].init?.cache).toBe('no-store');
    expect(storage.getItem(BOOTSTRAP_STORAGE_KEY)).toContain('schema_version');
  });

  it('falls back to a validated cache when the network fails', async () => {
    const storage = memoryStorage();
    const cached = { ...BUILTIN_BOOTSTRAP, latest_version: '1.0.1' };
    storage.setItem(BOOTSTRAP_STORAGE_KEY, JSON.stringify(cached));
    const fetchImpl = (async () => { throw new Error('offline'); }) as typeof fetch;
    const snapshot = await loadBootstrap({ fetchImpl, storage, timeoutMs: 200 });
    expect(snapshot.source).toBe('cache');
    expect(snapshot.config.latest_version).toBe('1.0.1');
  });

  it('ignores an invalid cache and uses the builtin contract', async () => {
    const storage = memoryStorage();
    storage.setItem(BOOTSTRAP_STORAGE_KEY, JSON.stringify({ schema_version: 1 }));
    const fetchImpl = (async () => jsonResponse(BUILTIN_BOOTSTRAP, 500)) as typeof fetch;
    const snapshot = await loadBootstrap({
      fetchImpl,
      storage,
      timeoutMs: 200,
      builtin: deriveBuiltinBootstrap('https://radio.example.org'),
    });
    expect(snapshot.source).toBe('builtin');
    expect(snapshot.config.api_origin).toBe('https://radio.example.org');
  });

  it('times out a hanging fetch even when it ignores AbortSignal', async () => {
    const storage = memoryStorage();
    const fetchImpl = (() => new Promise<Response>(() => {})) as typeof fetch;
    const snapshot = await loadBootstrap({ fetchImpl, storage, timeoutMs: 25 });
    expect(snapshot.source).toBe('builtin');
  });
});

describe('version gate and legal links', () => {
  it('compares semantic versions', () => {
    expect(compareVersions('1.0.0', '1.0.0')).toBe(0);
    expect(compareVersions('2.0.0', '1.0.0')).toBeGreaterThan(0);
    expect(compareVersions('1.0.0', '1.2.0')).toBeLessThan(0);
    expect(requiresUpdate({ ...BUILTIN_BOOTSTRAP, min_supported_version: '1.0.0' })).toBe(false);
    expect(requiresUpdate({ ...BUILTIN_BOOTSTRAP, min_supported_version: '2.0.0' })).toBe(true);
  });

  it('turns same-origin legal URLs into SPA paths', () => {
    const config = { ...BUILTIN_BOOTSTRAP, legal: { ...BUILTIN_BOOTSTRAP.legal, privacy_url: `${window.location.origin}/privacy` } };
    expect(legalHref(config, 'privacy')).toBe('/privacy');
    expect(legalHref(BUILTIN_BOOTSTRAP, 'terms')).toBe('https://radio.lodejs.org/terms');
  });
});
