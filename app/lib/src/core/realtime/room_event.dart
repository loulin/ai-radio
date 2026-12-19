import 'dart:convert';

import '../models/models.dart';

/// Decoded control-plane WebSocket event envelope.
///
/// All events carry the envelope metadata; subclasses carry the validated
/// payload. Unknown events and malformed frames return `null` from
/// [decodeRoomEvent] and are reported through the diagnostic callback.
sealed class RoomEvent {
  const RoomEvent({
    required this.roomId,
    required this.version,
    required this.timestamp,
  });

  final String roomId;
  final int version;
  final DateTime timestamp;

  String get eventName;
}

final class RoomSnapshotEvent extends RoomEvent {
  const RoomSnapshotEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.snapshot,
  });

  static const String event = 'room.snapshot';

  final RoomSnapshotDto snapshot;

  @override
  String get eventName => event;
}

/// Full authoritative room snapshot pushed when private-room soundstage or
/// persona settings change (REST PATCH or a voice tool).
final class RoomStateEvent extends RoomEvent {
  const RoomStateEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.snapshot,
  });

  static const String event = 'room.state';

  final RoomSnapshotDto snapshot;

  @override
  String get eventName => event;
}

final class PlaybackChangedEvent extends RoomEvent {
  const PlaybackChangedEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.playbackState,
    required this.currentTrack,
    required this.playbackStartedAt,
    required this.nextTrack,
  });

  static const String event = 'playback.changed';

  final PlaybackState playbackState;
  final TrackDto? currentTrack;
  final DateTime? playbackStartedAt;
  final TrackDto? nextTrack;

  @override
  String get eventName => event;
}

final class QueueUpdatedEvent extends RoomEvent {
  QueueUpdatedEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required List<PlayQueueItemDto> playQueue,
    required List<SongRequestDto> generationQueue,
  }) : playQueue = List<PlayQueueItemDto>.unmodifiable(playQueue),
       generationQueue = List<SongRequestDto>.unmodifiable(generationQueue);

  static const String event = 'queue.updated';

  final List<PlayQueueItemDto> playQueue;
  final List<SongRequestDto> generationQueue;

  @override
  String get eventName => event;
}

final class RequestStatusChangedEvent extends RoomEvent {
  const RequestStatusChangedEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.requestId,
    required this.status,
    required this.etaSeconds,
    required this.hasEtaSeconds,
    required this.resultTrackId,
    required this.resultTrack,
  });

  static const String event = 'request.status_changed';

  final String requestId;
  final SongRequestStatus status;
  final int? etaSeconds;

  /// Whether the payload contained an explicit `eta_seconds` field.
  final bool hasEtaSeconds;
  final String? resultTrackId;
  final TrackDto? resultTrack;

  @override
  String get eventName => event;
}

final class RoomMicChangedEvent extends RoomEvent {
  const RoomMicChangedEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.holderSessionId,
    required this.expiresAt,
  });

  static const String event = 'room.mic_changed';

  final String? holderSessionId;
  final DateTime? expiresAt;

  @override
  String get eventName => event;
}

final class DjStatusChangedEvent extends RoomEvent {
  const DjStatusChangedEvent({
    required super.roomId,
    required super.version,
    required super.timestamp,
    required this.djState,
    required this.transcript,
  });

  static const String event = 'dj.status_changed';

  final DjState djState;
  final String transcript;

  @override
  String get eventName => event;
}

/// Decodes one WebSocket frame into a typed [RoomEvent].
///
/// Returns null (and reports through [onDiagnostic]) for unknown event names,
/// invalid JSON, missing fields, wrong types and invalid enum values. A
/// malformed frame never throws into the socket subscription.
RoomEvent? decodeRoomEvent(
  Object? frame, {
  void Function(String message)? onDiagnostic,
}) {
  void report(String message) => onDiagnostic?.call(message);

  try {
    final decoded = _decodeFrame(frame);
    final map = asJsonObject(decoded, 'roomEvent');
    final eventName = readString(map, 'event', 'roomEvent');
    final roomId = readString(map, 'room_id', 'roomEvent');
    final version = readInt(map, 'version', 'roomEvent');
    final timestamp = readDateTime(map, 'timestamp', 'roomEvent');
    final payload = asJsonObject(
      readRequired(map, 'payload', 'roomEvent'),
      'roomEvent.payload',
    );
    const path = 'roomEvent.payload';

    switch (eventName) {
      case RoomSnapshotEvent.event:
        return RoomSnapshotEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          snapshot: RoomSnapshotDto.fromJson(payload),
        );
      case RoomStateEvent.event:
        return RoomStateEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          snapshot: RoomSnapshotDto.fromJson(payload),
        );
      case PlaybackChangedEvent.event:
        final startedAt = _readPlaybackStartedAt(payload, path);
        return PlaybackChangedEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          playbackState: PlaybackState.parse(
            readRequired(payload, 'playback_state', path),
            '$path.playback_state',
          ),
          currentTrack: _readNullableTrack(payload, 'current_track', path),
          playbackStartedAt: startedAt,
          nextTrack: _readNullableTrack(payload, 'next_track', path),
        );
      case QueueUpdatedEvent.event:
        return QueueUpdatedEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          playQueue: _readObjectList(
            payload,
            'play_queue',
            path,
            PlayQueueItemDto.fromJson,
          ),
          generationQueue: _readObjectList(
            payload,
            'generation_queue',
            path,
            SongRequestDto.fromJson,
          ),
        );
      case RequestStatusChangedEvent.event:
        final requestId = readString(payload, 'request_id', path);
        final status = SongRequestStatus.parse(
          readRequired(payload, 'status', path),
          '$path.status',
        );
        final hasEta = payload.containsKey('eta_seconds');
        final etaSeconds = hasEta
            ? readNullableInt(payload, 'eta_seconds', path)
            : null;
        TrackDto? resultTrack;
        String? resultTrackId;
        if (payload.containsKey('result_track_id')) {
          resultTrackId = readNullableString(payload, 'result_track_id', path);
        }
        if (payload.containsKey('result_track')) {
          final rawResult = payload['result_track'];
          if (rawResult is String) {
            resultTrackId ??= rawResult;
          } else if (rawResult != null) {
            resultTrack = TrackDto.fromJson(rawResult);
            resultTrackId = resultTrack.id;
          }
        }
        return RequestStatusChangedEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          requestId: requestId,
          status: status,
          etaSeconds: etaSeconds,
          hasEtaSeconds: hasEta,
          resultTrackId: resultTrackId,
          resultTrack: resultTrack,
        );
      case RoomMicChangedEvent.event:
        return RoomMicChangedEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          holderSessionId: readNullableString(
            payload,
            'mic_holder_session_id',
            path,
          ),
          expiresAt: readNullableDateTime(payload, 'expires_at', path),
        );
      case DjStatusChangedEvent.event:
        return DjStatusChangedEvent(
          roomId: roomId,
          version: version,
          timestamp: timestamp,
          djState: DjState.parse(
            readRequired(payload, 'dj_state', path),
            '$path.dj_state',
          ),
          transcript: readString(payload, 'transcript', path),
        );
      default:
        report('Ignoring unknown room event "$eventName"');
        return null;
    }
  } on FormatException catch (error) {
    report('Dropping malformed room event: ${error.message}');
    return null;
  } catch (error) {
    report('Dropping malformed room event: $error');
    return null;
  }
}

Object? _decodeFrame(Object? frame) {
  if (frame is String) return jsonDecode(frame);
  if (frame is List<int>) return jsonDecode(utf8.decode(frame));
  if (frame is Map) return frame;
  throw FormatException(
    'Unsupported WebSocket frame type: ${frame.runtimeType}',
  );
}

DateTime? _readPlaybackStartedAt(Map<String, dynamic> payload, String path) {
  // The service broadcasts the field as `started_at` (the DTO / contract docs
  // call it `playback_started_at`). Prefer the real wire field, but accept the
  // documented spelling as a compatibility fallback.
  if (payload.containsKey('started_at')) {
    return readNullableDateTime(payload, 'started_at', path);
  }
  if (payload.containsKey('playback_started_at')) {
    return readNullableDateTime(payload, 'playback_started_at', path);
  }
  throw FormatException('$path.started_at is required');
}

TrackDto? _readNullableTrack(
  Map<String, dynamic> payload,
  String key,
  String path,
) {
  final value = readRequired(payload, key, path);
  if (value == null) return null;
  return TrackDto.fromJson(value);
}

List<T> _readObjectList<T>(
  Map<String, dynamic> payload,
  String key,
  String path,
  T Function(Object?) parse,
) {
  final values = readList(payload, key, path);
  final result = <T>[];
  for (var i = 0; i < values.length; i++) {
    try {
      result.add(parse(values[i]));
    } on FormatException catch (error) {
      throw FormatException('$path.$key[$i]: ${error.message}');
    }
  }
  return result;
}
