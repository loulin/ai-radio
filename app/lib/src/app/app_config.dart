import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Compile-time configuration for the AI Radio control plane and media worker.
///
/// The public entry point is [AppConfig.fromEnvironment]; tests can supply an
/// explicit [environment] map and [platform] so configuration parsing stays
/// pure and platform independent.
@immutable
class AppConfig {
  const AppConfig({
    required this.controlBaseUri,
    required this.mediaBaseUri,
    required this.roomSlug,
  });

  static const String controlUrlEnv = 'AI_RADIO_CONTROL_URL';
  static const String mediaUrlEnv = 'AI_RADIO_MEDIA_URL';
  static const String roomSlugEnv = 'AI_RADIO_ROOM_SLUG';

  static const String defaultRoomSlug = 'main';
  static const String iosControlDefault = 'http://127.0.0.1:3300';
  static const String iosMediaDefault = 'http://127.0.0.1:3310';
  static const String androidControlDefault = 'http://10.0.2.2:3300';
  static const String androidMediaDefault = 'http://10.0.2.2:3310';

  static final RegExp _roomSlugPattern = RegExp(r'^[A-Za-z0-9_-]+$');

  /// Control plane root, without a trailing slash. Always http or https.
  final Uri controlBaseUri;

  /// Media worker root, without a trailing slash. Always http or https.
  final Uri mediaBaseUri;

  /// Public room slug (the v1 app connects to `main`).
  final String roomSlug;

  factory AppConfig.fromEnvironment({
    Map<String, String>? environment,
    TargetPlatform? platform,
    bool requireHttps = kReleaseMode,
  }) {
    final targetPlatform = platform ?? defaultTargetPlatform;
    final isAndroid = targetPlatform == TargetPlatform.android;

    final defaultControl = isAndroid
        ? androidControlDefault
        : iosControlDefault;
    final defaultMedia = isAndroid ? androidMediaDefault : iosMediaDefault;

    String read(String key, String compileTimeValue) {
      if (environment == null) return compileTimeValue.trim();
      return (environment[key] ?? '').trim();
    }

    final rawControl = read(controlUrlEnv, _compiledControlUrl);
    final rawMedia = read(mediaUrlEnv, _compiledMediaUrl);
    final rawRoom = read(roomSlugEnv, _compiledRoomSlug);

    final control = _parseBaseUri(
      rawControl.isEmpty ? defaultControl : rawControl,
      controlUrlEnv,
      requireHttps: requireHttps,
    );
    final media = _parseBaseUri(
      rawMedia.isEmpty ? defaultMedia : rawMedia,
      mediaUrlEnv,
      requireHttps: requireHttps,
    );
    final slug = rawRoom.isEmpty ? defaultRoomSlug : rawRoom;
    if (!_roomSlugPattern.hasMatch(slug)) {
      throw FormatException(
        '$roomSlugEnv must contain only letters, digits, underscore or hyphen: "$slug"',
      );
    }

    return AppConfig(
      controlBaseUri: control,
      mediaBaseUri: media,
      roomSlug: slug,
    );
  }

  /// Control-plane REST base for this room: [controlBaseUri]`/api/v1/rooms/<slug>`.
  Uri get roomApiBaseUri =>
      _withHttpPath(controlBaseUri, '/api/v1/rooms/$roomSlug');

  /// Alias used by API callers; identical to [roomApiBaseUri].
  Uri get controlRoomUri => roomApiBaseUri;

  /// WebSocket URL for the room event stream.
  Uri get roomSocketUri => _withWsPath(controlBaseUri, '/ws/rooms/$roomSlug');

  /// WebSocket URL for the media listen stream.
  Uri get listenUri =>
      _withWsPath(mediaBaseUri, '/ws/media/rooms/$roomSlug/listen');

  /// Alias used by audio callers; identical to [listenUri].
  Uri get listenSocketUri => listenUri;

  /// WebSocket URL for the microphone uplink, bound to [token].
  Uri micUri(String token) => _withWsPath(
    mediaBaseUri,
    '/ws/media/rooms/$roomSlug/mic',
    queryParameters: <String, String>{'token': token},
  );

  /// Alias used by microphone callers; identical to [micUri].
  Uri micSocketUri(String token) => micUri(token);

  /// Origin-level WebSocket root for the control plane.
  Uri get controlWsBaseUri => _websocketBase(controlBaseUri);

  /// Origin-level WebSocket root for the media worker.
  Uri get mediaWsBaseUri => _websocketBase(mediaBaseUri);

  /// Returns a copy targeting a different room slug (e.g. a private room).
  AppConfig withRoomSlug(String nextSlug) {
    if (nextSlug == roomSlug) return this;
    return AppConfig(
      controlBaseUri: controlBaseUri,
      mediaBaseUri: mediaBaseUri,
      roomSlug: nextSlug,
    );
  }

  static Uri _parseBaseUri(
    String raw,
    String field, {
    required bool requireHttps,
  }) {
    final normalized = raw.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(normalized);
    if (uri == null) {
      throw FormatException('$field is not a valid URL: "$raw"');
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw FormatException('$field must use http or https: "$raw"');
    }
    if (requireHttps && uri.scheme != 'https') {
      throw FormatException(
        '$field must use https outside debug builds: "$raw"',
      );
    }
    if (uri.host.isEmpty) {
      throw FormatException('$field must include a host: "$raw"');
    }
    if (uri.userInfo.isNotEmpty) {
      throw FormatException('$field must not contain credentials');
    }
    if (uri.hasQuery || uri.hasFragment) {
      throw FormatException('$field must not contain a query or fragment');
    }
    return uri;
  }

  static Uri _withHttpPath(Uri base, String suffix) {
    return base.replace(path: '${base.path}$suffix');
  }

  static Uri _websocketBase(Uri base) {
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    return base.replace(scheme: scheme);
  }

  static Uri _withWsPath(
    Uri base,
    String suffix, {
    Map<String, String>? queryParameters,
  }) {
    final ws = _websocketBase(base).replace(path: '${base.path}$suffix');
    if (queryParameters == null) return ws;
    return ws.replace(queryParameters: queryParameters);
  }
}

/// Compile-time defines are read at the call site so `--dart-define` works.
const String _compiledControlUrl = String.fromEnvironment(
  AppConfig.controlUrlEnv,
  defaultValue: '',
);
const String _compiledMediaUrl = String.fromEnvironment(
  AppConfig.mediaUrlEnv,
  defaultValue: '',
);
const String _compiledRoomSlug = String.fromEnvironment(
  AppConfig.roomSlugEnv,
  defaultValue: '',
);

final Provider<AppConfig> appConfigProvider = Provider<AppConfig>(
  (Ref ref) => AppConfig.fromEnvironment(),
);

/// Tracks the active room slug (default public `main` or `priv-...`).
class ActiveRoomSlugNotifier extends Notifier<String> {
  @override
  String build() => ref.watch(appConfigProvider).roomSlug;

  void setSlug(String slug) {
    if (state == slug) return;
    state = slug;
  }

  void resetToPublic() {
    final baseSlug = ref.read(appConfigProvider).roomSlug;
    if (state == baseSlug) return;
    state = baseSlug;
  }
}

final NotifierProvider<ActiveRoomSlugNotifier, String> activeRoomSlugProvider =
    NotifierProvider<ActiveRoomSlugNotifier, String>(
      ActiveRoomSlugNotifier.new,
    );

/// Effective [AppConfig] bound to the currently active room slug.
final Provider<AppConfig> effectiveAppConfigProvider = Provider<AppConfig>(
  (Ref ref) {
    final base = ref.watch(appConfigProvider);
    final activeSlug = ref.watch(activeRoomSlugProvider);
    return base.withRoomSlug(activeSlug);
  },
);
