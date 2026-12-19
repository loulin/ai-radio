import 'json_reader.dart';

/// Wire values mirror the control-plane DTOs in `web/src/types/radio.ts`.

enum PlaybackState {
  idle('idle'),
  playing('playing'),
  djHolding('dj_holding'),
  paused('paused');

  const PlaybackState(this.wire);
  final String wire;

  static const Map<String, PlaybackState> byWire = {
    'idle': PlaybackState.idle,
    'playing': PlaybackState.playing,
    'dj_holding': PlaybackState.djHolding,
    'paused': PlaybackState.paused,
  };

  static PlaybackState parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum TrackAudioStatus {
  pending('pending'),
  available('available'),
  evicted('evicted');

  const TrackAudioStatus(this.wire);
  final String wire;

  static const Map<String, TrackAudioStatus> byWire = {
    'pending': TrackAudioStatus.pending,
    'available': TrackAudioStatus.available,
    'evicted': TrackAudioStatus.evicted,
  };

  static TrackAudioStatus parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum WaitPolicy {
  wait('wait'),
  oldFirst('old_first');

  const WaitPolicy(this.wire);
  final String wire;

  static const Map<String, WaitPolicy> byWire = {
    'wait': WaitPolicy.wait,
    'old_first': WaitPolicy.oldFirst,
  };

  static WaitPolicy parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum SongRequestStatus {
  queued('queued'),
  generating('generating'),
  ready('ready'),
  playing('playing'),
  played('played'),
  cancelled('cancelled'),
  failed('failed');

  const SongRequestStatus(this.wire);
  final String wire;

  static const Map<String, SongRequestStatus> byWire = {
    'queued': SongRequestStatus.queued,
    'generating': SongRequestStatus.generating,
    'ready': SongRequestStatus.ready,
    'playing': SongRequestStatus.playing,
    'played': SongRequestStatus.played,
    'cancelled': SongRequestStatus.cancelled,
    'failed': SongRequestStatus.failed,
  };

  static SongRequestStatus parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);

  bool get isActive =>
      this == SongRequestStatus.queued || this == SongRequestStatus.generating;
}

enum DjState {
  idle('idle'),
  listening('listening'),
  thinking('thinking'),
  speaking('speaking');

  const DjState(this.wire);
  final String wire;

  static const Map<String, DjState> byWire = {
    'idle': DjState.idle,
    'listening': DjState.listening,
    'thinking': DjState.thinking,
    'speaking': DjState.speaking,
  };

  static DjState parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum PlayQueueItemType {
  requested('requested'),
  cachedFallback('cached_fallback'),
  replay('replay'),
  autofill('autofill');

  const PlayQueueItemType(this.wire);
  final String wire;

  static const Map<String, PlayQueueItemType> byWire = {
    'requested': PlayQueueItemType.requested,
    'cached_fallback': PlayQueueItemType.cachedFallback,
    'replay': PlayQueueItemType.replay,
    'autofill': PlayQueueItemType.autofill,
  };

  static PlayQueueItemType parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum PlayQueueItemStatus {
  queued('queued'),
  playing('playing'),
  played('played'),
  skipped('skipped');

  const PlayQueueItemStatus(this.wire);
  final String wire;

  static const Map<String, PlayQueueItemStatus> byWire = {
    'queued': PlayQueueItemStatus.queued,
    'playing': PlayQueueItemStatus.playing,
    'played': PlayQueueItemStatus.played,
    'skipped': PlayQueueItemStatus.skipped,
  };

  static PlayQueueItemStatus parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum RequestSourceType {
  voice('voice'),
  text('text'),
  regenerate('regenerate'),
  autofill('autofill');

  const RequestSourceType(this.wire);
  final String wire;

  static const Map<String, RequestSourceType> byWire = {
    'voice': RequestSourceType.voice,
    'text': RequestSourceType.text,
    'regenerate': RequestSourceType.regenerate,
    'autofill': RequestSourceType.autofill,
  };

  static RequestSourceType parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum RoomMode {
  public('public'),
  private('private');

  const RoomMode(this.wire);
  final String wire;

  static const Map<String, RoomMode> byWire = {
    'public': RoomMode.public,
    'private': RoomMode.private,
  };

  static RoomMode parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum CreateSongRequestOutcome {
  cacheHit('cache_hit'),
  queued('queued');

  const CreateSongRequestOutcome(this.wire);
  final String wire;

  static const Map<String, CreateSongRequestOutcome> byWire = {
    'cache_hit': CreateSongRequestOutcome.cacheHit,
    'queued': CreateSongRequestOutcome.queued,
  };

  static CreateSongRequestOutcome parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}

enum PlayCachedInsertedAs {
  playing('playing'),
  next('next');

  const PlayCachedInsertedAs(this.wire);
  final String wire;

  static const Map<String, PlayCachedInsertedAs> byWire = {
    'playing': PlayCachedInsertedAs.playing,
    'next': PlayCachedInsertedAs.next,
  };

  static PlayCachedInsertedAs parse(Object? value, String path) =>
      enumFromWireValue(value, path, byWire);
}
