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
  final StreamController<int?> _currentIndices =
      StreamController<int?>.broadcast();

  final List<String> loadedUrls = <String>[];
  final List<List<String>> queuedUrlsHistory = <List<String>>[];
  final List<List<String>> replaceUpcomingCalls = <List<String>>[];
  final List<int> replaceUpcomingExpectedIndices = <int>[];
  int advanceToNextCalls = 0;
  final List<Duration> seeks = <Duration>[];
  final List<double> volumes = <double>[];
  List<String> currentQueue = <String>[];
  @override
  int? currentIndex;
  bool playing = false;
  bool disposed = false;
  Object? failLoadWith;
  Object? failPlayWith;
  Object? failReplaceUpcomingWith;
  int? advanceIndexDuringUpcomingReplace;
  int? appliedReplaceAdvanceIndex;
  int loadCount = 0;
  int _loadGeneration = 0;

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<Duration> get durationStream => _durations.stream;

  @override
  Stream<TimelineAudioEvent> get eventStream => _events.stream;

  @override
  Stream<int?> get currentIndexStream => _currentIndices.stream;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    loadCount++;
    if (failLoadWith != null) throw failLoadWith!;
    loadedUrls.add(url);
    volumes.add(volume);
    currentQueue = <String>[url];
    currentIndex = 0;
  }

  @override
  Future<void> loadQueue(
    List<String> urls, {
    double volume = 1.0,
    Duration? initialPosition,
  }) async {
    if (urls.isEmpty) return;
    final int gen = ++_loadGeneration;
    await load(urls.first, volume: volume);
    if (disposed || gen != _loadGeneration) return;
    currentQueue = List<String>.from(urls);
    queuedUrlsHistory.add(List<String>.from(urls));
    currentIndex = 0;
    if (initialPosition != null && initialPosition > Duration.zero) {
      await seek(initialPosition);
    }
  }

  @override
  Future<bool> replaceUpcoming(
    List<String> urls, {
    required int expectedCurrentIndex,
  }) async {
    replaceUpcomingCalls.add(List<String>.from(urls));
    replaceUpcomingExpectedIndices.add(expectedCurrentIndex);
    if (failReplaceUpcomingWith != null) throw failReplaceUpcomingWith!;
    final int? raceTarget = advanceIndexDuringUpcomingReplace;
    if (raceTarget != null && currentIndex == expectedCurrentIndex) {
      advanceIndexDuringUpcomingReplace = null;
      currentIndex = raceTarget;
      return false;
    }
    if (currentIndex != expectedCurrentIndex) return false;
    if (currentQueue.isEmpty) {
      currentQueue = List<String>.from(urls);
      return true;
    }
    final int keepCount = (expectedCurrentIndex + 1).clamp(
      0,
      currentQueue.length,
    );
    currentQueue = <String>[...currentQueue.take(keepCount), ...urls];
    final int? appliedAdvance = appliedReplaceAdvanceIndex;
    if (appliedAdvance != null) {
      appliedReplaceAdvanceIndex = null;
      currentIndex = appliedAdvance;
    }
    return true;
  }

  @override
  Future<void> advanceToNextQueueItem() async {
    advanceToNextCalls++;
    final int? index = currentIndex;
    if (index == null || index + 1 >= currentQueue.length) return;
    currentIndex = index + 1;
    if (!_currentIndices.isClosed) _currentIndices.add(currentIndex);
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
    _loadGeneration++;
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

  void emitIndexChanged(int? index) {
    currentIndex = index;
    if (!_currentIndices.isClosed) _currentIndices.add(index);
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
    _loadGeneration++;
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
    await _currentIndices.close();
  }
}
