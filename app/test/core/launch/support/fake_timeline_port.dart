import 'dart:async';

import 'package:ai_radio/src/core/launch/timeline_port.dart';

/// Deterministic audio port fake for controller and widget tests.
class FakeTimelineAudioPort implements TimelineAudioPort {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast();
  final StreamController<TimelineAudioEvent> _events =
      StreamController<TimelineAudioEvent>.broadcast();

  final List<String> loadedUrls = <String>[];
  final List<Duration> seeks = <Duration>[];
  final List<double> volumes = <double>[];
  bool playing = false;
  bool disposed = false;
  Object? failLoadWith;
  Object? failPlayWith;
  int loadCount = 0;

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<Duration> get durationStream => _durations.stream;

  @override
  Stream<TimelineAudioEvent> get eventStream => _events.stream;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    loadCount++;
    if (failLoadWith != null) throw failLoadWith!;
    loadedUrls.add(url);
    volumes.add(volume);
  }

  @override
  Future<void> play() async {
    if (failPlayWith != null) throw failPlayWith!;
    playing = true;
    if (!_events.isClosed) {
      _events.add(const TimelineAudioEvent(TimelineAudioEventType.playing));
    }
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    if (!_positions.isClosed) _positions.add(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume.clamp(0.0, 1.0).toDouble());
  }

  void emitPosition(Duration position) {
    if (!_positions.isClosed) _positions.add(position);
  }

  void emitDuration(Duration duration) {
    if (!_durations.isClosed) _durations.add(duration);
  }

  void emitCompleted() {
    if (!_events.isClosed) {
      _events.add(const TimelineAudioEvent(TimelineAudioEventType.completed));
    }
  }

  void emitError([String? message]) {
    if (!_events.isClosed) {
      _events.add(
        TimelineAudioEvent(TimelineAudioEventType.error, message: message),
      );
    }
  }

  void emitExternalPause() {
    if (!_events.isClosed) {
      _events.add(const TimelineAudioEvent(TimelineAudioEventType.paused));
    }
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    await _positions.close();
    await _durations.close();
    await _events.close();
  }
}
