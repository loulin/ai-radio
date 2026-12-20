import 'dart:async';

/// Events emitted by a [TimelineAudioPort] implementation.
enum TimelineAudioEventType { playing, paused, completed, stopped, error }

/// A media command was superseded before it could take effect. Unlike a player
/// failure this must not be surfaced as an error or treated as success.
class TimelineAudioCancelled implements Exception {
  const TimelineAudioCancelled([this.operation = 'media command']);

  final String operation;

  @override
  String toString() => 'TimelineAudioCancelled($operation)';
}

class TimelineAudioEvent {
  const TimelineAudioEvent(this.type, {this.message});

  final TimelineAudioEventType type;
  final String? message;

  @override
  String toString() => 'TimelineAudioEvent($type, $message)';
}

/// Narrow audio-player port used by the launch timeline.
///
/// The production adapter wraps `just_audio`; unit and widget tests use a
/// deterministic fake. The port never exposes a specific plugin type.
abstract interface class TimelineAudioPort {
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<TimelineAudioEvent> get eventStream;
  Stream<int?> get currentIndexStream;

  /// The native player's current queue index, when a queue is loaded.
  int? get currentIndex;

  /// Prepares [url] for playback without starting it.
  Future<void> load(String url, {double volume = 1.0});

  /// Prepares an ordered queue of [urls] for seamless native playback without
  /// starting it. The first item starts at [initialPosition] when provided.
  Future<void> loadQueue(
    List<String> urls, {
    double volume = 1.0,
    Duration? initialPosition,
  });

  /// Replaces queued items after the currently active track without stopping
  /// or interrupting active playback. Returns false without mutating the
  /// native queue when [expectedCurrentIndex] is no longer the active item.
  Future<bool> replaceUpcoming(
    List<String> urls, {
    required int expectedCurrentIndex,
  });

  /// Nudges a native queue that failed to auto-advance (observed on a locked
  /// iOS device) to its next queued item without stopping or rebuilding it.
  Future<void> advanceToNextQueueItem();

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}
