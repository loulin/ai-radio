import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/models.dart';
import '../session/uuid_v4.dart';
import 'radio_api_exception.dart';

const String clientSessionHeader = 'X-Client-Session-Id';
const String idempotencyKeyHeader = 'Idempotency-Key';

const Duration radioConnectTimeout = Duration(seconds: 5);
const Duration radioSendTimeout = Duration(seconds: 10);
const Duration radioReceiveTimeout = Duration(seconds: 15);

/// REST client for the control plane.
///
/// Every request carries X-Client-Session-Id. Song request submissions also
/// carry an Idempotency-Key. Failures are normalised to [RadioApiException].
class RadioApi {
  RadioApi({
    required this.controlBaseUri,
    required this.sessionId,
    this.roomSlug = 'main',
    Dio? dio,
  }) : dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: radioConnectTimeout,
               sendTimeout: radioSendTimeout,
               receiveTimeout: radioReceiveTimeout,
             ),
           ) {
    if (sessionId.trim().isEmpty) {
      throw ArgumentError.value(sessionId, 'sessionId', 'must not be empty');
    }
  }

  final Uri controlBaseUri;
  final String sessionId;
  final String roomSlug;
  final Dio dio;

  final Map<String, Future<CreateSongRequestResponse>> _inFlightSubmissions =
      <String, Future<CreateSongRequestResponse>>{};

  String get _roomPath => '/api/v1/rooms/${Uri.encodeComponent(roomSlug)}';

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final base = controlBaseUri.toString();
    final trimmed = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    final uri = Uri.parse('$trimmed$path');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: query);
  }

  Future<T> _send<T>({
    required String method,
    required String path,
    required T Function(Object?) decode,
    Map<String, dynamic>? query,
    Object? body,
    Map<String, String>? headers,
  }) async {
    final requestHeaders = <String, dynamic>{
      clientSessionHeader: sessionId,
      ...?headers,
    };
    Response<dynamic> response;
    try {
      response = await dio.request<dynamic>(
        _uri(path, query).toString(),
        data: body,
        options: Options(
          method: method,
          headers: requestHeaders,
          contentType: body == null ? null : Headers.jsonContentType,
        ),
      );
    } on DioException catch (error) {
      throw RadioApiException.fromDioException(error);
    } catch (error) {
      throw RadioApiException(detail: error.toString());
    }

    final status = response.statusCode;
    if (status == null || status < 200 || status >= 300) {
      throw RadioApiException.fromHttpResponse(status, response.data);
    }
    try {
      return decode(_decodeBody(response.data));
    } on FormatException catch (error) {
      throw RadioApiException(
        status: status,
        detail: error.message,
        userMessage: kRadioUnknownErrorMessage,
      );
    } catch (error) {
      throw RadioApiException(
        status: status,
        detail: error.toString(),
        userMessage: kRadioUnknownErrorMessage,
      );
    }
  }

  Object? _decodeBody(Object? data) {
    if (data is String) {
      return jsonDecode(data);
    }
    if (data == null) {
      throw const FormatException('Response body is empty');
    }
    return data;
  }

  Future<RoomSnapshotDto> getState() {
    return _send<RoomSnapshotDto>(
      method: 'GET',
      path: '$_roomPath/state',
      decode: RoomSnapshotDto.fromJson,
    );
  }

  /// Submits a text song request.
  ///
  /// Pass the same [idempotencyKey] to retry one submission intent. When it is
  /// omitted a fresh UUID v4 is generated. Concurrent calls with the same key
  /// share one HTTP request.
  Future<CreateSongRequestResponse> submitSongRequest({
    required String prompt,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
    String? idempotencyKey,
  }) {
    final key = idempotencyKey ?? generateUuidV4();
    final inFlight = _inFlightSubmissions[key];
    if (inFlight != null) return inFlight;

    final future = _submitSongRequest(
      prompt: prompt,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language,
      targetDurationSec: targetDurationSec,
      waitPolicy: waitPolicy,
      idempotencyKey: key,
    );
    _inFlightSubmissions[key] = future;
    return future;
  }

  Future<CreateSongRequestResponse> _submitSongRequest({
    required String prompt,
    required String idempotencyKey,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
  }) async {
    try {
      final body = <String, dynamic>{'prompt': prompt};
      if (lyrics != null && lyrics.trim().isNotEmpty) {
        body['lyrics'] = lyrics;
      }
      if (vocalStyle != null && vocalStyle.trim().isNotEmpty) {
        body['vocal_style'] = vocalStyle;
      }
      if (language != null && language.trim().isNotEmpty) {
        body['language'] = language;
      }
      if (targetDurationSec != null) {
        body['target_duration_sec'] = targetDurationSec;
      }
      if (waitPolicy != null) {
        body['wait_policy'] = waitPolicy.wire;
      }
      return await _send<CreateSongRequestResponse>(
        method: 'POST',
        path: '$_roomPath/requests',
        body: body,
        headers: <String, String>{idempotencyKeyHeader: idempotencyKey},
        decode: CreateSongRequestResponse.fromJson,
      );
    } finally {
      _inFlightSubmissions.remove(idempotencyKey);
    }
  }

  Future<SetWaitPolicyResponse> setWaitPolicy(
    String requestId,
    WaitPolicy waitPolicy, {
    String? fallbackTrackId,
  }) {
    return _send<SetWaitPolicyResponse>(
      method: 'PATCH',
      path: '$_roomPath/requests/${Uri.encodeComponent(requestId)}/wait-policy',
      body: <String, dynamic>{
        'wait_policy': waitPolicy.wire,
        if (fallbackTrackId != null && fallbackTrackId.isNotEmpty)
          'fallback_track_id': fallbackTrackId,
      },
      decode: SetWaitPolicyResponse.fromJson,
    );
  }

  Future<OkResponse> cancelRequest(String requestId) {
    return _send<OkResponse>(
      method: 'DELETE',
      path: '$_roomPath/requests/${Uri.encodeComponent(requestId)}',
      decode: OkResponse.fromJson,
    );
  }

  Future<TrackListResponse> listTracks({
    String? query,
    TrackAudioStatus? audioStatus,
    bool? pinned,
    int limit = 30,
    int offset = 0,
  }) {
    if (limit <= 0 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'must be between 1 and 100');
    }
    if (offset < 0) {
      throw ArgumentError.value(offset, 'offset', 'must not be negative');
    }
    if (audioStatus == TrackAudioStatus.pending) {
      throw ArgumentError.value(
        audioStatus,
        'audioStatus',
        'the tracks endpoint accepts available or evicted only',
      );
    }
    final queryParameters = <String, String>{
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      if (audioStatus != null) 'audio_status': audioStatus.wire,
      if (pinned != null) 'pinned': pinned ? 'true' : 'false',
      'limit': '$limit',
      'offset': '$offset',
    };
    return _send<TrackListResponse>(
      method: 'GET',
      path: '$_roomPath/tracks',
      query: queryParameters,
      decode: TrackListResponse.fromJson,
    );
  }

  Future<PlayCachedResponse> playCached(String trackId) {
    return _send<PlayCachedResponse>(
      method: 'POST',
      path: '$_roomPath/play-cached',
      body: <String, dynamic>{'track_id': trackId},
      decode: PlayCachedResponse.fromJson,
    );
  }

  Future<CreateSongRequestResponse> regenerateTrack(String trackId) {
    return _send<CreateSongRequestResponse>(
      method: 'POST',
      path: '$_roomPath/tracks/${Uri.encodeComponent(trackId)}/regenerate',
      decode: CreateSongRequestResponse.fromJson,
    );
  }

  Future<TrackDto> setTrackPinned(String trackId, bool isPinned) {
    return _send<TrackDto>(
      method: 'PATCH',
      path: '$_roomPath/tracks/${Uri.encodeComponent(trackId)}/pin',
      body: <String, dynamic>{'is_pinned': isPinned},
      decode: TrackDto.fromJson,
    );
  }

  Future<RoomSnapshotDto> skip() {
    return _send<RoomSnapshotDto>(
      method: 'POST',
      path: '$_roomPath/playback/skip',
      decode: RoomSnapshotDto.fromJson,
    );
  }

  Future<RoomSnapshotDto> pause() {
    return _send<RoomSnapshotDto>(
      method: 'POST',
      path: '$_roomPath/playback/pause',
      decode: RoomSnapshotDto.fromJson,
    );
  }

  Future<RoomSnapshotDto> resume() {
    return _send<RoomSnapshotDto>(
      method: 'POST',
      path: '$_roomPath/playback/resume',
      decode: RoomSnapshotDto.fromJson,
    );
  }

  Future<MicLeaseDto> acquireMic() {
    return _send<MicLeaseDto>(
      method: 'POST',
      path: '$_roomPath/mic/acquire',
      decode: MicLeaseDto.fromJson,
    );
  }

  /// Alias used by microphone controllers.
  Future<MicLeaseDto> acquireMicLease() => acquireMic();

  Future<OkResponse> releaseMic() {
    return _send<OkResponse>(
      method: 'POST',
      path: '$_roomPath/mic/release',
      decode: OkResponse.fromJson,
    );
  }

  /// Alias used by microphone controllers.
  Future<OkResponse> releaseMicLease() => releaseMic();

  /// Creates or returns the anonymous session's experimental 1v1 private room.
  Future<CreatePrivateRoomResponse> createOrGetPrivateRoom() {
    return _send<CreatePrivateRoomResponse>(
      method: 'POST',
      path: '/api/v1/private-rooms',
      decode: CreatePrivateRoomResponse.fromJson,
    );
  }

  /// Updates audio / ambient / persona / sleep timer settings for this room.
  Future<RoomSnapshotDto> updateRoomSettings(RoomSettingsPatch patch) {
    return _send<RoomSnapshotDto>(
      method: 'PATCH',
      path: '$_roomPath/settings',
      body: patch.toJson(),
      decode: RoomSnapshotDto.fromJson,
    );
  }

  /// Closes the current private room owned by this session.
  Future<OkResponse> deletePrivateRoom() {
    return _send<OkResponse>(
      method: 'DELETE',
      path: _roomPath,
      decode: OkResponse.fromJson,
    );
  }

  void close() {
    dio.close();
  }
}
