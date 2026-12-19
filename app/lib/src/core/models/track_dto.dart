import 'enums.dart';
import 'json_reader.dart';

/// A finished (or archived) track in the station library.
///
/// `trackNo` is the public sequence number rendered as `#104`; it is distinct
/// from a queue position.
class TrackDto {
  TrackDto({
    required this.id,
    required this.trackNo,
    required this.stationId,
    required this.title,
    required this.caption,
    required this.lyrics,
    required this.vocalStyle,
    required this.language,
    required List<String> tags,
    required this.durationSec,
    required this.bpm,
    required this.musicalKey,
    required this.audioStatus,
    required this.storageKey,
    required this.isPinned,
    required this.playCount,
    required this.lastPlayedAt,
    required this.createdAt,
  }) : tags = List<String>.unmodifiable(tags);

  factory TrackDto.fromJson(Object? json) {
    const path = 'TrackDto';
    final map = asJsonObject(json, path);
    final durationValue = parseNumValue(
      readRequired(map, 'duration_sec', path),
      '$path.duration_sec',
    );
    if (durationValue < 0) {
      throw FormatException(
        '$path.duration_sec: expected a non-negative number',
      );
    }
    return TrackDto(
      id: readString(map, 'id', path),
      trackNo: readInt(map, 'track_no', path),
      stationId: readString(map, 'station_id', path),
      title: readString(map, 'title', path),
      caption: readString(map, 'caption', path),
      lyrics: readNullableString(map, 'lyrics', path),
      vocalStyle: readNullableString(map, 'vocal_style', path),
      language: readString(map, 'language', path),
      tags: readStringList(map, 'tags', path),
      durationSec: durationValue.round(),
      bpm: readNullableInt(map, 'bpm', path),
      musicalKey: readNullableString(map, 'musical_key', path),
      audioStatus: TrackAudioStatus.parse(
        readRequired(map, 'audio_status', path),
        '$path.audio_status',
      ),
      storageKey: readNullableString(map, 'storage_key', path),
      isPinned: readBool(map, 'is_pinned', path),
      playCount: readInt(map, 'play_count', path),
      lastPlayedAt: readNullableDateTime(map, 'last_played_at', path),
      createdAt: readDateTime(map, 'created_at', path),
    );
  }

  final String id;
  final int trackNo;
  final String stationId;
  final String title;
  final String caption;
  final String? lyrics;
  final String? vocalStyle;
  final String language;
  final List<String> tags;
  final int durationSec;
  final int? bpm;
  final String? musicalKey;
  final TrackAudioStatus audioStatus;
  final String? storageKey;
  final bool isPinned;
  final int playCount;
  final DateTime? lastPlayedAt;
  final DateTime createdAt;

  TrackDto copyWith({bool? isPinned, int? playCount}) {
    return TrackDto(
      id: id,
      trackNo: trackNo,
      stationId: stationId,
      title: title,
      caption: caption,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language,
      tags: tags,
      durationSec: durationSec,
      bpm: bpm,
      musicalKey: musicalKey,
      audioStatus: audioStatus,
      storageKey: storageKey,
      isPinned: isPinned ?? this.isPinned,
      playCount: playCount ?? this.playCount,
      lastPlayedAt: lastPlayedAt,
      createdAt: createdAt,
    );
  }
}
