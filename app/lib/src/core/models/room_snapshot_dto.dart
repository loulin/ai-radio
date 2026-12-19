import 'enums.dart';
import 'json_reader.dart';
import 'mic_state_dto.dart';
import 'play_queue_item_dto.dart';
import 'room_settings_dto.dart';
import 'song_request_dto.dart';
import 'station_dto.dart';
import 'track_dto.dart';

const Object _unsetRoomValue = Object();

/// The single authoritative room snapshot returned by GET /state and WS.
class RoomSnapshotDto {
  RoomSnapshotDto({
    required this.id,
    required this.slug,
    required this.name,
    required this.mode,
    required this.version,
    required this.station,
    required this.playbackState,
    required this.currentTrack,
    required this.currentItemType,
    required this.playbackStartedAt,
    required this.elapsedSeconds,
    required this.nextTrack,
    required List<PlayQueueItemDto> playQueue,
    required List<SongRequestDto> generationQueue,
    required this.mic,
    required this.listenerCount,
    this.ownerSessionId,
    this.settings,
  }) : playQueue = List<PlayQueueItemDto>.unmodifiable(playQueue),
       generationQueue = List<SongRequestDto>.unmodifiable(generationQueue);

  factory RoomSnapshotDto.fromJson(Object? json) {
    const path = 'RoomSnapshotDto';
    final map = asJsonObject(json, path);
    final rawSettings = map['settings'];
    return RoomSnapshotDto(
      id: readString(map, 'id', path),
      slug: readString(map, 'slug', path),
      name: readString(map, 'name', path),
      mode: RoomMode.parse(readRequired(map, 'mode', path), '$path.mode'),
      version: readInt(map, 'version', path),
      station: StationDto.fromJson(readRequired(map, 'station', path)),
      playbackState: PlaybackState.parse(
        readRequired(map, 'playback_state', path),
        '$path.playback_state',
      ),
      currentTrack: _nullableTrack(map, 'current_track', path),
      currentItemType: _nullableItemType(map, 'current_item_type', path),
      playbackStartedAt: readNullableDateTime(map, 'playback_started_at', path),
      elapsedSeconds: readInt(map, 'elapsed_seconds', path),
      nextTrack: _nullableTrack(map, 'next_track', path),
      playQueue: _parseList(map, 'play_queue', path, PlayQueueItemDto.fromJson),
      generationQueue: _parseList(
        map,
        'generation_queue',
        path,
        SongRequestDto.fromJson,
      ),
      mic: MicStateDto.fromJson(readRequired(map, 'mic', path)),
      listenerCount: readInt(map, 'listener_count', path),
      ownerSessionId: map.containsKey('owner_session_id')
          ? readNullableString(map, 'owner_session_id', path)
          : null,
      settings: rawSettings == null ? null : RoomSettingsDto.fromJson(rawSettings),
    );
  }

  final String id;
  final String slug;
  final String name;
  final RoomMode mode;
  final int version;
  final StationDto station;
  final PlaybackState playbackState;
  final TrackDto? currentTrack;
  final PlayQueueItemType? currentItemType;
  final DateTime? playbackStartedAt;
  final int elapsedSeconds;
  final TrackDto? nextTrack;
  final List<PlayQueueItemDto> playQueue;
  final List<SongRequestDto> generationQueue;
  final MicStateDto mic;
  final int listenerCount;
  final String? ownerSessionId;
  final RoomSettingsDto? settings;

  bool get isPlaying => playbackState == PlaybackState.playing;
  bool get hasCurrentTrack => currentTrack != null;
  bool get isPrivate => mode == RoomMode.private;

  /// Returns a copy with the given fields replaced.
  ///
  /// Nullable fields use a sentinel so callers can explicitly clear them by
  /// passing `null`.
  RoomSnapshotDto copyWith({
    String? id,
    String? slug,
    String? name,
    RoomMode? mode,
    int? version,
    StationDto? station,
    PlaybackState? playbackState,
    Object? currentTrack = _unsetRoomValue,
    Object? currentItemType = _unsetRoomValue,
    Object? playbackStartedAt = _unsetRoomValue,
    int? elapsedSeconds,
    Object? nextTrack = _unsetRoomValue,
    List<PlayQueueItemDto>? playQueue,
    List<SongRequestDto>? generationQueue,
    MicStateDto? mic,
    int? listenerCount,
    Object? ownerSessionId = _unsetRoomValue,
    Object? settings = _unsetRoomValue,
  }) {
    return RoomSnapshotDto(
      id: id ?? this.id,
      slug: slug ?? this.slug,
      name: name ?? this.name,
      mode: mode ?? this.mode,
      version: version ?? this.version,
      station: station ?? this.station,
      playbackState: playbackState ?? this.playbackState,
      currentTrack: identical(currentTrack, _unsetRoomValue)
          ? this.currentTrack
          : currentTrack as TrackDto?,
      currentItemType: identical(currentItemType, _unsetRoomValue)
          ? this.currentItemType
          : currentItemType as PlayQueueItemType?,
      playbackStartedAt: identical(playbackStartedAt, _unsetRoomValue)
          ? this.playbackStartedAt
          : playbackStartedAt as DateTime?,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      nextTrack: identical(nextTrack, _unsetRoomValue)
          ? this.nextTrack
          : nextTrack as TrackDto?,
      playQueue: playQueue ?? this.playQueue,
      generationQueue: generationQueue ?? this.generationQueue,
      mic: mic ?? this.mic,
      listenerCount: listenerCount ?? this.listenerCount,
      ownerSessionId: identical(ownerSessionId, _unsetRoomValue)
          ? this.ownerSessionId
          : ownerSessionId as String?,
      settings: identical(settings, _unsetRoomValue)
          ? this.settings
          : settings as RoomSettingsDto?,
    );
  }

  /// Replaces every embedded copy of [updated] (current, next and play queue).
  ///
  /// Used after PATCH /tracks/:id/pin, which returns the authoritative track
  /// but does not broadcast a new snapshot.
  RoomSnapshotDto replaceTrack(TrackDto updated) {
    TrackDto replace(TrackDto track) =>
        track.id == updated.id ? updated : track;
    return copyWith(
      currentTrack: currentTrack == null ? null : replace(currentTrack!),
      nextTrack: nextTrack == null ? null : replace(nextTrack!),
      playQueue: playQueue
          .map(
            (item) => item.track.id == updated.id
                ? item.copyWith(track: updated)
                : item,
          )
          .toList(),
    );
  }

  static TrackDto? _nullableTrack(
    Map<String, dynamic> map,
    String key,
    String path,
  ) {
    final value = readRequired(map, key, path);
    if (value == null) return null;
    return TrackDto.fromJson(value);
  }

  static PlayQueueItemType? _nullableItemType(
    Map<String, dynamic> map,
    String key,
    String path,
  ) {
    final value = readRequired(map, key, path);
    if (value == null) return null;
    return PlayQueueItemType.parse(value, '$path.$key');
  }

  static List<T> _parseList<T>(
    Map<String, dynamic> map,
    String key,
    String path,
    T Function(Object?) parse,
  ) {
    final values = readList(map, key, path);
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
}
