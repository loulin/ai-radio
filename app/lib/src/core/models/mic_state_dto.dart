import 'json_reader.dart';

/// Microphone lease currently visible in the room snapshot.
class MicStateDto {
  const MicStateDto({required this.holderSessionId, required this.expiresAt});

  factory MicStateDto.fromJson(Object? json) {
    const path = 'MicStateDto';
    final map = asJsonObject(json, path);
    return MicStateDto(
      holderSessionId: readNullableString(map, 'holder_session_id', path),
      expiresAt: readNullableDateTime(map, 'expires_at', path),
    );
  }

  static const MicStateDto empty = MicStateDto(
    holderSessionId: null,
    expiresAt: null,
  );

  final String? holderSessionId;
  final DateTime? expiresAt;

  /// Whether the lease is still active at [now].
  bool isOccupiedAt(DateTime now) {
    final holder = holderSessionId;
    final expiry = expiresAt;
    return holder != null && expiry != null && expiry.isAfter(now);
  }

  /// Whether [sessionId] currently holds a live lease at [now].
  bool isHeldBy(String sessionId, DateTime now) =>
      holderSessionId == sessionId && isOccupiedAt(now);
}
