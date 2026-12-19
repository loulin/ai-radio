import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_api.dart';
import 'launch_json.dart';

const String launchFlagsCacheKey = 'ai_radio_launch_flags_v1';

/// A plain `{enabled: bool}` flag.
@immutable
class ToggleFlag {
  const ToggleFlag({required this.enabled});
  final bool enabled;

  factory ToggleFlag.fromJson(Object? raw, String field) {
    final Map<String, dynamic> map = launchJsonObject(raw, field);
    return ToggleFlag(enabled: launchJsonBool(map, 'enabled', path: field));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{'enabled': enabled};
}

@immutable
class TextSongRequestFlag {
  const TextSongRequestFlag({
    required this.enabled,
    required this.mode,
    required this.maxPerTokenPerDay,
  });

  final bool enabled;
  final String mode;
  final int maxPerTokenPerDay;

  factory TextSongRequestFlag.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(
      raw,
      'flags.text_song_request',
    );
    return TextSongRequestFlag(
      enabled: launchJsonBool(map, 'enabled', path: 'flags.text_song_request'),
      mode: launchJsonString(map, 'mode', path: 'flags.text_song_request'),
      maxPerTokenPerDay: launchJsonInt(
        map,
        'max_per_token_per_day',
        path: 'flags.text_song_request',
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'mode': mode,
    'max_per_token_per_day': maxPerTokenPerDay,
  };
}

@immutable
class LiveSongGenerationFlag {
  const LiveSongGenerationFlag({
    required this.enabled,
    required this.workerOnline,
    required this.maxGlobalPerDay,
    required this.maxQueueDepth,
    required this.maxPerTokenPerDay,
    required this.etaSec,
    required this.fallbackMode,
  });

  final bool enabled;
  final bool workerOnline;
  final int maxGlobalPerDay;
  final int maxQueueDepth;
  final int maxPerTokenPerDay;
  final int etaSec;
  final String fallbackMode;

  factory LiveSongGenerationFlag.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(
      raw,
      'flags.live_song_generation',
    );
    const String path = 'flags.live_song_generation';
    return LiveSongGenerationFlag(
      enabled: launchJsonBool(map, 'enabled', path: path),
      workerOnline: launchJsonBool(map, 'worker_online', path: path),
      maxGlobalPerDay: launchJsonInt(map, 'max_global_per_day', path: path),
      maxQueueDepth: launchJsonInt(map, 'max_queue_depth', path: path),
      maxPerTokenPerDay: launchJsonInt(
        map,
        'max_per_token_per_day',
        path: path,
      ),
      etaSec: launchJsonInt(map, 'eta_sec', path: path),
      fallbackMode: launchJsonString(map, 'fallback_mode', path: path),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'worker_online': workerOnline,
    'max_global_per_day': maxGlobalPerDay,
    'max_queue_depth': maxQueueDepth,
    'max_per_token_per_day': maxPerTokenPerDay,
    'eta_sec': etaSec,
    'fallback_mode': fallbackMode,
  };
}

@immutable
class VoiceCallInFlag {
  const VoiceCallInFlag({
    required this.enabled,
    required this.provider,
    required this.maxDurationSec,
    required this.maxGlobalPerDay,
    required this.maxConcurrent,
    required this.requireConsent,
  });

  final bool enabled;
  final String provider;
  final int maxDurationSec;
  final int maxGlobalPerDay;
  final int maxConcurrent;
  final bool requireConsent;

  factory VoiceCallInFlag.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(
      raw,
      'flags.voice_call_in',
    );
    const String path = 'flags.voice_call_in';
    return VoiceCallInFlag(
      enabled: launchJsonBool(map, 'enabled', path: path),
      provider: launchJsonString(map, 'provider', path: path),
      maxDurationSec: launchJsonInt(map, 'max_duration_sec', path: path),
      maxGlobalPerDay: launchJsonInt(map, 'max_global_per_day', path: path),
      maxConcurrent: launchJsonInt(map, 'max_concurrent', path: path),
      requireConsent: launchJsonBool(map, 'require_consent', path: path),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'provider': provider,
    'max_duration_sec': maxDurationSec,
    'max_global_per_day': maxGlobalPerDay,
    'max_concurrent': maxConcurrent,
    'require_consent': requireConsent,
  };
}

@immutable
class AiDjLiveVoiceFlag {
  const AiDjLiveVoiceFlag({
    required this.enabled,
    required this.provider,
    required this.fallback,
  });

  final bool enabled;
  final String provider;
  final String fallback;

  factory AiDjLiveVoiceFlag.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(
      raw,
      'flags.ai_dj_live_voice',
    );
    const String path = 'flags.ai_dj_live_voice';
    return AiDjLiveVoiceFlag(
      enabled: launchJsonBool(map, 'enabled', path: path),
      provider: launchJsonString(map, 'provider', path: path),
      fallback: launchJsonString(map, 'fallback', path: path),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'provider': provider,
    'fallback': fallback,
  };
}

@immutable
class BrowserWebgpuGenerationFlag {
  const BrowserWebgpuGenerationFlag({
    required this.enabled,
    required this.requiresExplicitConsent,
  });

  final bool enabled;
  final bool requiresExplicitConsent;

  factory BrowserWebgpuGenerationFlag.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(
      raw,
      'flags.browser_webgpu_generation',
    );
    const String path = 'flags.browser_webgpu_generation';
    return BrowserWebgpuGenerationFlag(
      enabled: launchJsonBool(map, 'enabled', path: path),
      requiresExplicitConsent: launchJsonBool(
        map,
        'requires_explicit_consent',
        path: path,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'requires_explicit_consent': requiresExplicitConsent,
  };
}

@immutable
class KillSwitch {
  const KillSwitch({
    required this.stopAllAiGeneration,
    required this.stopVoiceCallIn,
    required this.forceLibraryOnly,
  });

  final bool stopAllAiGeneration;
  final bool stopVoiceCallIn;
  final bool forceLibraryOnly;

  factory KillSwitch.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'kill_switch');
    return KillSwitch(
      stopAllAiGeneration: launchJsonBool(
        map,
        'stop_all_ai_generation',
        path: 'kill_switch',
      ),
      stopVoiceCallIn: launchJsonBool(
        map,
        'stop_voice_call_in',
        path: 'kill_switch',
      ),
      forceLibraryOnly: launchJsonBool(
        map,
        'force_library_only',
        path: 'kill_switch',
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'stop_all_ai_generation': stopAllAiGeneration,
    'stop_voice_call_in': stopVoiceCallIn,
    'force_library_only': forceLibraryOnly,
  };
}

/// Dynamic maintenance state delivered by `GET /v1/config`.
///
/// Optional during rollout: when absent the bootstrap value remains the
/// initial fallback for the gate.
@immutable
class LaunchMaintenance {
  const LaunchMaintenance({required this.enabled, required this.message});

  final bool enabled;
  final String message;

  factory LaunchMaintenance.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'maintenance');
    return LaunchMaintenance(
      enabled: launchJsonBool(map, 'enabled', path: 'maintenance'),
      message:
          launchJsonOptionalString(map, 'message', path: 'maintenance') ?? '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'message': message,
  };
}

/// Dynamic minimum/latest app versions delivered by `GET /v1/config`.
/// Optional during rollout; bootstrap values remain the initial fallback.
@immutable
class LaunchRelease {
  const LaunchRelease({
    required this.minSupportedVersion,
    required this.latestVersion,
    this.iosStoreUrl,
    this.androidStoreUrl,
  });

  final String minSupportedVersion;
  final String latestVersion;

  /// Optional absolute https store URLs. Empty / absent means the store link
  /// is not offered (no invented store ids).
  final String? iosStoreUrl;
  final String? androidStoreUrl;

  factory LaunchRelease.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'release');
    final String minSupported = launchJsonString(
      map,
      'min_supported_version',
      path: 'release',
    ).trim();
    final String latest = launchJsonString(
      map,
      'latest_version',
      path: 'release',
    ).trim();
    if (minSupported.isEmpty || latest.isEmpty) {
      throw const FormatException('release versions must not be empty');
    }
    return LaunchRelease(
      minSupportedVersion: minSupported,
      latestVersion: latest,
      iosStoreUrl: _optionalStoreUrl(map, 'ios_store_url'),
      androidStoreUrl: _optionalStoreUrl(map, 'android_store_url'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'min_supported_version': minSupportedVersion,
    'latest_version': latestVersion,
    if (iosStoreUrl != null) 'ios_store_url': iosStoreUrl,
    if (androidStoreUrl != null) 'android_store_url': androidStoreUrl,
  };
}

String? _optionalStoreUrl(Map<String, dynamic> map, String key) {
  final Object? raw = map[key];
  if (raw == null) return null;
  if (raw is! String) {
    throw FormatException('release.$key must be a string');
  }
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw FormatException('release.$key must be an absolute https URL');
  }
  return trimmed;
}

/// Validated feature-flag document returned by `GET /v1/config`.
@immutable
class LaunchFlags {
  const LaunchFlags({
    required this.schemaVersion,
    required this.flagsVersion,
    required this.ttlSec,
    required this.modelProvider,
    required this.radioPlayback,
    required this.textSongRequest,
    required this.liveSongGeneration,
    required this.voiceCallIn,
    required this.aiDjLiveVoice,
    required this.privateRoom,
    required this.browserWebgpuGeneration,
    required this.officialAceApi,
    required this.cloudLiveRelay,
    required this.paidSubscription,
    required this.reportButton,
    required this.libraryBrowse,
    required this.killSwitch,
    required this.serverTimeMs,
    this.maintenance,
    this.release,
  });

  final int schemaVersion;
  final int flagsVersion;
  final int ttlSec;
  final String modelProvider;
  final ToggleFlag radioPlayback;
  final TextSongRequestFlag textSongRequest;
  final LiveSongGenerationFlag liveSongGeneration;
  final VoiceCallInFlag voiceCallIn;
  final AiDjLiveVoiceFlag aiDjLiveVoice;
  final ToggleFlag privateRoom;
  final BrowserWebgpuGenerationFlag browserWebgpuGeneration;
  final ToggleFlag officialAceApi;
  final ToggleFlag cloudLiveRelay;
  final ToggleFlag paidSubscription;
  final ToggleFlag reportButton;
  final ToggleFlag libraryBrowse;
  final KillSwitch killSwitch;
  final int serverTimeMs;

  /// Dynamic gate overrides. Null means the field was absent (older server)
  /// and the bootstrap value applies.
  final LaunchMaintenance? maintenance;
  final LaunchRelease? release;

  /// Refresh cadence never runs faster than once a minute, even if a config
  /// response advertises a smaller TTL. Server TTLs above one minute are kept.
  int get effectiveTtlSec => ttlSec < 60 ? 60 : ttlSec;

  bool get textSongRequestAvailable => textSongRequest.enabled;
  bool get reportAvailable => reportButton.enabled;
  bool get libraryAvailable => libraryBrowse.enabled;
  bool get liveSongGenerationAvailable =>
      liveSongGeneration.enabled &&
      liveSongGeneration.workerOnline &&
      !killSwitch.stopAllAiGeneration &&
      !killSwitch.forceLibraryOnly;

  /// Safe defaults used before any config arrives, or when no valid cache
  /// exists and the network fetch fails. Every high-cost capability is off.
  factory LaunchFlags.safeDefault() {
    return const LaunchFlags(
      schemaVersion: 1,
      flagsVersion: 0,
      ttlSec: 60,
      modelProvider: 'ace_music_v1_flash',
      radioPlayback: ToggleFlag(enabled: true),
      textSongRequest: TextSongRequestFlag(
        enabled: true,
        mode: 'library_match',
        maxPerTokenPerDay: 5,
      ),
      liveSongGeneration: LiveSongGenerationFlag(
        enabled: false,
        workerOnline: false,
        maxGlobalPerDay: 20,
        maxQueueDepth: 3,
        maxPerTokenPerDay: 1,
        etaSec: 45,
        fallbackMode: 'library_match',
      ),
      voiceCallIn: VoiceCallInFlag(
        enabled: false,
        provider: 'moss_live_1_1',
        maxDurationSec: 60,
        maxGlobalPerDay: 10,
        maxConcurrent: 1,
        requireConsent: true,
      ),
      aiDjLiveVoice: AiDjLiveVoiceFlag(
        enabled: false,
        provider: 'moss_live_1_1',
        fallback: 'prerecorded_clips',
      ),
      privateRoom: ToggleFlag(enabled: false),
      browserWebgpuGeneration: BrowserWebgpuGenerationFlag(
        enabled: false,
        requiresExplicitConsent: true,
      ),
      officialAceApi: ToggleFlag(enabled: false),
      cloudLiveRelay: ToggleFlag(enabled: false),
      paidSubscription: ToggleFlag(enabled: false),
      reportButton: ToggleFlag(enabled: true),
      libraryBrowse: ToggleFlag(enabled: true),
      killSwitch: KillSwitch(
        stopAllAiGeneration: false,
        stopVoiceCallIn: false,
        forceLibraryOnly: false,
      ),
      serverTimeMs: 0,
    );
  }

  factory LaunchFlags.parse(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'config');
    final int schemaVersion = launchJsonInt(map, 'schema_version');
    if (schemaVersion != 1) {
      throw FormatException(
        'config.schema_version must be 1 (got $schemaVersion)',
      );
    }
    final Map<String, dynamic> flags = launchJsonRequiredObject(map, 'flags');
    final int ttlSec = launchJsonInt(map, 'ttl_sec');
    if (ttlSec <= 0) {
      throw const FormatException('config.ttl_sec must be greater than zero');
    }
    return LaunchFlags(
      schemaVersion: schemaVersion,
      flagsVersion: launchJsonInt(map, 'flags_version'),
      ttlSec: ttlSec,
      modelProvider: launchJsonString(map, 'model_provider'),
      radioPlayback: ToggleFlag.fromJson(
        flags['radio_playback'],
        'flags.radio_playback',
      ),
      textSongRequest: TextSongRequestFlag.fromJson(flags['text_song_request']),
      liveSongGeneration: LiveSongGenerationFlag.fromJson(
        flags['live_song_generation'],
      ),
      voiceCallIn: VoiceCallInFlag.fromJson(flags['voice_call_in']),
      aiDjLiveVoice: AiDjLiveVoiceFlag.fromJson(flags['ai_dj_live_voice']),
      privateRoom: ToggleFlag.fromJson(
        flags['private_room'],
        'flags.private_room',
      ),
      browserWebgpuGeneration: BrowserWebgpuGenerationFlag.fromJson(
        flags['browser_webgpu_generation'],
      ),
      officialAceApi: ToggleFlag.fromJson(
        flags['official_ace_api'],
        'flags.official_ace_api',
      ),
      cloudLiveRelay: ToggleFlag.fromJson(
        flags['cloud_live_relay'],
        'flags.cloud_live_relay',
      ),
      paidSubscription: ToggleFlag.fromJson(
        flags['paid_subscription'],
        'flags.paid_subscription',
      ),
      reportButton: ToggleFlag.fromJson(
        flags['report_button'],
        'flags.report_button',
      ),
      libraryBrowse: ToggleFlag.fromJson(
        flags['library_browse'],
        'flags.library_browse',
      ),
      killSwitch: KillSwitch.fromJson(map['kill_switch']),
      serverTimeMs: launchJsonOptionalInt(map, 'server_time_ms') ?? 0,
      maintenance: map['maintenance'] == null
          ? null
          : LaunchMaintenance.fromJson(map['maintenance']),
      release: map['release'] == null
          ? null
          : LaunchRelease.fromJson(map['release']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema_version': schemaVersion,
    'flags_version': flagsVersion,
    'ttl_sec': ttlSec,
    'model_provider': modelProvider,
    'flags': <String, dynamic>{
      'radio_playback': radioPlayback.toJson(),
      'text_song_request': textSongRequest.toJson(),
      'live_song_generation': liveSongGeneration.toJson(),
      'voice_call_in': voiceCallIn.toJson(),
      'ai_dj_live_voice': aiDjLiveVoice.toJson(),
      'private_room': privateRoom.toJson(),
      'browser_webgpu_generation': browserWebgpuGeneration.toJson(),
      'official_ace_api': officialAceApi.toJson(),
      'cloud_live_relay': cloudLiveRelay.toJson(),
      'paid_subscription': paidSubscription.toJson(),
      'report_button': reportButton.toJson(),
      'library_browse': libraryBrowse.toJson(),
    },
    'kill_switch': killSwitch.toJson(),
    'server_time_ms': serverTimeMs,
    if (maintenance != null) 'maintenance': maintenance!.toJson(),
    if (release != null) 'release': release!.toJson(),
  };
}

enum FlagsSource { network, cache, safeDefault }

/// Flags plus provenance and fetch time for TTL and diagnostics.
@immutable
class FlagsSnapshot {
  const FlagsSnapshot({
    required this.flags,
    required this.source,
    required this.fetchedAtMs,
    required this.stale,
    this.etag,
  });

  factory FlagsSnapshot.safeDefault() {
    return FlagsSnapshot(
      flags: LaunchFlags.safeDefault(),
      source: FlagsSource.safeDefault,
      fetchedAtMs: 0,
      stale: true,
    );
  }

  final LaunchFlags flags;
  final FlagsSource source;
  final int fetchedAtMs;
  final bool stale;

  /// Validator returned by `GET /v1/config` for conditional requests.
  final String? etag;

  bool get hasValidConfig => source != FlagsSource.safeDefault;

  bool isFreshAt(int nowMs) {
    if (source == FlagsSource.safeDefault || fetchedAtMs <= 0) return false;
    return nowMs - fetchedAtMs < flags.ttlSec * 1000;
  }
}

/// SharedPreferences cache for the last valid config.
class LaunchFlagsStore {
  const LaunchFlagsStore();

  static const String key = launchFlagsCacheKey;

  Future<FlagsSnapshot?> read() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      final Map<String, dynamic> map = launchJsonObject(
        jsonDecode(raw),
        'flags_cache',
      );
      final int fetchedAtMs = launchJsonInt(map, 'fetched_at_ms');
      final LaunchFlags flags = LaunchFlags.parse(map['config']);
      return FlagsSnapshot(
        flags: flags,
        source: FlagsSource.cache,
        fetchedAtMs: fetchedAtMs,
        stale: false,
        etag: launchJsonOptionalString(map, 'etag'),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> write(FlagsSnapshot snapshot) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode(<String, dynamic>{
          'fetched_at_ms': snapshot.fetchedAtMs,
          'config': snapshot.flags.toJson(),
          if (snapshot.etag != null) 'etag': snapshot.etag,
        }),
      );
    } catch (_) {
      // Disk cache is best-effort; the in-memory snapshot still applies.
    }
  }

  Future<void> clear() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(key);
    } catch (_) {
      // Ignore cache-clearing failures.
    }
  }
}

typedef LaunchConfigFetcher =
    Future<LaunchConfigResponse> Function({String? etag});

/// Cadence and retry policy for silent config revalidation.
@immutable
class LaunchFlagsSyncPolicy {
  LaunchFlagsSyncPolicy({
    this.minRefreshInterval = const Duration(seconds: 60),
    this.backoffSteps = const <Duration>[
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(seconds: 60),
    ],
    this.jitter = 0.2,
    Random? random,
  }) : _random = random ?? Random();

  final Duration minRefreshInterval;
  final List<Duration> backoffSteps;

  /// Fraction of the base delay randomly shaved off on retries.
  final double jitter;
  final Random _random;

  /// Server TTL is honored, but revalidation never runs faster than once a
  /// minute. A TTL above one minute is kept as-is.
  Duration refreshIntervalFor(LaunchFlags flags) {
    final Duration ttl = Duration(seconds: flags.ttlSec);
    return ttl > minRefreshInterval ? ttl : minRefreshInterval;
  }

  /// Exponential backoff 5s → 15s → 30s → 60s (capped) with jitter.
  Duration backoffFor(int failureCount) {
    final int index = failureCount <= 1 ? 0 : failureCount - 1;
    final Duration base = backoffSteps[index.clamp(0, backoffSteps.length - 1)];
    final double factor = 1 - jitter * _random.nextDouble();
    return Duration(microseconds: (base.inMicroseconds * factor).round());
  }
}

final launchFlagsSyncPolicyProvider = Provider<LaunchFlagsSyncPolicy>(
  (Ref ref) => LaunchFlagsSyncPolicy(),
);

/// Last-good-config repository with cache-first loading, conditional GETs and
/// in-flight de-duplication.
class LaunchFlagsRepository {
  LaunchFlagsRepository({
    required this.fetchConfig,
    LaunchFlagsStore? store,
    int Function()? now,
    this.timeout = const Duration(seconds: 5),
  }) : store = store ?? const LaunchFlagsStore(),
       _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LaunchConfigFetcher fetchConfig;
  final LaunchFlagsStore store;
  final Duration timeout;
  final int Function() _now;

  FlagsSnapshot? _memory;
  Future<FlagsSnapshot>? _inFlight;
  int _failureCount = 0;

  int get failureCount => _failureCount;
  bool get hasInFlight => _inFlight != null;

  /// Last good config from memory or disk, if any. Never touches the network.
  Future<FlagsSnapshot?> cached() async {
    final FlagsSnapshot? current = _memory;
    if (current != null) return _withFreshness(current);
    final FlagsSnapshot? stored = await store.read();
    if (stored == null) return null;
    _memory = stored;
    return _withFreshness(stored);
  }

  /// Cold start: a valid cache is returned immediately (any age) so the app
  /// can render and revalidate in the background. Only without a good cache
  /// do we wait for the network, or fall back to safe defaults on failure.
  Future<FlagsSnapshot> loadInitial() async {
    final FlagsSnapshot? cachedSnapshot = await cached();
    if (cachedSnapshot != null) return cachedSnapshot;
    try {
      return await refresh();
    } catch (_) {
      return FlagsSnapshot.safeDefault();
    }
  }

  /// One network revalidation, shared by concurrent callers. On failure the
  /// previous good snapshot stays in memory and the error is rethrown so the
  /// caller can schedule a jittered retry. A 304 keeps the cached config and
  /// only touches [FlagsSnapshot.fetchedAtMs].
  Future<FlagsSnapshot> refresh() {
    final Future<FlagsSnapshot>? existing = _inFlight;
    if (existing != null) return existing;
    final Future<FlagsSnapshot> request = _refreshOnce();
    _inFlight = request;
    request.whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    }).ignore();
    return request;
  }

  Future<FlagsSnapshot> _refreshOnce() async {
    final FlagsSnapshot? cachedSnapshot = _memory ?? await store.read();
    final String? etag = cachedSnapshot?.etag;
    try {
      final LaunchConfigResponse response = await fetchConfig(
        etag: etag,
      ).timeout(timeout);
      final int nowMs = _now();
      if (response.notModified) {
        if (cachedSnapshot == null) {
          throw const FormatException('config 304 without a cached snapshot');
        }
        final FlagsSnapshot snapshot = FlagsSnapshot(
          flags: cachedSnapshot.flags,
          source: FlagsSource.network,
          fetchedAtMs: nowMs,
          stale: false,
          etag: response.etag ?? cachedSnapshot.etag,
        );
        _memory = snapshot;
        await store.write(snapshot);
        _failureCount = 0;
        return snapshot;
      }
      final Map<String, dynamic>? json = response.json;
      if (json == null) {
        throw const FormatException('config response did not contain JSON');
      }
      final LaunchFlags flags = LaunchFlags.parse(json);
      final FlagsSnapshot snapshot = FlagsSnapshot(
        flags: flags,
        source: FlagsSource.network,
        fetchedAtMs: nowMs,
        stale: false,
        etag: response.etag,
      );
      _memory = snapshot;
      await store.write(snapshot);
      _failureCount = 0;
      return snapshot;
    } catch (_) {
      _failureCount++;
      rethrow;
    }
  }

  FlagsSnapshot _withFreshness(FlagsSnapshot snapshot) {
    final bool fresh = snapshot.isFreshAt(_now());
    return FlagsSnapshot(
      flags: snapshot.flags,
      source: snapshot.source,
      fetchedAtMs: snapshot.fetchedAtMs,
      stale: !fresh,
      etag: snapshot.etag,
    );
  }
}

final launchFlagsStoreProvider = Provider<LaunchFlagsStore>(
  (Ref ref) => const LaunchFlagsStore(),
);

final launchFlagsRepositoryProvider = FutureProvider<LaunchFlagsRepository>((
  Ref ref,
) async {
  final LaunchApi api = await ref.watch(launchApiProvider.future);
  return LaunchFlagsRepository(
    fetchConfig: api.fetchConfig,
    store: ref.watch(launchFlagsStoreProvider),
  );
});

/// Silent auto-syncing flags controller.
///
/// * Cold start: cached config is shown at once, then revalidated silently.
/// * Foreground: revalidates every max(ttl, 60s).
/// * Failures: keeps the last good config and retries with 5→15→30→60s
///   backoff + jitter. The UI never sees a loading state after the first
///   snapshot and never asks the user to sync.
/// * App resume: revalidates immediately. App pause: stops the timer.
class LaunchFlagsController extends AsyncNotifier<FlagsSnapshot> {
  Timer? _timer;
  bool _foreground = true;
  bool _disposed = false;
  int _failures = 0;
  Future<void>? _refreshing;

  @override
  Future<FlagsSnapshot> build() async {
    _disposed = false;
    _foreground = true;
    _timer?.cancel();
    _timer = null;
    _refreshing = null;
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _timer = null;
    });

    final LaunchFlagsRepository repository = await ref.watch(
      launchFlagsRepositoryProvider.future,
    );
    final FlagsSnapshot snapshot = await repository.loadInitial();
    if (_disposed) return snapshot;
    _failures = repository.failureCount;
    _scheduleNext(snapshot.flags, useBackoff: _failures > 0);
    if (snapshot.source == FlagsSource.cache && _foreground) {
      // Cold start: the cache is on screen; revalidate silently right after.
      Timer.run(() {
        if (!_disposed) unawaited(refreshNow());
      });
    }
    return snapshot;
  }

  /// Silently revalidates the config. Concurrent calls share one in-flight
  /// request and the previous snapshot stays visible throughout. Failures
  /// keep the last good config and schedule a jittered backoff retry.
  Future<void> refreshNow() {
    if (_disposed) return Future<void>.value();
    final Future<void>? existing = _refreshing;
    if (existing != null) return existing;
    final Future<void> request = _runRefresh();
    _refreshing = request;
    request.whenComplete(() {
      if (identical(_refreshing, request)) _refreshing = null;
    }).ignore();
    return request;
  }

  Future<void> _runRefresh() async {
    _timer?.cancel();
    _timer = null;
    try {
      final LaunchFlagsRepository repository = await ref.read(
        launchFlagsRepositoryProvider.future,
      );
      if (_disposed) return;
      final FlagsSnapshot snapshot = await repository.refresh();
      if (_disposed) return;
      _failures = 0;
      state = AsyncData<FlagsSnapshot>(snapshot);
      _scheduleNext(snapshot.flags);
    } catch (_) {
      if (_disposed) return;
      _failures++;
      final LaunchFlags fallbackFlags =
          state.value?.flags ?? LaunchFlags.safeDefault();
      _scheduleNext(fallbackFlags, useBackoff: true);
    }
  }

  void _scheduleNext(LaunchFlags flags, {bool useBackoff = false}) {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_foreground) return;
    final LaunchFlagsSyncPolicy policy = ref.read(
      launchFlagsSyncPolicyProvider,
    );
    final Duration delay = useBackoff
        ? policy.backoffFor(_failures)
        : policy.refreshIntervalFor(flags);
    _timer = Timer(delay, () {
      _timer = null;
      if (!_disposed) unawaited(refreshNow());
    });
  }

  /// Called when the app goes to the background: stop the periodic timer.
  void onAppPaused() {
    _foreground = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Called when the app returns to the foreground: refresh immediately.
  Future<void> onAppResumed() {
    if (_disposed) return Future<void>.value();
    _foreground = true;
    return refreshNow();
  }
}

final launchFlagsControllerProvider =
    AsyncNotifierProvider<LaunchFlagsController, FlagsSnapshot>(
      LaunchFlagsController.new,
    );

/// Current flags; safe defaults while loading or on error.
final launchFlagsProvider = Provider<LaunchFlags>((Ref ref) {
  final AsyncValue<FlagsSnapshot> async = ref.watch(
    launchFlagsControllerProvider,
  );
  return async.value?.flags ?? LaunchFlags.safeDefault();
});
