/// Shared JSON fixtures for core data-layer tests. No network is involved.
library;

Map<String, dynamic> stationJson() => <String, dynamic>{
  'id': 'station-1',
  'slug': 'midnight-fm',
  'name': 'Midnight FM',
  'dj_persona': '暖暖',
  'dj_voice': 'warm-female',
  'default_bpm': 82,
  'default_key': 'C major',
  'default_duration_sec': 60,
};

Map<String, dynamic> trackJson({
  String id = 'track-current',
  int trackNo = 104,
  String title = '雨夜末班车',
  String audioStatus = 'available',
  bool isPinned = false,
  int durationSec = 120,
  String? lastPlayedAt = '2026-12-15T10:00:00.000Z',
  String createdAt = '2026-12-15T09:00:00.000Z',
}) => <String, dynamic>{
  'id': id,
  'track_no': trackNo,
  'station_id': 'station-1',
  'title': title,
  'caption': '城市民谣',
  'lyrics': null,
  'vocal_style': '轻柔女声',
  'language': 'zh',
  'tags': <String>['民谣', '雨夜'],
  'duration_sec': durationSec,
  'bpm': 82,
  'musical_key': 'C major',
  'audio_status': audioStatus,
  'storage_key': 'tracks/$id.mp3',
  'is_pinned': isPinned,
  'play_count': 3,
  'last_played_at': lastPlayedAt,
  'created_at': createdAt,
};

Map<String, dynamic> requestJson({
  String id = 'req-1',
  String status = 'queued',
  int? queuePosition = 1,
  int? etaSeconds = 42,
  String waitPolicy = 'wait',
  String sourceType = 'text',
  String requesterSessionId = 'session-1',
  String? resultTrackId,
  int priority = 90,
  String prompt = '雨夜里的城市民谣，轻柔女声',
  String createdAt = '2026-12-15T10:01:00.000Z',
}) => <String, dynamic>{
  'id': id,
  'room_id': 'room-1',
  'requester_session_id': requesterSessionId,
  'source_type': sourceType,
  'prompt': prompt,
  'lyrics': null,
  'vocal_style': '轻柔女声',
  'language': 'zh',
  'target_duration_sec': 60,
  'wait_policy': waitPolicy,
  'status': status,
  'priority': priority,
  'queue_position': queuePosition,
  'eta_seconds': etaSeconds,
  'result_track_id': resultTrackId,
  'created_at': createdAt,
};

Map<String, dynamic> queueItemJson({
  String id = 'queue-item-1',
  Map<String, dynamic>? track,
  String itemType = 'requested',
  String status = 'queued',
  int position = 0,
  String? songRequestId = 'req-1',
  String? enqueuedBySessionId = 'session-1',
}) => <String, dynamic>{
  'id': id,
  'track': track ?? trackJson(id: 'track-next', trackNo: 105, title: '下一首'),
  'song_request_id': songRequestId,
  'item_type': itemType,
  'status': status,
  'position': position,
  'enqueued_by_session_id': enqueuedBySessionId,
};

Map<String, dynamic> snapshotJson({
  int version = 1,
  String playbackState = 'playing',
  Map<String, dynamic>? currentTrack,
  Map<String, dynamic>? nextTrack,
  List<Map<String, dynamic>>? playQueue,
  List<Map<String, dynamic>>? generationQueue,
  Map<String, dynamic>? mic,
  int elapsedSeconds = 10,
  int listenerCount = 1284,
  String? playbackStartedAt = '2026-12-15T10:00:00.000Z',
  String? currentItemType = 'requested',
}) => <String, dynamic>{
  'id': 'room-1',
  'slug': 'main',
  'name': 'Midnight FM',
  'mode': 'public',
  'version': version,
  'station': stationJson(),
  'playback_state': playbackState,
  'current_track': currentTrack ?? trackJson(),
  'current_item_type': currentItemType,
  'playback_started_at': playbackStartedAt,
  'elapsed_seconds': elapsedSeconds,
  'next_track':
      nextTrack ?? trackJson(id: 'track-next', trackNo: 105, title: '下一首'),
  'play_queue': playQueue ?? <Map<String, dynamic>>[queueItemJson()],
  'generation_queue': generationQueue ?? <Map<String, dynamic>>[requestJson()],
  'mic':
      mic ?? <String, dynamic>{'holder_session_id': null, 'expires_at': null},
  'listener_count': listenerCount,
};

Map<String, dynamic> envelopeJson(
  String event,
  Object? payload, {
  int version = 1,
  String roomId = 'room-1',
  String timestamp = '2026-12-16T00:00:00.000Z',
}) => <String, dynamic>{
  'event': event,
  'room_id': roomId,
  'version': version,
  'timestamp': timestamp,
  'payload': payload,
};

Map<String, dynamic> createQueuedResponseJson() => <String, dynamic>{
  'outcome': 'queued',
  'request': requestJson(),
  'similar_tracks': <Map<String, dynamic>>[
    trackJson(id: 'track-similar', trackNo: 106),
  ],
  'radio_state_brief': <String, dynamic>{
    'playback_state': 'playing',
    'current_track_title': '雨夜末班车',
    'current_track_remaining_sec': 110,
    'next_track_title': '下一首',
    'generation_queue_length': 1,
    'next_eta_seconds': 42,
  },
};

Map<String, dynamic> createCacheHitResponseJson() => <String, dynamic>{
  'outcome': 'cache_hit',
  'reused_track': trackJson(id: 'track-cached', trackNo: 99),
  'similar_tracks': <Map<String, dynamic>>[],
};

Map<String, dynamic> snapshotWith({
  required Map<String, dynamic> snapshot,
  Map<String, dynamic> Function(Map<String, dynamic>)? edit,
}) {
  final copy = <String, dynamic>{
    for (final entry in snapshot.entries)
      entry.key: entry.value is Map<String, dynamic>
          ? Map<String, dynamic>.from(entry.value as Map<String, dynamic>)
          : entry.value is List
          ? List<dynamic>.from(entry.value as List<dynamic>)
          : entry.value,
  };
  return edit == null ? copy : edit(copy);
}
