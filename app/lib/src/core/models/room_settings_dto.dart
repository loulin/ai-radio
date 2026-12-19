import 'package:flutter/foundation.dart';

import 'json_reader.dart';

/// Local ambient soundscape presets for a private room.
enum AmbientSoundPreset {
  none('none', '关闭'),
  rain('rain', '窗外雨声'),
  cafe('cafe', '深夜咖啡馆'),
  train('train', '夜行列车'),
  whiteNoise('white_noise', '柔白噪音');

  const AmbientSoundPreset(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static AmbientSoundPreset parseOrDefault(Object? value) {
    if (value is String) {
      for (final preset in AmbientSoundPreset.values) {
        if (preset.wireValue == value) return preset;
      }
    }
    return AmbientSoundPreset.none;
  }
}

/// AI DJ persona presets available inside a private room.
enum PersonaPreset {
  lateNightCompanion('late_night_companion', '深夜树洞'),
  casualFriend('casual_friend', '轻松搭子'),
  focusBuddy('focus_buddy', '专注自习'),
  sleepWhisper('sleep_whisper', '温柔哄睡');

  const PersonaPreset(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static PersonaPreset parseOrDefault(Object? value) {
    if (value is String) {
      for (final preset in PersonaPreset.values) {
        if (preset.wireValue == value) return preset;
      }
    }
    return PersonaPreset.lateNightCompanion;
  }
}

/// Per-room audio and companion settings for a 1v1 private room.
@immutable
class RoomSettingsDto {
  const RoomSettingsDto({
    required this.musicVolume,
    required this.djVolume,
    required this.duckingDb,
    required this.ambientSound,
    required this.ambientVolume,
    required this.djVoice,
    required this.personaPreset,
    required this.sleepTimerEndsAt,
  });

  static const RoomSettingsDto defaults = RoomSettingsDto(
    musicVolume: 0.75,
    djVolume: 1.0,
    duckingDb: -14.0,
    ambientSound: AmbientSoundPreset.none,
    ambientVolume: 0.3,
    djVoice: null,
    personaPreset: PersonaPreset.lateNightCompanion,
    sleepTimerEndsAt: null,
  );

  factory RoomSettingsDto.fromJson(Object? json) {
    const path = 'RoomSettingsDto';
    final map = asJsonObject(json, path);
    final rawMusic = map['music_volume'];
    final rawDj = map['dj_volume'];
    final rawDuck = map['ducking_db'];
    final rawAmbientVol = map['ambient_volume'];

    return RoomSettingsDto(
      musicVolume: rawMusic is num
          ? rawMusic.toDouble().clamp(0.0, 1.0)
          : defaults.musicVolume,
      djVolume: rawDj is num
          ? rawDj.toDouble().clamp(0.0, 1.0)
          : defaults.djVolume,
      duckingDb: rawDuck is num
          ? rawDuck.toDouble().clamp(-30.0, 0.0)
          : defaults.duckingDb,
      ambientSound: AmbientSoundPreset.parseOrDefault(map['ambient_sound']),
      ambientVolume: rawAmbientVol is num
          ? rawAmbientVol.toDouble().clamp(0.0, 1.0)
          : defaults.ambientVolume,
      djVoice: map.containsKey('dj_voice')
          ? readNullableString(map, 'dj_voice', path)
          : null,
      personaPreset: PersonaPreset.parseOrDefault(map['persona_preset']),
      sleepTimerEndsAt: map.containsKey('sleep_timer_ends_at')
          ? readNullableDateTime(map, 'sleep_timer_ends_at', path)
          : null,
    );
  }

  final double musicVolume;
  final double djVolume;
  final double duckingDb;
  final AmbientSoundPreset ambientSound;
  final double ambientVolume;
  final String? djVoice;
  final PersonaPreset personaPreset;
  final DateTime? sleepTimerEndsAt;

  RoomSettingsDto copyWith({
    double? musicVolume,
    double? djVolume,
    double? duckingDb,
    AmbientSoundPreset? ambientSound,
    double? ambientVolume,
    String? djVoice,
    bool clearDjVoice = false,
    PersonaPreset? personaPreset,
    DateTime? sleepTimerEndsAt,
    bool clearSleepTimer = false,
  }) {
    return RoomSettingsDto(
      musicVolume: musicVolume ?? this.musicVolume,
      djVolume: djVolume ?? this.djVolume,
      duckingDb: duckingDb ?? this.duckingDb,
      ambientSound: ambientSound ?? this.ambientSound,
      ambientVolume: ambientVolume ?? this.ambientVolume,
      djVoice: clearDjVoice ? null : (djVoice ?? this.djVoice),
      personaPreset: personaPreset ?? this.personaPreset,
      sleepTimerEndsAt: clearSleepTimer
          ? null
          : (sleepTimerEndsAt ?? this.sleepTimerEndsAt),
    );
  }
}

/// Partial update payload for `PATCH /api/v1/rooms/:roomSlug/settings`.
@immutable
class RoomSettingsPatch {
  const RoomSettingsPatch({
    this.musicVolume,
    this.djVolume,
    this.duckingDb,
    this.ambientSound,
    this.ambientVolume,
    this.djVoice,
    this.clearDjVoice = false,
    this.personaPreset,
    this.sleepTimerMinutes,
  });

  final double? musicVolume;
  final double? djVolume;
  final double? duckingDb;
  final AmbientSoundPreset? ambientSound;
  final double? ambientVolume;
  final String? djVoice;
  final bool clearDjVoice;
  final PersonaPreset? personaPreset;

  /// `0` cancels the timer; positive integer sets timer N minutes from now.
  final int? sleepTimerMinutes;

  Map<String, Object?> toJson() {
    final body = <String, Object?>{};
    if (musicVolume != null) body['music_volume'] = musicVolume;
    if (djVolume != null) body['dj_volume'] = djVolume;
    if (duckingDb != null) body['ducking_db'] = duckingDb;
    if (ambientSound != null) body['ambient_sound'] = ambientSound!.wireValue;
    if (ambientVolume != null) body['ambient_volume'] = ambientVolume;
    if (clearDjVoice) {
      body['dj_voice'] = null;
    } else if (djVoice != null) {
      body['dj_voice'] = djVoice;
    }
    if (personaPreset != null) {
      body['persona_preset'] = personaPreset!.wireValue;
    }
    if (sleepTimerMinutes != null) {
      body['sleep_timer_minutes'] = sleepTimerMinutes;
    }
    return body;
  }
}
