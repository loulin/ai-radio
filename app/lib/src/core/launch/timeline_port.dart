import 'dart:async';

/// Events emitted by a [TimelineAudioPort] implementation.
enum TimelineAudioEventType { playing, paused, completed, stopped, error }

class TimelineAudioEvent {
  const TimelineAudioEvent(this.type, {this.message});

  final TimelineAudioEventType type;
  final String? message;

  @override
  String toString() => 'TimelineAudioEvent($type, $message)';
}

/// Narrow audio-player port used by the launch timeline.
///
/// The production adapter wraps `audioplayers`; unit and widget tests use a
/// deterministic fake. The port never exposes a specific plugin type.
abstract interface class TimelineAudioPort {
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<TimelineAudioEvent> get eventStream;

  /// Prepares [url] for playback without starting it.
  Future<void> load(String url, {double volume = 1.0});

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}
