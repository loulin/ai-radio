import 'enums.dart';
import 'json_reader.dart';
import 'track_dto.dart';

/// One item in the play queue ("将响起").
class PlayQueueItemDto {
  const PlayQueueItemDto({
    required this.id,
    required this.track,
    required this.songRequestId,
    required this.itemType,
    required this.status,
    required this.position,
    required this.enqueuedBySessionId,
  });

  factory PlayQueueItemDto.fromJson(Object? json) {
    const path = 'PlayQueueItemDto';
    final map = asJsonObject(json, path);
    return PlayQueueItemDto(
      id: readString(map, 'id', path),
      track: TrackDto.fromJson(readRequired(map, 'track', path)),
      songRequestId: readNullableString(map, 'song_request_id', path),
      itemType: PlayQueueItemType.parse(
        readRequired(map, 'item_type', path),
        '$path.item_type',
      ),
      status: PlayQueueItemStatus.parse(
        readRequired(map, 'status', path),
        '$path.status',
      ),
      position: readInt(map, 'position', path),
      enqueuedBySessionId: readNullableString(
        map,
        'enqueued_by_session_id',
        path,
      ),
    );
  }

  final String id;
  final TrackDto track;
  final String? songRequestId;
  final PlayQueueItemType itemType;
  final PlayQueueItemStatus status;
  final int position;
  final String? enqueuedBySessionId;

  PlayQueueItemDto copyWith({TrackDto? track}) {
    return PlayQueueItemDto(
      id: id,
      track: track ?? this.track,
      songRequestId: songRequestId,
      itemType: itemType,
      status: status,
      position: position,
      enqueuedBySessionId: enqueuedBySessionId,
    );
  }
}
