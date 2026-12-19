import 'enums.dart';
import 'json_reader.dart';
import 'room_snapshot_dto.dart';
import 'song_request_dto.dart';
import 'track_dto.dart';

List<T> _parseObjectList<T>(
  Object? value,
  String path,
  T Function(Object?) parse,
) {
  if (value is! List) {
    throw FormatException(
      '$path: expected a JSON array, got ${value.runtimeType}',
    );
  }
  final result = <T>[];
  for (var i = 0; i < value.length; i++) {
    try {
      result.add(parse(value[i]));
    } on FormatException catch (error) {
      throw FormatException('$path[$i]: ${error.message}');
    }
  }
  return result;
}

T? _optionalNested<T>(
  Map<String, dynamic> map,
  String key,
  String path,
  T Function(Object?) parse,
) {
  if (!map.containsKey(key)) return null;
  final value = map[key];
  if (value == null) return null;
  return parse(value);
}

/// Compact state returned by create/regenerate request endpoints.
class RadioStateBriefDto {
  const RadioStateBriefDto({
    required this.playbackState,
    required this.currentTrackTitle,
    required this.currentTrackRemainingSec,
    required this.nextTrackTitle,
    required this.generationQueueLength,
    required this.nextEtaSeconds,
  });

  factory RadioStateBriefDto.fromJson(Object? json) {
    const path = 'RadioStateBriefDto';
    final map = asJsonObject(json, path);
    return RadioStateBriefDto(
      playbackState: PlaybackState.parse(
        readRequired(map, 'playback_state', path),
        '$path.playback_state',
      ),
      currentTrackTitle: readNullableString(map, 'current_track_title', path),
      currentTrackRemainingSec: readNullableInt(
        map,
        'current_track_remaining_sec',
        path,
      ),
      nextTrackTitle: readNullableString(map, 'next_track_title', path),
      generationQueueLength: readInt(map, 'generation_queue_length', path),
      nextEtaSeconds: readNullableInt(map, 'next_eta_seconds', path),
    );
  }

  final PlaybackState playbackState;
  final String? currentTrackTitle;
  final int? currentTrackRemainingSec;
  final String? nextTrackTitle;
  final int generationQueueLength;
  final int? nextEtaSeconds;
}

/// Response of POST /requests and POST /tracks/:id/regenerate.
class CreateSongRequestResponse {
  CreateSongRequestResponse({
    required this.outcome,
    required this.request,
    required this.reusedTrack,
    required List<TrackDto> similarTracks,
    required this.radioStateBrief,
  }) : similarTracks = List<TrackDto>.unmodifiable(similarTracks);

  factory CreateSongRequestResponse.fromJson(Object? json) {
    const path = 'CreateSongRequestResponse';
    final map = asJsonObject(json, path);
    return CreateSongRequestResponse(
      outcome: CreateSongRequestOutcome.parse(
        readRequired(map, 'outcome', path),
        '$path.outcome',
      ),
      request: _optionalNested(map, 'request', path, SongRequestDto.fromJson),
      reusedTrack: _optionalNested(
        map,
        'reused_track',
        path,
        TrackDto.fromJson,
      ),
      similarTracks: _parseObjectList(
        readRequired(map, 'similar_tracks', path),
        '$path.similar_tracks',
        TrackDto.fromJson,
      ),
      radioStateBrief: _optionalNested(
        map,
        'radio_state_brief',
        path,
        RadioStateBriefDto.fromJson,
      ),
    );
  }

  final CreateSongRequestOutcome outcome;
  final SongRequestDto? request;
  final TrackDto? reusedTrack;
  final List<TrackDto> similarTracks;

  /// Present in the real service response; absent from older contract docs.
  final RadioStateBriefDto? radioStateBrief;
}

/// Response of PATCH /requests/:id/wait-policy.
///
/// The service returns the updated [request] as well as the fallback track;
/// the public contract only guaranteed `fallback_track`.
class SetWaitPolicyResponse {
  const SetWaitPolicyResponse({
    required this.request,
    required this.fallbackTrack,
  });

  factory SetWaitPolicyResponse.fromJson(Object? json) {
    const path = 'SetWaitPolicyResponse';
    final map = asJsonObject(json, path);
    return SetWaitPolicyResponse(
      request: _optionalNested(map, 'request', path, SongRequestDto.fromJson),
      fallbackTrack: _optionalNested(
        map,
        'fallback_track',
        path,
        TrackDto.fromJson,
      ),
    );
  }

  final SongRequestDto? request;
  final TrackDto? fallbackTrack;
}

/// Response of GET /tracks.
class TrackListResponse {
  TrackListResponse({required List<TrackDto> items, required this.total})
    : items = List<TrackDto>.unmodifiable(items);

  factory TrackListResponse.fromJson(Object? json) {
    const path = 'TrackListResponse';
    final map = asJsonObject(json, path);
    return TrackListResponse(
      items: _parseObjectList(
        readRequired(map, 'items', path),
        '$path.items',
        TrackDto.fromJson,
      ),
      total: readInt(map, 'total', path),
    );
  }

  final List<TrackDto> items;
  final int total;
}

/// Response of POST /play-cached.
class PlayCachedResponse {
  const PlayCachedResponse({required this.track, required this.insertedAs});

  factory PlayCachedResponse.fromJson(Object? json) {
    const path = 'PlayCachedResponse';
    final map = asJsonObject(json, path);
    return PlayCachedResponse(
      track: TrackDto.fromJson(readRequired(map, 'track', path)),
      insertedAs: PlayCachedInsertedAs.parse(
        readRequired(map, 'inserted_as', path),
        '$path.inserted_as',
      ),
    );
  }

  final TrackDto track;
  final PlayCachedInsertedAs insertedAs;
}

/// Response of POST /mic/acquire.
class MicLeaseDto {
  const MicLeaseDto({
    required this.micLeaseToken,
    required this.expiresAt,
    required this.roomId,
  });

  factory MicLeaseDto.fromJson(Object? json) {
    const path = 'MicLeaseDto';
    final map = asJsonObject(json, path);
    return MicLeaseDto(
      micLeaseToken: readString(map, 'mic_lease_token', path),
      expiresAt: readDateTime(map, 'expires_at', path),
      roomId: readString(map, 'room_id', path),
    );
  }

  final String micLeaseToken;
  final DateTime expiresAt;
  final String roomId;
}

/// Response of POST /api/v1/private-rooms.
class CreatePrivateRoomResponse {
  const CreatePrivateRoomResponse({required this.room, required this.created});

  factory CreatePrivateRoomResponse.fromJson(Object? json) {
    const path = 'CreatePrivateRoomResponse';
    final map = asJsonObject(json, path);
    return CreatePrivateRoomResponse(
      room: RoomSnapshotDto.fromJson(readRequired(map, 'room', path)),
      created: readBool(map, 'created', path),
    );
  }

  final RoomSnapshotDto room;
  final bool created;
}

/// Response of DELETE /requests/:id, DELETE /rooms/:slug and POST /mic/release.
class OkResponse {
  const OkResponse({required this.ok});

  factory OkResponse.fromJson(Object? json) {
    const path = 'OkResponse';
    final map = asJsonObject(json, path);
    return OkResponse(ok: readBool(map, 'ok', path));
  }

  final bool ok;
}

/// Problem-details body used by every non-2xx control-plane response.
class ProblemDetailsError {
  const ProblemDetailsError({
    required this.type,
    required this.title,
    required this.status,
    required this.detail,
    required this.code,
    required this.instance,
  });

  factory ProblemDetailsError.fromJson(Object? json) {
    const path = 'ProblemDetailsError';
    final map = asJsonObject(json, path);
    return ProblemDetailsError(
      type: readString(map, 'type', path),
      title: readString(map, 'title', path),
      status: readInt(map, 'status', path),
      detail: readString(map, 'detail', path),
      code: map.containsKey('code')
          ? readNullableString(map, 'code', path)
          : null,
      instance: map.containsKey('instance')
          ? readNullableString(map, 'instance', path)
          : null,
    );
  }

  final String type;
  final String title;
  final int status;
  final String detail;
  final String? code;
  final String? instance;
}
