import 'json_reader.dart';

/// Station metadata embedded in a room snapshot.
class StationDto {
  const StationDto({
    required this.id,
    required this.slug,
    required this.name,
    required this.djPersona,
    required this.djVoice,
    required this.defaultBpm,
    required this.defaultKey,
    required this.defaultDurationSec,
  });

  factory StationDto.fromJson(Object? json) {
    const path = 'StationDto';
    final map = asJsonObject(json, path);
    return StationDto(
      id: readString(map, 'id', path),
      slug: readString(map, 'slug', path),
      name: readString(map, 'name', path),
      djPersona: readString(map, 'dj_persona', path),
      djVoice: readString(map, 'dj_voice', path),
      defaultBpm: readInt(map, 'default_bpm', path),
      defaultKey: readString(map, 'default_key', path),
      defaultDurationSec: readInt(map, 'default_duration_sec', path),
    );
  }

  final String id;
  final String slug;
  final String name;
  final String djPersona;
  final String djVoice;
  final int defaultBpm;
  final String defaultKey;
  final int defaultDurationSec;
}
