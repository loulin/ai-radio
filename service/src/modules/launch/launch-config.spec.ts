import {
  CONFIG_TTL_SEC,
  buildConfigResponse,
  computeConfigEtag,
  createDefaultRuntimeConfig,
  ifNoneMatchMatches,
  isValidSemver,
  mergeRuntimeConfig,
  parseStoredRuntimeConfig,
  resolveReleaseConfig,
  resolveModelProvider,
  runtimeConfigsEqual,
  validateConfigUpdate,
} from './launch-config';

describe('launch runtime config', () => {
  it('provides safe defaults: expensive flags off, zero-cost playback/library on', () => {
    const cfg = createDefaultRuntimeConfig();
    expect(cfg.flags.radio_playback.enabled).toBe(true);
    expect(cfg.flags.text_song_request).toEqual({
      enabled: true,
      mode: 'library_match',
    });
    expect(cfg.flags.library_browse.enabled).toBe(true);
    expect(cfg.flags.report_button.enabled).toBe(true);
    expect(cfg.flags.live_song_generation).toEqual({
      enabled: false,
      worker_online: false,
      max_global_per_day: 20,
      max_queue_depth: 3,
      max_per_token_per_day: 1,
      eta_sec: 45,
      fallback_mode: 'library_match',
    });
    expect(cfg.flags.voice_call_in.enabled).toBe(false);
    expect(cfg.flags.voice_call_in.provider).toBe('moss_live_1_1');
    expect(cfg.flags.ai_dj_live_voice.enabled).toBe(false);
    expect(cfg.flags.private_room.enabled).toBe(false);
    expect(cfg.flags.browser_webgpu_generation.enabled).toBe(false);
    expect(cfg.flags.official_ace_api.enabled).toBe(false);
    expect(cfg.flags.cloud_live_relay.enabled).toBe(false);
    expect(cfg.flags.paid_subscription.enabled).toBe(false);
    expect(cfg.kill_switch).toEqual({
      stop_all_ai_generation: false,
      stop_voice_call_in: false,
      force_library_only: false,
    });
    expect(cfg.maintenance).toEqual({ enabled: false, message: '' });
    expect(cfg.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
  });

  it('deep-merges partial updates without mutating defaults', () => {
    const defaults = createDefaultRuntimeConfig();
    const merged = mergeRuntimeConfig(defaults, {
      flags: { live_song_generation: { enabled: true, max_global_per_day: 2 } },
      kill_switch: { force_library_only: true },
      maintenance: { enabled: true, message: 'Back soon' },
      release: {
        min_supported_version: '1.2.0',
        latest_version: '1.4.0',
        ios_store_url: 'https://apps.apple.com/app/id1234567890',
        android_store_url: 'https://play.google.com/store/apps/details?id=org.example.radio',
      },
    });
    expect(merged.flags.live_song_generation.enabled).toBe(true);
    expect(merged.flags.live_song_generation.max_global_per_day).toBe(2);
    expect(merged.flags.live_song_generation.max_queue_depth).toBe(3);
    expect(merged.kill_switch.force_library_only).toBe(true);
    expect(merged.kill_switch.stop_all_ai_generation).toBe(false);
    expect(merged.maintenance).toEqual({ enabled: true, message: 'Back soon' });
    expect(merged.release).toEqual({
      min_supported_version: '1.2.0',
      latest_version: '1.4.0',
      ios_store_url: 'https://apps.apple.com/app/id1234567890',
      android_store_url: 'https://play.google.com/store/apps/details?id=org.example.radio',
    });
    expect(defaults.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
    expect(defaults.maintenance.enabled).toBe(false);
    expect(defaults.flags.live_song_generation.enabled).toBe(false);
    expect(defaults.kill_switch.force_library_only).toBe(false);
  });

  it('validates updates and ignores external worker_online writes', () => {
    const ok = validateConfigUpdate({
      flags: {
        live_song_generation: { enabled: true, worker_online: true, max_queue_depth: 5 },
        radio_playback: { enabled: false },
      },
      kill_switch: { stop_all_ai_generation: true },
      maintenance: { enabled: true, message: 'Scheduled maintenance' },
      release: { min_supported_version: '1.1.0', latest_version: '1.3.0' },
      expected_flags_version: 3,
    });
    expect(ok.ok).toBe(true);
    if (ok.ok) {
      expect(ok.value.flags?.live_song_generation).toEqual({ enabled: true, max_queue_depth: 5 });
      expect(ok.value.maintenance).toEqual({ enabled: true, message: 'Scheduled maintenance' });
      expect(ok.value.release).toEqual({ min_supported_version: '1.1.0', latest_version: '1.3.0' });
      expect(ok.value.expected_flags_version).toBe(3);
    }
    expect(validateConfigUpdate({ flags: { unknown_flag: { enabled: true } } }).ok).toBe(false);
    expect(validateConfigUpdate({ maintenence: { enabled: true } }).ok).toBe(false);
    expect(validateConfigUpdate({ maintenance: { enabled: true, typo: 1 } }).ok).toBe(false);
    expect(validateConfigUpdate({ flags: { radio_playback: { enabled: 'yes' } } }).ok).toBe(false);
    expect(validateConfigUpdate({ flags: { voice_call_in: { provider: 'gemini_duplex_live' } } }).ok).toBe(false);
    expect(validateConfigUpdate({ flags: { text_song_request: { max_per_token_per_day: 5 } } }).ok).toBe(false);
    expect(validateConfigUpdate({ kill_switch: { nope: true } }).ok).toBe(false);
    expect(validateConfigUpdate({ expected_flags_version: 0 }).ok).toBe(false);
    expect(validateConfigUpdate({ release: { min_supported_version: '1.2', latest_version: '2.0.0' } }).ok).toBe(false);
    expect(validateConfigUpdate({ release: { latest_version: 'v2.0.0' } }).ok).toBe(false);
    expect(validateConfigUpdate({ release: { unknown: '1.0.0' } }).ok).toBe(false);
    expect(validateConfigUpdate({ release: '1.0.0' }).ok).toBe(false);
    expect(validateConfigUpdate(null).ok).toBe(false);
  });

  it('detects no-op runtime config patches without changing equality semantics', () => {
    const base = createDefaultRuntimeConfig();
    expect(runtimeConfigsEqual(base, createDefaultRuntimeConfig())).toBe(true);
    const same = mergeRuntimeConfig(base, { flags: { radio_playback: { enabled: true } } });
    expect(runtimeConfigsEqual(base, same)).toBe(true);
    const changed = mergeRuntimeConfig(base, { maintenance: { enabled: true } });
    expect(runtimeConfigsEqual(base, changed)).toBe(false);
  });

  it('drops the retired text-request token quota from legacy stored configs without losing other settings', () => {
    const legacy = {
      flags: {
        radio_playback: { enabled: false },
        text_song_request: {
          enabled: false,
          mode: 'library_match',
          max_per_token_per_day: 5,
        },
      },
      maintenance: { enabled: true, message: 'Legacy config preserved' },
    };
    const parsed = parseStoredRuntimeConfig(legacy);
    expect(parsed.flags.text_song_request).toEqual({ enabled: false, mode: 'library_match' });
    expect(parsed.flags.radio_playback.enabled).toBe(false);
    expect(parsed.maintenance).toEqual({ enabled: true, message: 'Legacy config preserved' });
    expect(parsed.flags.text_song_request).not.toHaveProperty('max_per_token_per_day');
    const response = buildConfigResponse({
      runtime: parsed,
      flagsVersion: 7,
      workerOnline: false,
      modelProvider: 'ace_music_v1_flash',
      nowMs: 1,
    });
    expect(response.flags.text_song_request).toEqual({ enabled: false, mode: 'library_match' });
    expect(response.flags.text_song_request).not.toHaveProperty('max_per_token_per_day');
  });

  it('validates optional app store URLs (empty or absolute https only)', () => {
    const ok = validateConfigUpdate({
      release: {
        ios_store_url: '',
        android_store_url: 'https://play.google.com/store/apps/details?id=org.example.radio',
      },
    });
    expect(ok.ok).toBe(true);
    if (ok.ok) {
      expect(ok.value.release).toEqual({
        ios_store_url: '',
        android_store_url: 'https://play.google.com/store/apps/details?id=org.example.radio',
      });
    }
    for (const bad of [
      'http://apps.apple.com/app/id123',
      'apps.apple.com/app/id123',
      '/app/id123',
      'javascript:alert(1)',
      'https://',
      ' https://apps.apple.com/app/id123 ',
      'https://apps.apple.com/app/id 123',
      123,
      null,
    ]) {
      expect(validateConfigUpdate({ release: { ios_store_url: bad } }).ok).toBe(false);
      expect(validateConfigUpdate({ release: { android_store_url: bad } }).ok).toBe(false);
    }
    expect(validateConfigUpdate({ release: { ios_store_url: 'https://apps.apple.com/app/id123' } }).ok).toBe(true);
  });

  it('parses stored config defensively and falls back to defaults', () => {
    expect(parseStoredRuntimeConfig(null)).toEqual(createDefaultRuntimeConfig());
    expect(parseStoredRuntimeConfig({ flags: { radio_playback: { enabled: 'invalid' } } })).toEqual(
      createDefaultRuntimeConfig(),
    );
    const parsed = parseStoredRuntimeConfig({
      flags: { live_song_generation: { enabled: true, worker_online: true }, private_room: { enabled: true } },
      kill_switch: { stop_voice_call_in: true },
    });
    expect(parsed.flags.live_song_generation.enabled).toBe(true);
    expect(parsed.flags.live_song_generation.worker_online).toBe(false);
    expect(parsed.flags.private_room.enabled).toBe(true);
    expect(parsed.kill_switch.stop_voice_call_in).toBe(true);
    expect(parsed.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
    const parsedRelease = parseStoredRuntimeConfig({
      release: { min_supported_version: '1.5.0', latest_version: '2.1.0' },
    });
    expect(parsedRelease.release).toEqual({
      min_supported_version: '1.5.0',
      latest_version: '2.1.0',
      ios_store_url: '',
      android_store_url: '',
    });
    const parsedStoredStoreLinks = parseStoredRuntimeConfig({
      release: {
        min_supported_version: '1.5.0',
        latest_version: '2.1.0',
        ios_store_url: 'https://apps.apple.com/app/id123',
        android_store_url: '',
      },
    });
    expect(parsedStoredStoreLinks.release).toEqual({
      min_supported_version: '1.5.0',
      latest_version: '2.1.0',
      ios_store_url: 'https://apps.apple.com/app/id123',
      android_store_url: '',
    });
    const parsedBadRelease = parseStoredRuntimeConfig({
      release: { min_supported_version: 'not-semver', latest_version: '2.1.0' },
    });
    expect(parsedBadRelease.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
    const parsedBadStore = parseStoredRuntimeConfig({
      release: { ios_store_url: 'http://insecure.example/app' },
    });
    expect(parsedBadStore.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
  });

  it('builds the GET /v1/config response with live worker_online override', () => {
    const runtime = createDefaultRuntimeConfig();
    runtime.flags.live_song_generation.enabled = true;
    const response = buildConfigResponse({
      runtime,
      flagsVersion: 4,
      workerOnline: true,
      modelProvider: 'ace_music_v1_flash',
      nowMs: 1766113902000,
    });
    expect(response.schema_version).toBe(1);
    expect(response.ttl_sec).toBe(CONFIG_TTL_SEC);
    expect(response.flags_version).toBe(4);
    expect(response.model_provider).toBe('ace_music_v1_flash');
    expect(response.flags.live_song_generation.worker_online).toBe(true);
    expect(response.maintenance).toEqual({ enabled: false, message: '' });
    expect(response.release).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
    expect(response.server_time_ms).toBe(1766113902000);
    expect(response.ttl_sec).toBe(60);
    // Building the response must not mutate the caller's runtime snapshot.
    expect(runtime.flags.live_song_generation.worker_online).toBe(false);
  });

  it('resolves release thresholds from PUBLIC_* env with semver validation', () => {
    expect(resolveReleaseConfig({})).toEqual({
      min_supported_version: '1.0.0',
      latest_version: '1.0.0',
      ios_store_url: '',
      android_store_url: '',
    });
    expect(
      resolveReleaseConfig({
        PUBLIC_MIN_SUPPORTED_VERSION: ' 1.4.2 ',
        PUBLIC_LATEST_VERSION: '2.0.0-rc.1+build.7',
        PUBLIC_IOS_STORE_URL: ' https://apps.apple.com/app/id123 ',
        PUBLIC_ANDROID_STORE_URL: 'https://play.google.com/store/apps/details?id=org.example.radio',
      }),
    ).toEqual({
      min_supported_version: '1.4.2',
      latest_version: '2.0.0-rc.1+build.7',
      ios_store_url: 'https://apps.apple.com/app/id123',
      android_store_url: 'https://play.google.com/store/apps/details?id=org.example.radio',
    });
    expect(
      resolveReleaseConfig({ PUBLIC_IOS_STORE_URL: '', PUBLIC_ANDROID_STORE_URL: '   ' }),
    ).toMatchObject({ ios_store_url: '', android_store_url: '' });
    expect(() => resolveReleaseConfig({ PUBLIC_IOS_STORE_URL: 'http://insecure.example/app' })).toThrow(
      /PUBLIC_IOS_STORE_URL/,
    );
    expect(() => resolveReleaseConfig({ PUBLIC_ANDROID_STORE_URL: 'not a url' })).toThrow(
      /PUBLIC_ANDROID_STORE_URL/,
    );
    expect(() => resolveReleaseConfig({ PUBLIC_MIN_SUPPORTED_VERSION: '1.2' })).toThrow(
      /PUBLIC_MIN_SUPPORTED_VERSION/,
    );
    expect(() => resolveReleaseConfig({ PUBLIC_LATEST_VERSION: 'latest' })).toThrow(
      /PUBLIC_LATEST_VERSION/,
    );
    expect(isValidSemver('1.0.0')).toBe(true);
    expect(isValidSemver('01.0.0')).toBe(false);
    expect(isValidSemver('1.0.0\n')).toBe(false);
  });

  it('derives a deterministic ETag from flags_version + runtime config, excluding server_time_ms', () => {
    const runtime = createDefaultRuntimeConfig();
    runtime.flags.text_song_request.enabled = false;
    const base = buildConfigResponse({
      runtime,
      flagsVersion: 7,
      workerOnline: false,
      modelProvider: 'ace_music_v1_flash',
      nowMs: 1000,
    });
    const later = buildConfigResponse({
      runtime,
      flagsVersion: 7,
      workerOnline: false,
      modelProvider: 'ace_music_v1_flash',
      nowMs: 9999,
    });
    const etag = computeConfigEtag(base);
    expect(etag).toMatch(/^"cfg-[0-9a-f]{32}"$/);
    expect(computeConfigEtag(later)).toBe(etag);

    expect(computeConfigEtag({ ...base, flags_version: 8 })).not.toBe(etag);
    expect(
      computeConfigEtag({
        ...base,
        release: { ...base.release, min_supported_version: '1.1.0' },
      }),
    ).not.toBe(etag);
    expect(
      computeConfigEtag({
        ...base,
        release: { ...base.release, ios_store_url: 'https://apps.apple.com/app/id123' },
      }),
    ).not.toBe(etag);
    expect(computeConfigEtag({ ...base, maintenance: { enabled: true, message: 'Back soon' } })).not.toBe(etag);
    expect(
      computeConfigEtag({
        ...base,
        flags: { ...base.flags, radio_playback: { enabled: false } },
      }),
    ).not.toBe(etag);
    expect(
      computeConfigEtag({
        ...base,
        flags: {
          ...base.flags,
          live_song_generation: { ...base.flags.live_song_generation, worker_online: true },
        },
      }),
    ).not.toBe(etag);
    // Key insertion order does not change the ETag.
    const reordered = Object.fromEntries(Object.entries(base.flags).reverse());
    expect(computeConfigEtag({ ...base, flags: reordered as typeof base.flags })).toBe(etag);
  });

  it('matches If-None-Match lists and weak validators for conditional GET', () => {
    const etag = '"cfg-abc"';
    expect(ifNoneMatchMatches(undefined, etag)).toBe(false);
    expect(ifNoneMatchMatches('', etag)).toBe(false);
    expect(ifNoneMatchMatches('"cfg-other"', etag)).toBe(false);
    expect(ifNoneMatchMatches(etag, etag)).toBe(true);
    expect(ifNoneMatchMatches('W/"cfg-abc"', etag)).toBe(true);
    expect(ifNoneMatchMatches('"first", W/"cfg-abc", "last"', etag)).toBe(true);
    expect(ifNoneMatchMatches(['"first"', '"cfg-abc"'], etag)).toBe(true);
    expect(ifNoneMatchMatches('*', etag)).toBe(true);
  });

  it('resolves model provider from env with validation', () => {
    expect(resolveModelProvider(undefined)).toBe('ace_music_v1_flash');
    expect(resolveModelProvider('acestep_v15_xl_turbo')).toBe('acestep_v15_xl_turbo');
    expect(() => resolveModelProvider('gemini')).toThrow(/AI_RADIO_MUSIC_MODEL_PROVIDER/);
  });
});
