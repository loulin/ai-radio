import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'launch_json.dart';

/// Version of the lean-launch client. Compared against bootstrap's
/// min_supported_version / latest_version to gate the update screen.
const String launchAppVersion = '1.0.0';
const String launchDefaultSupportEmail = 'radio-support@lodejs.org';
const String launchBootstrapCacheKey = 'ai_radio_launch_bootstrap_v1';
const Duration launchBootstrapTimeout = Duration(seconds: 6);
const Duration launchBootstrapRefreshCooldown = Duration(minutes: 5);

const String _bootstrapUrlEnv = 'AI_RADIO_BOOTSTRAP_URL';
const String _apiOriginEnv = 'AI_RADIO_API_ORIGIN';
const String _cdnOriginEnv = 'AI_RADIO_CDN_ORIGIN';
const String _webOriginEnv = 'AI_RADIO_WEB_ORIGIN';

const String _compiledBootstrapUrl = String.fromEnvironment(_bootstrapUrlEnv);
const String _compiledApiOrigin = String.fromEnvironment(_apiOriginEnv);
const String _compiledCdnOrigin = String.fromEnvironment(_cdnOriginEnv);
const String _compiledWebOrigin = String.fromEnvironment(_webOriginEnv);

/// Compile-time launch endpoints with safe debug/release defaults.
///
/// Debug builds (and tests) target the local stack on 127.0.0.1:
/// bootstrap on :3320, API and CDN on :3300, web on :3320. Release builds
/// default to the production HTTPS origins. Each value can be overridden with
/// `--dart-define` (`AI_RADIO_BOOTSTRAP_URL`, `AI_RADIO_API_ORIGIN`,
/// `AI_RADIO_CDN_ORIGIN`, `AI_RADIO_WEB_ORIGIN`).
@immutable
class LaunchEnvironment {
  const LaunchEnvironment({
    required this.bootstrapUrl,
    required this.apiOrigin,
    required this.cdnOrigin,
    required this.webOrigin,
    required this.isRelease,
  });

  static const String debugBootstrapUrl = 'http://127.0.0.1:3320/bootstrap.json';
  static const String debugApiOrigin = 'http://127.0.0.1:3300';
  static const String debugCdnOrigin = 'http://127.0.0.1:3300';
  static const String debugWebOrigin = 'http://127.0.0.1:3320';

  static const String releaseBootstrapUrl =
      'https://radio.lodejs.org/bootstrap.json';
  static const String releaseApiOrigin = 'https://radio-api.lodejs.org';
  static const String releaseCdnOrigin = 'https://radio-cdn.lodejs.org';
  static const String releaseWebOrigin = 'https://radio.lodejs.org';

  final Uri bootstrapUrl;
  final Uri apiOrigin;
  final Uri cdnOrigin;
  final Uri webOrigin;
  final bool isRelease;

  factory LaunchEnvironment.fromEnvironment({
    Map<String, String>? environment,
    bool? isRelease,
  }) {
    final bool release = isRelease ?? kReleaseMode;
    String read(String key, String compiled) {
      if (environment == null) return compiled.trim();
      return (environment[key] ?? '').trim();
    }

    final String rawBootstrap = read(_bootstrapUrlEnv, _compiledBootstrapUrl);
    final String rawApi = read(_apiOriginEnv, _compiledApiOrigin);
    final String rawCdn = read(_cdnOriginEnv, _compiledCdnOrigin);
    final String rawWeb = read(_webOriginEnv, _compiledWebOrigin);

    return LaunchEnvironment(
      bootstrapUrl: _parseHttpUri(
        rawBootstrap.isEmpty
            ? (release ? releaseBootstrapUrl : debugBootstrapUrl)
            : rawBootstrap,
        _bootstrapUrlEnv,
        requireHttps: release,
      ),
      apiOrigin: _parseHttpUri(
        rawApi.isEmpty ? (release ? releaseApiOrigin : debugApiOrigin) : rawApi,
        _apiOriginEnv,
        requireHttps: release,
        origin: true,
      ),
      cdnOrigin: _parseHttpUri(
        rawCdn.isEmpty ? (release ? releaseCdnOrigin : debugCdnOrigin) : rawCdn,
        _cdnOriginEnv,
        requireHttps: release,
        origin: true,
      ),
      webOrigin: _parseHttpUri(
        rawWeb.isEmpty ? (release ? releaseWebOrigin : debugWebOrigin) : rawWeb,
        _webOriginEnv,
        requireHttps: release,
        origin: true,
      ),
      isRelease: release,
    );
  }
}

/// Validated public bootstrap document (`bootstrap.json`).
@immutable
class LaunchBootstrap {
  const LaunchBootstrap({
    required this.schemaVersion,
    required this.apiOrigin,
    required this.cdnOrigin,
    required this.webOrigin,
    required this.privacyPolicyUrl,
    required this.termsOfUseUrl,
    required this.supportEmail,
    required this.minSupportedVersion,
    required this.latestVersion,
    required this.maintenanceEnabled,
    required this.maintenanceMessage,
    required this.fallbackPlaylistUrl,
    required this.updatedAtMs,
  });

  final int schemaVersion;
  final Uri apiOrigin;
  final Uri cdnOrigin;
  final Uri webOrigin;
  final Uri privacyPolicyUrl;
  final Uri termsOfUseUrl;
  final String supportEmail;
  final String minSupportedVersion;
  final String latestVersion;
  final bool maintenanceEnabled;
  final String maintenanceMessage;
  final Uri fallbackPlaylistUrl;
  final int updatedAtMs;

  /// True when the installed client is older than the server minimum.
  bool get requiresUpdate =>
      compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0;

  /// Resolves a CDN-relative media path (for example `/tracks/uuid.m4a`).
  Uri cdnUrlFor(String path) => joinLaunchUrl(cdnOrigin, path);

  /// True when all server origins and fallback manifest endpoints match.
  bool hasSameOriginsAs(LaunchBootstrap other) =>
      apiOrigin == other.apiOrigin &&
      cdnOrigin == other.cdnOrigin &&
      webOrigin == other.webOrigin &&
      fallbackPlaylistUrl == other.fallbackPlaylistUrl;

  factory LaunchBootstrap.parse(Object? raw, {bool requireHttps = false}) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'bootstrap');
    final int schemaVersion = launchJsonInt(map, 'schema_version');
    if (schemaVersion != 1) {
      throw FormatException(
        'bootstrap.schema_version must be 1 (got $schemaVersion)',
      );
    }
    final Map<String, dynamic> legal = launchJsonRequiredObject(map, 'legal');
    final Map<String, dynamic> maintenance = launchJsonRequiredObject(
      map,
      'maintenance',
    );

    final Uri apiOrigin = _parseHttpUri(
      launchJsonString(map, 'api_origin'),
      'bootstrap.api_origin',
      requireHttps: requireHttps,
      origin: true,
    );
    final Uri cdnOrigin = _parseHttpUri(
      launchJsonString(map, 'cdn_origin'),
      'bootstrap.cdn_origin',
      requireHttps: requireHttps,
      origin: true,
    );
    final Uri webOrigin = _parseHttpUri(
      launchJsonString(map, 'web_origin'),
      'bootstrap.web_origin',
      requireHttps: requireHttps,
      origin: true,
    );
    final Uri privacyPolicyUrl = _parseHttpUri(
      launchJsonString(legal, 'privacy_url', path: 'legal'),
      'bootstrap.legal.privacy_url',
      requireHttps: requireHttps,
    );
    final Uri termsOfUseUrl = _parseHttpUri(
      launchJsonString(legal, 'terms_url', path: 'legal'),
      'bootstrap.legal.terms_url',
      requireHttps: requireHttps,
    );
    final Uri fallbackPlaylistUrl = _parseHttpUri(
      launchJsonString(map, 'fallback_playlist_url'),
      'bootstrap.fallback_playlist_url',
      requireHttps: requireHttps,
    );

    final String supportEmail = launchJsonString(
      legal,
      'support_email',
      path: 'legal',
    ).trim();
    if (!_emailPattern.hasMatch(supportEmail)) {
      throw const FormatException('bootstrap.legal.support_email is invalid');
    }

    final String minVersion = _parseVersionString(
      launchJsonString(map, 'min_supported_version'),
      'bootstrap.min_supported_version',
    );
    final String latestVersion = _parseVersionString(
      launchJsonString(map, 'latest_version'),
      'bootstrap.latest_version',
    );

    return LaunchBootstrap(
      schemaVersion: schemaVersion,
      apiOrigin: apiOrigin,
      cdnOrigin: cdnOrigin,
      webOrigin: webOrigin,
      privacyPolicyUrl: privacyPolicyUrl,
      termsOfUseUrl: termsOfUseUrl,
      supportEmail: supportEmail,
      minSupportedVersion: minVersion,
      latestVersion: latestVersion,
      maintenanceEnabled: launchJsonBool(maintenance, 'enabled', path: 'maintenance'),
      maintenanceMessage: launchJsonString(
        maintenance,
        'message',
        path: 'maintenance',
      ),
      fallbackPlaylistUrl: fallbackPlaylistUrl,
      updatedAtMs: launchJsonTimestampMs(map, 'updated_at'),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'schema_version': schemaVersion,
      'api_origin': apiOrigin.toString(),
      'cdn_origin': cdnOrigin.toString(),
      'web_origin': webOrigin.toString(),
      'legal': <String, dynamic>{
        'privacy_url': privacyPolicyUrl.toString(),
        'terms_url': termsOfUseUrl.toString(),
        'support_email': supportEmail,
      },
      'min_supported_version': minSupportedVersion,
      'latest_version': latestVersion,
      'maintenance': <String, dynamic>{
        'enabled': maintenanceEnabled,
        'message': maintenanceMessage,
      },
      'fallback_playlist_url': fallbackPlaylistUrl.toString(),
      'updated_at': DateTime.fromMillisecondsSinceEpoch(
        updatedAtMs,
        isUtc: true,
      ).toIso8601String(),
    };
  }
}

final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
final RegExp _versionPattern = RegExp(
  r'^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$',
);

String _parseVersionString(String raw, String field) {
  final String value = raw.trim();
  if (!_versionPattern.hasMatch(value)) {
    throw FormatException('$field must be a semantic version');
  }
  return value;
}

final RegExp _semverParts = RegExp(r'^(\d+)\.(\d+)\.(\d+)');

/// Compares dotted numeric versions; pre-release/build suffixes are ignored
/// for the gating decision. Returns negative when [a] < [b].
int compareLaunchVersions(String a, String b) {
  final RegExpMatch? ma = _semverParts.firstMatch(a.trim());
  final RegExpMatch? mb = _semverParts.firstMatch(b.trim());
  if (ma == null || mb == null) {
    throw FormatException('Invalid version comparison: "$a" vs "$b"');
  }
  for (int i = 1; i <= 3; i++) {
    final int va = int.parse(ma.group(i)!);
    final int vb = int.parse(mb.group(i)!);
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

/// Joins an origin with an absolute path, preserving any origin base path.
Uri joinLaunchUrl(Uri origin, String path) {
  final String normalizedPath = path.startsWith('/') ? path : '/$path';
  final String basePath = origin.path == '/' ? '' : origin.path;
  return origin.replace(path: '$basePath$normalizedPath', query: null, fragment: null);
}

Uri _parseHttpUri(
  String raw,
  String field, {
  required bool requireHttps,
  bool origin = false,
}) {
  final String trimmed = raw.trim();
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null) {
    throw FormatException('$field is not a valid URL: "$raw"');
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw FormatException('$field must use http or https: "$raw"');
  }
  if (requireHttps && uri.scheme != 'https') {
    throw FormatException('$field must use https in release builds');
  }
  if (uri.host.isEmpty) {
    throw FormatException('$field must include a host');
  }
  if (uri.userInfo.isNotEmpty) {
    throw FormatException('$field must not contain credentials');
  }
  if (origin) {
    if (uri.hasQuery || uri.hasFragment) {
      throw FormatException('$field must be an origin without query or fragment');
    }
    if (uri.path.isNotEmpty && uri.path != '/') {
      throw FormatException('$field must be an origin without a path');
    }
    return uri.replace(path: '');
  }
  if (uri.hasFragment) {
    throw FormatException('$field must not contain a fragment');
  }
  return uri;
}

/// Built-in fallback document with the same shape as `bootstrap.json`.
/// Uses the environment's origins so a first launch on a local debug stack
/// can still reach the API even when bootstrap.json is temporarily down.
LaunchBootstrap builtinFallbackBootstrap(LaunchEnvironment environment) {
  return LaunchBootstrap(
    schemaVersion: 1,
    apiOrigin: environment.apiOrigin,
    cdnOrigin: environment.cdnOrigin,
    webOrigin: environment.webOrigin,
    privacyPolicyUrl: joinLaunchUrl(environment.webOrigin, '/privacy'),
    termsOfUseUrl: joinLaunchUrl(environment.webOrigin, '/terms'),
    supportEmail: launchDefaultSupportEmail,
    minSupportedVersion: launchAppVersion,
    latestVersion: launchAppVersion,
    maintenanceEnabled: false,
    maintenanceMessage: '',
    fallbackPlaylistUrl: joinLaunchUrl(
      environment.cdnOrigin,
      '/manifests/fallback.json',
    ),
    updatedAtMs: 0,
  );
}

enum BootstrapSource { network, cache, fallback }

/// Result of resolving startup configuration, with provenance for diagnostics.
@immutable
class BootstrapResolution {
  const BootstrapResolution({required this.bootstrap, required this.source});

  final LaunchBootstrap bootstrap;
  final BootstrapSource source;
}

/// Network port for fetching the bootstrap document.
abstract interface class BootstrapFetcher {
  Future<Map<String, dynamic>> fetch(Uri bootstrapUrl);
}

class HttpBootstrapFetcher implements BootstrapFetcher {
  HttpBootstrapFetcher({this.timeout = launchBootstrapTimeout});

  final Duration timeout;

  @override
  Future<Map<String, dynamic>> fetch(Uri bootstrapUrl) async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      return await _fetch(client, bootstrapUrl).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _fetch(HttpClient client, Uri url) async {
    final HttpClientRequest request = await client.getUrl(url);
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final HttpClientResponse response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Bootstrap request failed with HTTP ${response.statusCode}',
        uri: url,
      );
    }
    final String body = await response.transform(utf8.decoder).join();
    final Object? decoded = jsonDecode(body);
    return launchJsonObject(decoded, 'bootstrap');
  }
}

/// SharedPreferences-backed cache of the last valid bootstrap document.
class LaunchBootstrapStore {
  LaunchBootstrapStore({this.requireHttps = false});

  static const String key = launchBootstrapCacheKey;
  final bool requireHttps;

  Future<LaunchBootstrap?> read() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      return LaunchBootstrap.parse(jsonDecode(raw), requireHttps: requireHttps);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(LaunchBootstrap bootstrap) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(bootstrap.toJson()));
    } catch (_) {
      // Cache persistence is best-effort; playback still works in memory.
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

/// Network-first bootstrap resolver with cache and built-in fallback.
class LaunchBootstrapRepository {
  LaunchBootstrapRepository({
    required this.environment,
    required this.fetcher,
    LaunchBootstrapStore? store,
    this.timeout = launchBootstrapTimeout,
  }) : store =
           store ?? LaunchBootstrapStore(requireHttps: environment.isRelease);

  final LaunchEnvironment environment;
  final BootstrapFetcher fetcher;
  final LaunchBootstrapStore store;
  final Duration timeout;

  Future<BootstrapResolution> load() async {
    try {
      final Map<String, dynamic> raw = await fetcher
          .fetch(environment.bootstrapUrl)
          .timeout(timeout);
      final LaunchBootstrap bootstrap = LaunchBootstrap.parse(
        raw,
        requireHttps: environment.isRelease,
      );
      await store.write(bootstrap);
      return BootstrapResolution(
        bootstrap: bootstrap,
        source: BootstrapSource.network,
      );
    } catch (_) {
      final LaunchBootstrap? cached = await store.read();
      if (cached != null) {
        return BootstrapResolution(
          bootstrap: cached,
          source: BootstrapSource.cache,
        );
      }
      if (environment.isRelease) {
        // In release builds, bootstrap.json is the single fixed entry point.
        // Never silently fall back to hardcoded production API/CDN domains
        // when neither network nor cache is available.
        rethrow;
      }
      return BootstrapResolution(
        bootstrap: builtinFallbackBootstrap(environment),
        source: BootstrapSource.fallback,
      );
    }
  }
}

final launchEnvironmentProvider = Provider<LaunchEnvironment>(
  (Ref ref) => LaunchEnvironment.fromEnvironment(),
);

final bootstrapFetcherProvider = Provider<BootstrapFetcher>(
  (Ref ref) => HttpBootstrapFetcher(),
);

final launchBootstrapStoreProvider = Provider<LaunchBootstrapStore>((Ref ref) {
  final LaunchEnvironment env = ref.watch(launchEnvironmentProvider);
  return LaunchBootstrapStore(requireHttps: env.isRelease);
});

final launchBootstrapRepositoryProvider = Provider<LaunchBootstrapRepository>(
  (Ref ref) {
    return LaunchBootstrapRepository(
      environment: ref.watch(launchEnvironmentProvider),
      fetcher: ref.watch(bootstrapFetcherProvider),
      store: ref.watch(launchBootstrapStoreProvider),
    );
  },
);

class LaunchBootstrapController extends AsyncNotifier<BootstrapResolution> {
  DateTime? _lastNetworkRefreshAt;
  Future<void>? _silentRefreshInFlight;

  @override
  Future<BootstrapResolution> build() async {
    final BootstrapResolution resolution = await ref
        .watch(launchBootstrapRepositoryProvider)
        .load();
    if (resolution.source == BootstrapSource.network) {
      _lastNetworkRefreshAt = DateTime.now();
    }
    return resolution;
  }

  Future<void> refresh() async {
    state = const AsyncLoading<BootstrapResolution>();
    final AsyncValue<BootstrapResolution> next =
        await AsyncValue.guard<BootstrapResolution>(
          () => ref.read(launchBootstrapRepositoryProvider).load(),
        );
    if (next.value?.source == BootstrapSource.network) {
      _lastNetworkRefreshAt = DateTime.now();
    }
    state = next;
  }

  /// Revalidates `bootstrap.json` in the background without emitting a loading
  /// state or disrupting active playback. Respects [minInterval] unless
  /// [force] is true.
  Future<void> refreshSilently({
    bool force = false,
    Duration minInterval = launchBootstrapRefreshCooldown,
  }) {
    if (!force && _lastNetworkRefreshAt != null) {
      final Duration elapsed = DateTime.now().difference(
        _lastNetworkRefreshAt!,
      );
      if (elapsed < minInterval) return Future<void>.value();
    }
    final Future<void>? existing = _silentRefreshInFlight;
    if (existing != null) return existing;
    final Future<void> task = _runSilentRefresh();
    _silentRefreshInFlight = task;
    task.whenComplete(() {
      if (identical(_silentRefreshInFlight, task)) {
        _silentRefreshInFlight = null;
      }
    }).ignore();
    return task;
  }

  Future<void> _runSilentRefresh() async {
    try {
      final BootstrapResolution next = await ref
          .read(launchBootstrapRepositoryProvider)
          .load();
      if (next.source == BootstrapSource.network) {
        _lastNetworkRefreshAt = DateTime.now();
        state = AsyncData<BootstrapResolution>(next);
      }
    } catch (_) {
      // Keep the current in-memory bootstrap on transient silent refresh error.
    }
  }
}

final launchBootstrapControllerProvider =
    AsyncNotifierProvider<LaunchBootstrapController, BootstrapResolution>(
      LaunchBootstrapController.new,
    );
