import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'launch_bootstrap.dart';
import 'launch_json.dart';

// ---------------------------------------------------------------------------
// Transport boundary
// ---------------------------------------------------------------------------

@immutable
class LaunchHttpRequest {
  const LaunchHttpRequest({
    required this.method,
    required this.uri,
    this.headers = const <String, String>{},
    this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Map<String, dynamic>? body;
}

@immutable
class LaunchHttpResponse {
  const LaunchHttpResponse({
    required this.statusCode,
    this.json,
    this.body = '',
    this.headers = const <String, String>{},
  });

  final int statusCode;
  final Map<String, dynamic>? json;
  final String body;

  /// Lower-cased response headers. Only headers the launch client needs
  /// (currently `etag`) are exposed to the rest of the app.
  final Map<String, String> headers;

  /// Case-insensitive response header lookup.
  String? header(String name) {
    final String wanted = name.toLowerCase();
    for (final MapEntry<String, String> entry in headers.entries) {
      if (entry.key.toLowerCase() == wanted) return entry.value;
    }
    return null;
  }
}

/// HTTP port for launch endpoints. Unit/widget tests provide a fake.
abstract interface class LaunchTransport {
  Future<LaunchHttpResponse> send(LaunchHttpRequest request);
}

/// Production transport backed by Dio's IO adapter.
class DioLaunchTransport implements LaunchTransport {
  DioLaunchTransport({Dio? dio}) : _dio = dio ?? _defaultDio();

  static Dio _defaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        sendTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 5),
        responseType: ResponseType.plain,
        validateStatus: (int? _) => true,
        headers: const <String, String>{'Accept': 'application/json'},
      ),
    );
  }

  final Dio _dio;

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) async {
    try {
      final Response<String> response = await _dio.request<String>(
        request.uri.toString(),
        data: request.body,
        options: Options(
          method: request.method,
          headers: request.headers,
          responseType: ResponseType.plain,
          contentType: request.body == null ? null : Headers.jsonContentType,
          validateStatus: (int? _) => true,
        ),
      );
      final String raw = response.data ?? '';
      Map<String, dynamic>? json;
      if (raw.isNotEmpty) {
        try {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map) {
            json = decoded.map<String, dynamic>(
              (Object? key, Object? value) =>
                  MapEntry<String, dynamic>(key.toString(), value),
            );
          }
        } catch (_) {
          // Non-JSON error pages are reported through the status code and body.
        }
      }
      return LaunchHttpResponse(
        statusCode: response.statusCode ?? 0,
        json: json,
        body: raw,
        headers: <String, String>{
          for (final MapEntry<String, List<String>> header
              in response.headers.map.entries)
            if (header.value.isNotEmpty)
              header.key.toLowerCase(): header.value.first,
        },
      );
    } on DioException {
      throw LaunchApiException.network();
    } catch (_) {
      throw LaunchApiException.network();
    }
  }
}

// ---------------------------------------------------------------------------
// Problems and exceptions
// ---------------------------------------------------------------------------

/// RFC 9457-style problem details returned by the launch API.
@immutable
class ProblemDetails {
  const ProblemDetails({
    required this.type,
    required this.title,
    required this.status,
    required this.detail,
    required this.instance,
    this.code,
  });

  final String type;
  final String title;
  final int status;
  final String detail;
  final String instance;
  final String? code;

  factory ProblemDetails.fromJson(
    Map<String, dynamic> map, {
    required int status,
  }) {
    return ProblemDetails(
      type: launchJsonOptionalString(map, 'type') ?? 'about:blank',
      title: launchJsonOptionalString(map, 'title') ?? 'Request failed',
      status: launchJsonOptionalInt(map, 'status') ?? status,
      detail: launchJsonOptionalString(map, 'detail') ?? '',
      instance: launchJsonOptionalString(map, 'instance') ?? '',
      code: launchJsonOptionalString(map, 'code'),
    );
  }

  String get message => detail.trim().isNotEmpty ? detail.trim() : title;
}

/// Typed failure for every launch API call. [problem] carries the parsed
/// ProblemDetails when the server sent one; network failures use
/// [isNetwork] and a synthetic problem.
@immutable
class LaunchApiException implements Exception {
  const LaunchApiException(
    this.problem, {
    this.statusCode = 0,
    this.isNetwork = false,
  });

  factory LaunchApiException.network() {
    return const LaunchApiException(
      ProblemDetails(
        type: 'about:blank',
        title: 'Network unavailable',
        status: 0,
        detail: '',
        instance: '',
        code: 'NETWORK_ERROR',
      ),
      isNetwork: true,
    );
  }

  factory LaunchApiException.malformed(int statusCode) {
    return LaunchApiException(
      ProblemDetails(
        type: 'about:blank',
        title: 'Malformed response',
        status: statusCode,
        detail: '',
        instance: '',
        code: 'MALFORMED_RESPONSE',
      ),
      statusCode: statusCode,
    );
  }

  factory LaunchApiException.fromResponse(LaunchHttpResponse response) {
    final Map<String, dynamic>? json = response.json;
    if (json != null) {
      try {
        return LaunchApiException(
          ProblemDetails.fromJson(json, status: response.statusCode),
          statusCode: response.statusCode,
        );
      } catch (_) {
        // Fall through to the generic problem below.
      }
    }
    return LaunchApiException(
      ProblemDetails(
        type: 'about:blank',
        title: 'Request failed',
        status: response.statusCode,
        detail: '',
        instance: '',
        code: null,
      ),
      statusCode: response.statusCode,
    );
  }

  final ProblemDetails problem;
  final int statusCode;
  final bool isNetwork;

  String? get code => problem.code;
  bool get isUnauthorized => statusCode == 401;
  bool get isFeatureDisabled => statusCode == 403 || code == 'FEATURE_DISABLED';
  bool get isRateLimited => statusCode == 429;
  bool get isMaintenance => code == 'MAINTENANCE_MODE';
  bool get isPlaybackDisabled => code == 'PLAYBACK_DISABLED';

  @override
  String toString() =>
      'LaunchApiException(status: $statusCode, code: $code, title: ${problem.title})';
}

// ---------------------------------------------------------------------------
// Explicit API models
// ---------------------------------------------------------------------------

@immutable
class StationTrack {
  const StationTrack({
    required this.id,
    required this.trackNo,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.isAiGenerated,
    required this.audioPath,
  });

  final String id;
  final int trackNo;
  final String title;
  final String caption;
  final double durationSec;
  final bool isAiGenerated;
  final String audioPath;

  Duration get duration => Duration(milliseconds: (durationSec * 1000).round());

  factory StationTrack.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'track');
    final double duration = _positiveNumber(map, 'duration_sec', 'track');
    final String id = _nonEmptyString(map, 'id', 'track');
    final String audioPath = _nonEmptyString(map, 'audio_path', 'track');
    return StationTrack(
      id: id,
      trackNo: launchJsonInt(map, 'track_no', path: 'track'),
      title: _nonEmptyString(map, 'title', 'track'),
      caption: launchJsonOptionalString(map, 'caption', path: 'track') ?? '',
      durationSec: duration,
      isAiGenerated: launchJsonBool(map, 'is_ai_generated', path: 'track'),
      audioPath: audioPath,
    );
  }
}

@immutable
class NextTrack {
  const NextTrack({
    required this.id,
    required this.title,
    this.trackNo,
    this.caption = '',
    this.durationSec,
    this.isAiGenerated = true,
    this.audioPath,
    this.startedAtMs,
    this.endsAtMs,
  });

  final String id;
  final String title;
  final int? trackNo;
  final String caption;
  final double? durationSec;
  final bool isAiGenerated;
  final String? audioPath;
  final int? startedAtMs;
  final int? endsAtMs;

  bool get isPlayable =>
      audioPath != null &&
      audioPath!.trim().isNotEmpty &&
      durationSec != null &&
      durationSec! > 0;

  factory NextTrack.fromJson(Object? raw, {String path = 'next_track'}) {
    final Map<String, dynamic> map = launchJsonObject(raw, path);
    final Object? rawDuration = map['duration_sec'];
    final double? durationSec =
        rawDuration is num && rawDuration.isFinite && rawDuration > 0
        ? rawDuration.toDouble()
        : null;
    final String? rawAudioPath = launchJsonOptionalString(
      map,
      'audio_path',
      path: path,
    );
    return NextTrack(
      id: _nonEmptyString(map, 'id', path),
      title: launchJsonOptionalString(map, 'title', path: path) ?? '',
      trackNo: launchJsonOptionalInt(map, 'track_no', path: path),
      caption: launchJsonOptionalString(map, 'caption', path: path) ?? '',
      durationSec: durationSec,
      isAiGenerated:
          launchJsonOptionalBool(map, 'is_ai_generated', path: path) ?? true,
      audioPath: rawAudioPath != null && rawAudioPath.trim().isNotEmpty
          ? rawAudioPath
          : null,
      startedAtMs: launchJsonOptionalInt(map, 'started_at_ms', path: path),
      endsAtMs: launchJsonOptionalInt(map, 'ends_at_ms', path: path),
    );
  }
}

/// Virtual station timeline snapshot from `GET /v1/station/now`.
@immutable
class StationNow {
  const StationNow({
    required this.schemaVersion,
    required this.serverTimeMs,
    required this.scheduleVersion,
    required this.track,
    required this.startedAtMs,
    required this.offsetSec,
    required this.endsAtMs,
    required this.nextTrack,
    required this.nextTrackId,
    this.upcomingTracks = const <NextTrack>[],
  });

  final int schemaVersion;
  final int serverTimeMs;
  final int scheduleVersion;
  final StationTrack track;
  final int startedAtMs;
  final double offsetSec;
  final int endsAtMs;
  final NextTrack? nextTrack;
  final String? nextTrackId;
  final List<NextTrack> upcomingTracks;

  List<NextTrack> get playableUpcomingTracks => upcomingTracks
      .where((NextTrack item) => item.isPlayable)
      .toList(growable: false);

  factory StationNow.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'now');
    final int schemaVersion = launchJsonInt(map, 'schema_version');
    if (schemaVersion != 1) {
      throw FormatException('now.schema_version must be 1');
    }
    final StationTrack track = StationTrack.fromJson(map['track']);
    final double offset = _number(map, 'offset_sec', 'now');
    if (offset < 0) {
      throw const FormatException('now.offset_sec must not be negative');
    }
    final Object? nextRaw = map['next_track'];
    final NextTrack? nextTrack = nextRaw == null
        ? null
        : NextTrack.fromJson(nextRaw);
    final List<NextTrack> upcomingTracks = <NextTrack>[];
    final Object? upcomingRaw = map['upcoming_tracks'];
    if (upcomingRaw is List) {
      for (int i = 0; i < upcomingRaw.length; i++) {
        upcomingTracks.add(
          NextTrack.fromJson(upcomingRaw[i], path: 'upcoming_tracks[$i]'),
        );
      }
    } else if (nextTrack != null) {
      upcomingTracks.add(nextTrack);
    }
    return StationNow(
      schemaVersion: schemaVersion,
      serverTimeMs: launchJsonInt(map, 'server_time_ms'),
      scheduleVersion: launchJsonInt(map, 'schedule_version'),
      track: track,
      startedAtMs: launchJsonInt(map, 'started_at_ms'),
      offsetSec: offset.clamp(0, track.durationSec).toDouble(),
      endsAtMs: launchJsonInt(map, 'ends_at_ms'),
      nextTrack: nextTrack,
      nextTrackId: launchJsonOptionalString(map, 'next_track_id'),
      upcomingTracks: List<NextTrack>.unmodifiable(upcomingTracks),
    );
  }
}

@immutable
class LibraryTrack {
  const LibraryTrack({
    required this.id,
    required this.trackNo,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.tags,
    required this.language,
    required this.vocalStyle,
    required this.playCount,
    required this.isPinned,
    required this.audioPath,
    required this.isAiGenerated,
  });

  final String id;
  final int trackNo;
  final String title;
  final String caption;
  final double durationSec;
  final List<String> tags;
  final String? language;
  final String? vocalStyle;
  final int playCount;
  final bool isPinned;
  final String audioPath;
  final bool isAiGenerated;

  Duration get duration => Duration(milliseconds: (durationSec * 1000).round());

  factory LibraryTrack.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'item');
    return LibraryTrack(
      id: _nonEmptyString(map, 'id', 'item'),
      trackNo: launchJsonInt(map, 'track_no', path: 'item'),
      title: _nonEmptyString(map, 'title', 'item'),
      caption: launchJsonOptionalString(map, 'caption', path: 'item') ?? '',
      durationSec: _positiveNumber(map, 'duration_sec', 'item'),
      tags: map.containsKey('tags')
          ? launchJsonStringList(map, 'tags', path: 'item')
          : const <String>[],
      language: launchJsonOptionalString(map, 'language', path: 'item'),
      vocalStyle: launchJsonOptionalString(map, 'vocal_style', path: 'item'),
      playCount: launchJsonOptionalInt(map, 'play_count', path: 'item') ?? 0,
      isPinned: launchJsonOptionalBool(map, 'is_pinned', path: 'item') ?? false,
      audioPath: _nonEmptyString(map, 'audio_path', 'item'),
      isAiGenerated:
          launchJsonOptionalBool(map, 'is_ai_generated', path: 'item') ?? true,
    );
  }
}

@immutable
class LibraryPage {
  const LibraryPage({required this.items, required this.total});

  final List<LibraryTrack> items;
  final int total;

  factory LibraryPage.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'library');
    final List<dynamic> rawItems = launchJsonList(map, 'items');
    final List<LibraryTrack> items = <LibraryTrack>[];
    for (int i = 0; i < rawItems.length; i++) {
      try {
        items.add(LibraryTrack.fromJson(rawItems[i]));
      } catch (error) {
        throw FormatException('library.items[$i] is invalid: $error');
      }
    }
    return LibraryPage(
      items: items,
      total: launchJsonOptionalInt(map, 'total') ?? items.length,
    );
  }
}

@immutable
class SessionIssue {
  const SessionIssue({
    required this.guestToken,
    required this.tokenId,
    required this.expiresAtMs,
  });

  final String guestToken;
  final String tokenId;
  final int expiresAtMs;

  factory SessionIssue.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'session');
    final int schemaVersion = launchJsonOptionalInt(map, 'schema_version') ?? 1;
    if (schemaVersion != 1) {
      throw FormatException('session.schema_version must be 1');
    }
    final String token = _nonEmptyString(map, 'guest_token', 'session');
    final String tokenId = _nonEmptyString(map, 'token_id', 'session');
    final int expiresAtMs = launchJsonTimestampMs(map, 'expires_at');
    return SessionIssue(
      guestToken: token,
      tokenId: tokenId,
      expiresAtMs: expiresAtMs,
    );
  }
}

@immutable
class RequestTrack {
  const RequestTrack({
    required this.id,
    required this.title,
    required this.caption,
    required this.durationSec,
    required this.audioPath,
    required this.isAiGenerated,
  });

  final String id;
  final String title;
  final String caption;
  final double durationSec;
  final String audioPath;
  final bool isAiGenerated;

  factory RequestTrack.fromJson(Object? raw, {String path = 'track'}) {
    final Map<String, dynamic> map = launchJsonObject(raw, path);
    return RequestTrack(
      id: _nonEmptyString(map, 'id', path),
      title: _nonEmptyString(map, 'title', path),
      caption: launchJsonOptionalString(map, 'caption', path: path) ?? '',
      durationSec: _positiveNumber(map, 'duration_sec', path),
      audioPath: _nonEmptyString(map, 'audio_path', path),
      isAiGenerated:
          launchJsonOptionalBool(map, 'is_ai_generated', path: path) ?? true,
    );
  }
}

@immutable
class RequestStatusInfo {
  const RequestStatusInfo({
    required this.id,
    required this.status,
    required this.prompt,
    required this.queuePosition,
    required this.etaSeconds,
  });

  final String id;
  final String status;
  final String prompt;
  final int? queuePosition;
  final int? etaSeconds;

  factory RequestStatusInfo.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'request');
    return RequestStatusInfo(
      id: _nonEmptyString(map, 'id', 'request'),
      status: launchJsonOptionalString(map, 'status', path: 'request') ?? '',
      prompt: launchJsonOptionalString(map, 'prompt', path: 'request') ?? '',
      queuePosition: launchJsonOptionalInt(
        map,
        'queue_position',
        path: 'request',
      ),
      etaSeconds: launchJsonOptionalInt(map, 'eta_seconds', path: 'request'),
    );
  }
}

enum SongRequestOutcome {
  libraryMatch('library_match'),
  queued('queued'),
  noMatch('no_match');

  const SongRequestOutcome(this.wireValue);
  final String wireValue;

  static SongRequestOutcome parse(Object? raw) {
    for (final SongRequestOutcome value in SongRequestOutcome.values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown song request outcome: $raw');
  }
}

@immutable
class SongRequestResult {
  const SongRequestResult({
    required this.schemaVersion,
    required this.outcome,
    required this.requestId,
    required this.degraded,
    required this.disabledReason,
    required this.message,
    required this.track,
    required this.queuePosition,
    required this.etaSeconds,
    required this.scheduledStartAtMs,
    required this.request,
    required this.similarTracks,
  });

  final int schemaVersion;
  final SongRequestOutcome outcome;
  final String? requestId;
  final bool degraded;
  final String? disabledReason;
  final String message;
  final RequestTrack? track;
  final int? queuePosition;
  final int? etaSeconds;
  final int? scheduledStartAtMs;
  final RequestStatusInfo? request;

  /// Closest real library tracks for a [SongRequestOutcome.noMatch] result.
  /// Each one can be requested directly by id.
  final List<RequestTrack> similarTracks;

  bool get isSuccessOutcome => outcome != SongRequestOutcome.noMatch;
  int? get effectiveQueuePosition => queuePosition ?? request?.queuePosition;
  int? get effectiveEtaSeconds => etaSeconds ?? request?.etaSeconds;

  factory SongRequestResult.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'request_result');
    final int schemaVersion = launchJsonOptionalInt(map, 'schema_version') ?? 1;
    if (schemaVersion != 1) {
      throw const FormatException('request_result.schema_version must be 1');
    }
    final SongRequestOutcome outcome = SongRequestOutcome.parse(map['outcome']);
    final Object? trackRaw = map['track'];
    final Object? requestRaw = map['request'];
    final int? scheduled = launchJsonOptionalInt(map, 'scheduled_start_at_ms');
    final List<RequestTrack> similarTracks = <RequestTrack>[];
    if (map.containsKey('similar_tracks') && map['similar_tracks'] != null) {
      final List<dynamic> rawSimilar = launchJsonList(map, 'similar_tracks');
      for (int i = 0; i < rawSimilar.length; i++) {
        similarTracks.add(
          RequestTrack.fromJson(rawSimilar[i], path: 'similar_tracks[$i]'),
        );
      }
    }
    return SongRequestResult(
      schemaVersion: schemaVersion,
      outcome: outcome,
      requestId: launchJsonOptionalString(map, 'request_id'),
      degraded: launchJsonOptionalBool(map, 'degraded') ?? false,
      disabledReason: launchJsonOptionalString(map, 'disabled_reason'),
      message: launchJsonOptionalString(map, 'message') ?? '',
      track: trackRaw == null ? null : RequestTrack.fromJson(trackRaw),
      queuePosition: launchJsonOptionalInt(map, 'queue_position'),
      etaSeconds: launchJsonOptionalInt(map, 'eta_seconds'),
      scheduledStartAtMs: scheduled,
      request: requestRaw == null
          ? null
          : RequestStatusInfo.fromJson(requestRaw),
      similarTracks: similarTracks,
    );
  }
}

@immutable
class ReportResult {
  const ReportResult({
    required this.id,
    required this.status,
    required this.createdAtMs,
  });

  final String id;
  final String status;
  final int createdAtMs;

  factory ReportResult.fromJson(Object? raw) {
    final Map<String, dynamic> map = launchJsonObject(raw, 'report_result');
    return ReportResult(
      id: _nonEmptyString(map, 'id', 'report_result'),
      status:
          launchJsonOptionalString(map, 'status', path: 'report_result') ??
          'received',
      createdAtMs: launchJsonTimestampMs(map, 'created_at', required: false),
    );
  }
}

// ---------------------------------------------------------------------------
// Client
// ---------------------------------------------------------------------------

/// Result of a conditional `GET /v1/config` request.
@immutable
class LaunchConfigResponse {
  const LaunchConfigResponse({this.json, this.etag, this.notModified = false});

  /// Parsed config document when the server returned 200.
  final Map<String, dynamic>? json;

  /// Opaque validator to send back as `If-None-Match` on the next request.
  final String? etag;

  /// True for HTTP 304: the cached config is still current.
  final bool notModified;
}

/// Typed client for the lean-launch v1 API.
class LaunchApi {
  LaunchApi({
    required this.transport,
    required this.apiOrigin,
    this.requestTimeout = const Duration(seconds: 5),
    this.nowTimeout = const Duration(milliseconds: 2600),
  });

  final LaunchTransport transport;
  final Uri apiOrigin;
  final Duration requestTimeout;
  final Duration nowTimeout;

  /// Fetches the flags document. When [etag] is supplied it is sent as
  /// `If-None-Match`; a 304 response is returned as [LaunchConfigResponse.notModified]
  /// so the caller can keep the cached config and only refresh its timestamp.
  Future<LaunchConfigResponse> fetchConfig({String? etag}) async {
    final LaunchHttpResponse response = await _send(
      method: 'GET',
      path: '/v1/config',
      headers: <String, String>{
        if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
      },
    );
    if (response.statusCode == 304) {
      return LaunchConfigResponse(
        etag: response.header('etag') ?? etag,
        notModified: true,
      );
    }
    return LaunchConfigResponse(
      json: _decodeObject(response, expectedStatuses: const <int>{200}),
      etag: response.header('etag'),
    );
  }

  /// Backwards-compatible JSON-only accessor used by older callers/tests.
  Future<Map<String, dynamic>> fetchConfigJson() async {
    final LaunchConfigResponse result = await fetchConfig();
    final Map<String, dynamic>? json = result.json;
    if (json == null) {
      throw LaunchApiException.malformed(304);
    }
    return json;
  }

  Future<StationNow> fetchNow() async {
    final LaunchHttpResponse response = await _send(
      method: 'GET',
      path: '/v1/station/now',
      timeout: nowTimeout,
    );
    return StationNow.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200}),
    );
  }

  Future<LibraryPage> fetchLibrary({
    String? query,
    int limit = 30,
    int offset = 0,
  }) async {
    final String? trimmed = query?.trim();
    final Map<String, String> params = <String, String>{
      'limit': '$limit',
      'offset': '$offset',
      if (trimmed != null && trimmed.isNotEmpty) 'q': trimmed,
    };
    final LaunchHttpResponse response = await _send(
      method: 'GET',
      path: '/v1/library',
      query: params,
    );
    return LibraryPage.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200}),
    );
  }

  Future<SessionIssue> issueSession({
    String? clientSessionId,
    String? deviceId,
  }) async {
    final Map<String, dynamic> body = <String, dynamic>{
      'client_session_id': ?clientSessionId,
      'device_id': ?deviceId,
    };
    final LaunchHttpResponse response = await _send(
      method: 'POST',
      path: '/v1/session',
      body: body,
      // Deliberately no X-Radio-Client header: the app receives the bearer
      // token in the JSON body (the web cookie path is not used here).
    );
    return SessionIssue.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200, 201}),
    );
  }

  Future<SongRequestResult> submitRequest({
    required String prompt,
    required String idempotencyKey,
    required String bearerToken,
    String? title,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    String? waitPolicy,
  }) async {
    final Map<String, dynamic> body = <String, dynamic>{
      'prompt': prompt,
      if (title != null && title.isNotEmpty) 'title': title,
      if (lyrics != null && lyrics.isNotEmpty) 'lyrics': lyrics,
      if (vocalStyle != null && vocalStyle.isNotEmpty)
        'vocal_style': vocalStyle,
      if (language != null && language.isNotEmpty) 'language': language,
      'target_duration_sec': ?targetDurationSec,
      if (waitPolicy != null && waitPolicy.isNotEmpty)
        'wait_policy': waitPolicy,
    };
    final LaunchHttpResponse response = await _send(
      method: 'POST',
      path: '/v1/requests',
      headers: <String, String>{
        'Authorization': 'Bearer $bearerToken',
        'Idempotency-Key': idempotencyKey,
      },
      body: body,
    );
    return SongRequestResult.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200, 201, 202}),
    );
  }

  /// Requests a specific library track by id. The station schedules it
  /// through the same fair next-slot path as a matched prompt request.
  Future<SongRequestResult> submitTrackRequest({
    required String trackId,
    required String idempotencyKey,
    required String bearerToken,
  }) async {
    final LaunchHttpResponse response = await _send(
      method: 'POST',
      path: '/v1/requests',
      headers: <String, String>{
        'Authorization': 'Bearer $bearerToken',
        'Idempotency-Key': idempotencyKey,
      },
      body: <String, dynamic>{'track_id': trackId},
    );
    return SongRequestResult.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200, 201, 202}),
    );
  }

  /// Public metadata for one library track (used by share links).
  Future<LibraryTrack> fetchTrack(String trackId) async {
    final LaunchHttpResponse response = await _send(
      method: 'GET',
      path: '/v1/tracks/${Uri.encodeComponent(trackId)}',
    );
    final Map<String, dynamic> json = _decodeObject(
      response,
      expectedStatuses: const <int>{200},
    );
    return LibraryTrack.fromJson(json['track']);
  }

  Future<SongRequestResult> fetchRequest(
    String requestId, {
    required String bearerToken,
  }) async {
    final LaunchHttpResponse response = await _send(
      method: 'GET',
      path: '/v1/requests/${Uri.encodeComponent(requestId)}',
      headers: <String, String>{'Authorization': 'Bearer $bearerToken'},
    );
    return SongRequestResult.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200}),
    );
  }

  Future<ReportResult> submitReport({
    String? trackId,
    String? requestId,
    required String reason,
    String? details,
    String? bearerToken,
  }) async {
    final Map<String, dynamic> body = <String, dynamic>{
      if (trackId != null && trackId.isNotEmpty) 'track_id': trackId,
      if (requestId != null && requestId.isNotEmpty) 'request_id': requestId,
      'reason': reason,
      if (details != null && details.trim().isNotEmpty)
        'details': details.trim(),
    };
    final LaunchHttpResponse response = await _send(
      method: 'POST',
      path: '/v1/report',
      headers: <String, String>{
        if (bearerToken != null && bearerToken.isNotEmpty)
          'Authorization': 'Bearer $bearerToken',
      },
      body: body,
    );
    return ReportResult.fromJson(
      _decodeObject(response, expectedStatuses: const <int>{200, 201}),
    );
  }

  Future<LaunchHttpResponse> _send({
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, String>? headers,
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    Uri uri = joinLaunchUrl(apiOrigin, path);
    if (query != null && query.isNotEmpty) {
      uri = uri.replace(queryParameters: query);
    }
    final LaunchHttpRequest request = LaunchHttpRequest(
      method: method,
      uri: uri,
      headers: <String, String>{
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json; charset=utf-8',
        ...?headers,
      },
      body: body,
    );
    try {
      return await transport.send(request).timeout(timeout ?? requestTimeout);
    } on LaunchApiException {
      rethrow;
    } on TimeoutException {
      throw LaunchApiException.network();
    } catch (_) {
      throw LaunchApiException.network();
    }
  }

  Map<String, dynamic> _decodeObject(
    LaunchHttpResponse response, {
    required Set<int> expectedStatuses,
  }) {
    if (!expectedStatuses.contains(response.statusCode)) {
      throw LaunchApiException.fromResponse(response);
    }
    final Map<String, dynamic>? json = response.json;
    if (json == null) {
      throw LaunchApiException.malformed(response.statusCode);
    }
    return json;
  }
}

String _nonEmptyString(Map<String, dynamic> map, String key, String path) {
  final String value = launchJsonString(map, key, path: path);
  if (value.trim().isEmpty) {
    throw FormatException('$path.$key must not be empty');
  }
  return value;
}

double _number(Map<String, dynamic> map, String key, String path) {
  final Object? value = map[key];
  if (value is num && value.isFinite) return value.toDouble();
  throw FormatException('$path.$key must be a number');
}

double _positiveNumber(Map<String, dynamic> map, String key, String path) {
  final double value = _number(map, key, path);
  if (value <= 0) {
    throw FormatException('$path.$key must be greater than zero');
  }
  return value;
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

final launchTransportProvider = Provider<LaunchTransport>(
  (Ref ref) => DioLaunchTransport(),
);

/// Launch API bound to the resolved bootstrap's api_origin.
final launchApiProvider = FutureProvider<LaunchApi>((Ref ref) async {
  final BootstrapResolution resolution = await ref.watch(
    launchBootstrapControllerProvider.future,
  );
  return LaunchApi(
    transport: ref.watch(launchTransportProvider),
    apiOrigin: resolution.bootstrap.apiOrigin,
  );
});
