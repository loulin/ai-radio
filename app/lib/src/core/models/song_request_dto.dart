import 'enums.dart';
import 'json_reader.dart';

const Object _unsetSongRequestValue = Object();

/// A track request in the generation queue (or a historical request).
class SongRequestDto {
  const SongRequestDto({
    required this.id,
    required this.roomId,
    required this.requesterSessionId,
    required this.sourceType,
    required this.prompt,
    required this.lyrics,
    required this.vocalStyle,
    required this.language,
    required this.targetDurationSec,
    required this.waitPolicy,
    required this.status,
    required this.priority,
    required this.queuePosition,
    required this.etaSeconds,
    required this.resultTrackId,
    required this.createdAt,
  });

  factory SongRequestDto.fromJson(Object? json) {
    const path = 'SongRequestDto';
    final map = asJsonObject(json, path);
    return SongRequestDto(
      id: readString(map, 'id', path),
      roomId: readString(map, 'room_id', path),
      requesterSessionId: readString(map, 'requester_session_id', path),
      sourceType: RequestSourceType.parse(
        readRequired(map, 'source_type', path),
        '$path.source_type',
      ),
      prompt: readString(map, 'prompt', path),
      lyrics: readNullableString(map, 'lyrics', path),
      vocalStyle: readNullableString(map, 'vocal_style', path),
      language: readString(map, 'language', path),
      targetDurationSec: readInt(map, 'target_duration_sec', path),
      waitPolicy: WaitPolicy.parse(
        readRequired(map, 'wait_policy', path),
        '$path.wait_policy',
      ),
      status: SongRequestStatus.parse(
        readRequired(map, 'status', path),
        '$path.status',
      ),
      priority: readInt(map, 'priority', path),
      queuePosition: readNullableInt(map, 'queue_position', path),
      etaSeconds: readNullableInt(map, 'eta_seconds', path),
      resultTrackId: readNullableString(map, 'result_track_id', path),
      createdAt: readDateTime(map, 'created_at', path),
    );
  }

  final String id;
  final String roomId;
  final String requesterSessionId;
  final RequestSourceType sourceType;
  final String prompt;
  final String? lyrics;
  final String? vocalStyle;
  final String language;
  final int targetDurationSec;
  final WaitPolicy waitPolicy;
  final SongRequestStatus status;
  final int priority;
  final int? queuePosition;
  final int? etaSeconds;
  final String? resultTrackId;
  final DateTime createdAt;

  bool get isActive => status.isActive;
  bool isOwnedBy(String sessionId) => requesterSessionId == sessionId;

  SongRequestDto copyWith({
    WaitPolicy? waitPolicy,
    SongRequestStatus? status,
    int? priority,
    Object? queuePosition = _unsetSongRequestValue,
    Object? etaSeconds = _unsetSongRequestValue,
    Object? resultTrackId = _unsetSongRequestValue,
  }) {
    return SongRequestDto(
      id: id,
      roomId: roomId,
      requesterSessionId: requesterSessionId,
      sourceType: sourceType,
      prompt: prompt,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language,
      targetDurationSec: targetDurationSec,
      waitPolicy: waitPolicy ?? this.waitPolicy,
      status: status ?? this.status,
      priority: priority ?? this.priority,
      queuePosition: identical(queuePosition, _unsetSongRequestValue)
          ? this.queuePosition
          : queuePosition as int?,
      etaSeconds: identical(etaSeconds, _unsetSongRequestValue)
          ? this.etaSeconds
          : etaSeconds as int?,
      resultTrackId: identical(resultTrackId, _unsetSongRequestValue)
          ? this.resultTrackId
          : resultTrackId as String?,
      createdAt: createdAt,
    );
  }
}
