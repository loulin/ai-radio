import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'timeline_port.dart';

/// Minimal player surface consumed by [JustAudioTimelinePort].
///
/// Production wraps `just_audio`'s [AudioPlayer]; unit tests inject a fake
/// without touching platform channels.
abstract interface class JustAudioPlayerDriver {
  Stream<PlayerState> get playerStateStream;
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<PlayerException> get errorStream;
  Stream<int?> get currentIndexStream;
  int? get currentIndex;

  Future<void> setVolume(double volume);
  Future<void> setUrl(String url);
  Future<void> setUrls(
    List<String> urls, {
    int initialIndex = 0,
    Duration? initialPosition,
  });
  Future<bool> replaceUpcomingUrls(int fromIndex, List<String> urls);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> seekToNext();
  Future<void> dispose();
}

/// Minimal `audio_session` surface consumed by [JustAudioTimelinePort].
abstract interface class JustAudioSessionDriver {
  Stream<AudioInterruptionEvent> get interruptionEventStream;
  Stream<void> get becomingNoisyEventStream;

  Future<void> configure(AudioSessionConfiguration configuration);
  Future<bool> setActive(bool active);
}

/// Transactional tail replacement over a mutable playlist.
///
/// The new tail is appended before old items are removed. Every awaited
/// platform mutation is bracketed by a native current-index check; conflicts or
/// platform failures restore the old tail and roll back the appended items so
/// an index that advanced mid-operation is never deleted. Exposed for tests.
@visibleForTesting
Future<bool> replaceUpcomingInPlaylist<T>({
  required List<T> Function() readItems,
  required int? Function() readCurrentIndex,
  required Future<void> Function(List<T> items) addItems,
  required Future<void> Function(int index) removeItemAt,
  required Future<void> Function(int start, int end) removeRange,
  required Future<void> Function(int index, T item) insertItemAt,
  required int fromIndex,
  required List<T> added,
}) async {
  final List<T> original = List<T>.of(readItems());
  final int oldLen = original.length;
  final int expectedCurrentIndex = fromIndex - 1;
  if (expectedCurrentIndex < 0 || expectedCurrentIndex >= oldLen) {
    return false;
  }
  bool indexStillExpected() => readCurrentIndex() == expectedCurrentIndex;
  if (!indexStillExpected()) return false;

  // Restore from the original snapshot rather than relying on a log populated
  // after awaits: just_audio removes the Dart child before awaiting the native
  // call, so removeItemAt can remove the item and still throw. At every point
  // the live list is original-prefix + maybe added tail.
  Future<void> restoreOriginal() async {
    try {
      final List<T> current = readItems();
      int prefix = 0;
      while (prefix < oldLen &&
          prefix < current.length &&
          current[prefix] == original[prefix]) {
        prefix++;
      }
      for (int index = prefix; index < oldLen; index++) {
        await insertItemAt(index, original[index]);
      }
      final int afterRestoreLen = readItems().length;
      if (afterRestoreLen > oldLen) {
        final int? current = readCurrentIndex();
        if (current != null && current >= oldLen) {
          // Never delete an item the native player already advanced to while
          // rolling back; leave the extra tail for the controller to reconcile.
          return;
        }
        await removeRange(oldLen, afterRestoreLen);
      }
    } catch (_) {
      // Best effort; the controller reconciles via the native index event.
    }
  }

  if (added.isNotEmpty) {
    try {
      await addItems(added);
    } catch (_) {
      await restoreOriginal();
      rethrow;
    }
  }
  if (!indexStillExpected()) {
    await restoreOriginal();
    return false;
  }
  if (fromIndex >= oldLen) return true;

  try {
    for (int index = oldLen - 1; index >= fromIndex; index--) {
      if (!indexStillExpected()) {
        await restoreOriginal();
        return false;
      }
      await removeItemAt(index);
      if (index == fromIndex) {
        // The final removal already produced [original prefix, added tail].
        // If the native player auto-advanced during that await, its new index
        // now points into the added tail and must NOT be rolled back/deleted.
        return true;
      }
      if (!indexStillExpected()) {
        await restoreOriginal();
        return false;
      }
    }
  } catch (_) {
    await restoreOriginal();
    rethrow;
  }
  return true;
}


class _SystemJustAudioPlayerDriver implements JustAudioPlayerDriver {
  _SystemJustAudioPlayerDriver()
    : _player = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );

  final AudioPlayer _player;

  @override
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Stream<PlayerException> get errorStream => _player.errorStream;

  @override
  Stream<int?> get currentIndexStream => _player.currentIndexStream;

  @override
  int? get currentIndex => _player.currentIndex;

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setUrl(String url) async {
    await _player.setUrl(url);
  }

  @override
  Future<void> setUrls(
    List<String> urls, {
    int initialIndex = 0,
    Duration? initialPosition,
  }) async {
    await _player.setAudioSources(
      urls.map((String url) => AudioSource.uri(Uri.parse(url))).toList(),
      initialIndex: initialIndex,
      initialPosition: initialPosition,
    );
  }

  @override
  Future<bool> replaceUpcomingUrls(int fromIndex, List<String> urls) {
    return replaceUpcomingInPlaylist<AudioSource>(
      readItems: () => List<AudioSource>.of(_player.audioSources),
      readCurrentIndex: () => _player.currentIndex,
      addItems: _player.addAudioSources,
      removeItemAt: _player.removeAudioSourceAt,
      removeRange: _player.removeAudioSourceRange,
      insertItemAt: _player.insertAudioSource,
      fromIndex: fromIndex,
      added: urls
          .map((String url) => AudioSource.uri(Uri.parse(url)))
          .toList(growable: false),
    );
  }
  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> seekToNext() => _player.seekToNext();

  @override
  Future<void> dispose() => _player.dispose();
}

class _SystemJustAudioSessionDriver implements JustAudioSessionDriver {
  _SystemJustAudioSessionDriver(this._session);

  final AudioSession _session;

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      _session.interruptionEventStream;

  @override
  Stream<void> get becomingNoisyEventStream =>
      _session.becomingNoisyEventStream;

  @override
  Future<void> configure(AudioSessionConfiguration configuration) =>
      _session.configure(configuration);

  @override
  Future<bool> setActive(bool active) => _session.setActive(active);
}

Future<JustAudioSessionDriver?> _openSystemSession() async {
  try {
    return _SystemJustAudioSessionDriver(await AudioSession.instance);
  } catch (_) {
    return null;
  }
}

/// Pure mapper from `just_audio` player snapshots / errors to
/// [TimelineAudioEvent]s.
///
/// just_audio keeps `playing == true` after a source completes, so completion
/// is latched once per loaded source. A new load resets the latch and disarms
/// completion until the player reports a non-completed state, which prevents a
/// stale sticky `completed` snapshot from the previous source being replayed
/// as a new completion. Library-issued pauses (stop during load, explicit
/// pause) are suppressed until playback is observed again, while system pauses
/// still emit [TimelineAudioEventType.paused].
class JustAudioTimelineEventMapper {
  bool _lastPlaying = false;
  bool _ownPauseExpected = false;
  bool _completionArmed = false;
  bool _completedLatched = false;
  bool _errorLatched = false;

  /// Starts a new source load.
  void resetForLoad() {
    _completionArmed = false;
    _completedLatched = false;
    _errorLatched = false;
    _ownPauseExpected = true;
  }

  /// Resets completion latch when the native queue advances to the next item.
  void onQueueIndexChanged() {
    _completionArmed = true;
    _completedLatched = false;
    _errorLatched = false;
  }

  /// Marks a pause requested by this port rather than by the system.
  void expectOwnPause() {
    _ownPauseExpected = true;
  }

  /// Maps one [playerStateStream] snapshot to at most one event.
  TimelineAudioEvent? onPlayerState(PlayerState state) {
    final bool wasPlaying = _lastPlaying;
    _lastPlaying = state.playing;
    if (state.playing) _ownPauseExpected = false;
    if (state.processingState == ProcessingState.completed) {
      if (!state.playing || !_completionArmed || _completedLatched) {
        return null;
      }
      _completedLatched = true;
      return const TimelineAudioEvent(TimelineAudioEventType.completed);
    }
    _completionArmed = true;
    if (state.playing) {
      if (!wasPlaying) {
        return const TimelineAudioEvent(TimelineAudioEventType.playing);
      }
      return null;
    }
    if (wasPlaying && !_ownPauseExpected) {
      return const TimelineAudioEvent(TimelineAudioEventType.paused);
    }
    return null;
  }

  /// Maps any player error source to one event per error episode.
  TimelineAudioEvent? onError() {
    if (_errorLatched) return null;
    _errorLatched = true;
    return const TimelineAudioEvent(TimelineAudioEventType.error);
  }
}

/// [TimelineAudioPort] backed by one `just_audio` [AudioPlayer].
///
/// [AudioPlayer] is created with `handleInterruptions: false` and
/// `handleAudioSessionActivation: false`: `audio_session` is the single audio
/// focus owner and the sole session activation owner. The port activates the
/// session before starting playback, releases it on explicit pauses, system
/// pauses, becoming noisy, and disposal, and never auto-resumes after an
/// interruption ends.
///
/// The HTTP timeline is played as a normal media file from the CDN origin
/// (AAC/`.m4a` on both Android and iOS). Audio focus is configured for music
/// playback; headphone unplug pauses locally.
class JustAudioTimelinePort implements TimelineAudioPort {
  factory JustAudioTimelinePort({
    JustAudioPlayerDriver? player,
    JustAudioSessionDriver? session,
    Future<JustAudioSessionDriver?> Function()? sessionLoader,
  }) {
    return JustAudioTimelinePort._(
      player ?? _SystemJustAudioPlayerDriver(),
      session,
      sessionLoader ?? _openSystemSession,
    );
  }

  JustAudioTimelinePort._(this._player, this._session, this._sessionLoader);

  final JustAudioPlayerDriver _player;
  final Future<JustAudioSessionDriver?> Function() _sessionLoader;
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast();
  final StreamController<TimelineAudioEvent> _events =
      StreamController<TimelineAudioEvent>.broadcast();
  final StreamController<int?> _currentIndices =
      StreamController<int?>.broadcast();
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];
  final JustAudioTimelineEventMapper _mapper = JustAudioTimelineEventMapper();

  JustAudioSessionDriver? _session;
  Future<void>? _initialization;
  Future<void>? _disposal;
  Future<void> _queueMutationChain = Future<void>.value();
  bool _disposed = false;
  double _volume = 1.0;
  bool _ducked = false;
  int _activeQueueIndex = 0;

  /// Monotonic media-command generation. pause/new load advance it so a late
  /// completion from an older load/seek/play continuation cannot reach the
  /// shared player after a newer command owns it.
  int _generation = 0;
  int _loadedGeneration = -1;

  bool _isCurrentGeneration(int generation) =>
      !_disposed && generation == _generation;

  void _addEvent(TimelineAudioEvent event) {
    if (!_disposed && !_events.isClosed) _events.add(event);
  }

  void _emitError(Object _) {
    if (_disposed) return;
    final TimelineAudioEvent? event = _mapper.onError();
    if (event != null) _addEvent(event);
  }

  Future<void> _releaseSession() async {
    final JustAudioSessionDriver? session = _session;
    if (session == null) return;
    try {
      await session.setActive(false);
    } catch (_) {
      // Releasing focus is best-effort.
    }
  }

  Future<void> _pauseFromSystem() async {
    if (_disposed) return;
    _generation++;
    _loadedGeneration = 0;
    try {
      await _player.pause();
    } catch (_) {
      // Best-effort pause on interruption / route change.
    }
    await _releaseSession();
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (_disposed) return;
    if (event.begin) {
      if (event.type == AudioInterruptionType.duck) {
        _ducked = true;
        final double target = (_volume * 0.3).clamp(0.0, 1.0).toDouble();
        unawaited(
          _player.setVolume(target).then((_) {}, onError: (Object _) {}),
        );
      } else {
        _ducked = false;
        unawaited(_pauseFromSystem());
      }
    } else if (event.type == AudioInterruptionType.duck && _ducked) {
      _ducked = false;
      unawaited(
        _player.setVolume(_volume).then((_) {}, onError: (Object _) {}),
      );
    }
    // Interruption end never auto-resumes: a play gesture must fetch a fresh
    // /v1/station/now and rejoin the live point.
  }

  Future<void> _ensureInitialized() {
    if (_disposed) return Future<void>.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    JustAudioSessionDriver? session = _session;
    if (session == null) {
      try {
        session = await _sessionLoader();
      } catch (_) {
        session = null;
      }
      if (_disposed) return;
      _session = session;
    }
    if (session != null) {
      try {
        await session.configure(const AudioSessionConfiguration.music());
      } catch (_) {
        // Session configuration is unavailable in tests / unsupported
        // platforms; focus activation still fails closed in [play].
      }
      if (_disposed) return;
      try {
        _subscriptions.add(
          session.becomingNoisyEventStream.listen(
            (_) => unawaited(_pauseFromSystem()),
            onError: (Object _) {},
          ),
        );
        _subscriptions.add(
          session.interruptionEventStream.listen(
            _onInterruption,
            onError: (Object _) {},
          ),
        );
      } catch (_) {
        // Interruption listeners are best-effort in unsupported environments.
      }
    }
    if (_disposed) return;

    _subscriptions.add(
      _player.positionStream.listen((Duration position) {
        if (!_disposed && !_positions.isClosed) _positions.add(position);
      }, onError: _emitError),
    );
    _subscriptions.add(
      _player.durationStream.listen((Duration? duration) {
        if (duration != null && !_disposed && !_durations.isClosed) {
          _durations.add(duration);
        }
      }, onError: _emitError),
    );
    _subscriptions.add(
      _player.playerStateStream.listen((PlayerState state) {
        if (_disposed) return;
        final TimelineAudioEvent? event = _mapper.onPlayerState(state);
        if (event != null) _addEvent(event);
      }, onError: _emitError),
    );
    _subscriptions.add(
      _player.errorStream.listen(_emitError, onError: _emitError),
    );
    _subscriptions.add(
      _player.currentIndexStream.listen((int? index) {
        if (_disposed || _loadedGeneration != _generation) return;
        if (index != null && index != _activeQueueIndex) {
          _activeQueueIndex = index;
          _mapper.onQueueIndexChanged();
        }
        if (!_currentIndices.isClosed) _currentIndices.add(index);
      }, onError: _emitError),
    );
  }

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<Duration> get durationStream => _durations.stream;

  @override
  Stream<TimelineAudioEvent> get eventStream => _events.stream;

  @override
  Stream<int?> get currentIndexStream => _currentIndices.stream;

  @override
  int? get currentIndex => _player.currentIndex;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    if (_disposed) return;
    final int generation = ++_generation;
    _loadedGeneration = 0;
    _activeQueueIndex = 0;
    await _ensureInitialized();
    await _queueMutationChain;
    if (!_isCurrentGeneration(generation)) {
      throw const TimelineAudioCancelled('load');
    }
    _volume = volume.clamp(0.0, 1.0).toDouble();
    _ducked = false;
    _mapper.resetForLoad();
    try {
      // just_audio keeps `playing == true` after completion and would
      // auto-start the next source in setUrl. Stop the old source first so
      // the new track only starts on an explicit [play] call.
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('load');
      }
      await _player.stop();
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('load');
      }
      await _player.setVolume(_volume);
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('load');
      }
      await _player.setUrl(url);
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('load');
      }
      _loadedGeneration = generation;
    } catch (error) {
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('load');
      }
      _emitError(error);
      rethrow;
    }
  }

  @override
  Future<void> loadQueue(
    List<String> urls, {
    double volume = 1.0,
    Duration? initialPosition,
  }) async {
    if (_disposed) return;
    if (urls.isEmpty) {
      throw ArgumentError.value(urls, 'urls', 'must not be empty');
    }
    final int generation = ++_generation;
    _loadedGeneration = 0;
    _activeQueueIndex = 0;
    await _ensureInitialized();
    // Let any already-started playlist mutation finish before replacing the
    // whole source list so the native platform cannot interleave the two.
    await _queueMutationChain;
    if (!_isCurrentGeneration(generation)) {
      throw const TimelineAudioCancelled('loadQueue');
    }
    _volume = volume.clamp(0.0, 1.0).toDouble();
    _ducked = false;
    _mapper.resetForLoad();
    try {
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('loadQueue');
      }
      await _player.stop();
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('loadQueue');
      }
      await _player.setVolume(_volume);
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('loadQueue');
      }
      await _player.setUrls(
        urls,
        initialIndex: 0,
        initialPosition: initialPosition,
      );
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('loadQueue');
      }
      _loadedGeneration = generation;
    } catch (error) {
      if (!_isCurrentGeneration(generation)) {
        throw const TimelineAudioCancelled('loadQueue');
      }
      _emitError(error);
      rethrow;
    }
  }

  @override
  Future<bool> replaceUpcoming(
    List<String> urls, {
    required int expectedCurrentIndex,
  }) {
    if (_disposed) return Future<bool>.value(false);
    final int generation = _generation;
    final Future<bool> next = _queueMutationChain.then((_) async {
      if (!_isCurrentGeneration(generation) ||
          _loadedGeneration != generation) {
        return false;
      }
      final int anchorIndex = _player.currentIndex ?? _activeQueueIndex;
      if (anchorIndex != expectedCurrentIndex) return false;
      final bool applied = await _player.replaceUpcomingUrls(
        expectedCurrentIndex + 1,
        urls,
      );
      if (!applied) return false;
      if (!_isCurrentGeneration(generation) ||
          _loadedGeneration != generation ||
          (_player.currentIndex ?? _activeQueueIndex) !=
              expectedCurrentIndex) {
        return false;
      }
      return true;
    });
    _queueMutationChain = next.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    return next;
  }

  @override
  Future<void> advanceToNextQueueItem() {
    if (_disposed) return Future<void>.value();
    final int generation = _generation;
    final Future<void> next = _queueMutationChain.then((_) async {
      if (!_isCurrentGeneration(generation) ||
          _loadedGeneration != generation) {
        return;
      }
      final int? before = _player.currentIndex;
      await _player.seekToNext();
      if (before != null &&
          _player.currentIndex == before &&
          _isCurrentGeneration(generation) &&
          _loadedGeneration == generation) {
        // Let just_audio's currentIndexSubject propagate the native advance
        // before a queued replaceUpcoming reads its anchorIndex.
        try {
          await _player.currentIndexStream
              .firstWhere((int? index) => index != before)
              .timeout(const Duration(milliseconds: 500));
        } catch (_) {
          // No next item or no index event; the caller still reconciles via
          // port.currentIndex and the normal boundary recovery path.
        }
      }
    });
    _queueMutationChain = next.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    return next;
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    final int generation = _generation;
    await _ensureInitialized();
    if (!_isCurrentGeneration(generation) || _loadedGeneration != generation) {
      throw const TimelineAudioCancelled('play');
    }
    final JustAudioSessionDriver? session = _session;
    if (session == null) {
      throw StateError('Audio session unavailable');
    }
    final bool activated = await session.setActive(true);
    if (!_isCurrentGeneration(generation) || _loadedGeneration != generation) {
      // A newer load/pause owns the player now. If no newer source has loaded,
      // release an activation that completed after that transition.
      if (activated &&
          _isCurrentGeneration(generation) == false &&
          _loadedGeneration == 0) {
        await _releaseSession();
      }
      throw const TimelineAudioCancelled('play');
    }
    if (!activated) {
      throw StateError('Audio session activation denied');
    }
    try {
      // just_audio's play() future completes only when playback completes,
      // pauses or stops; the port contract returns once playback is requested.
      final Future<void> playback = _player.play();
      unawaited(
        playback.then<void>(
          (_) {},
          onError: (Object error) {
            _emitError(error);
          },
        ),
      );
    } catch (error) {
      _emitError(error);
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _generation++;
    _loadedGeneration = 0;
    _mapper.expectOwnPause();
    try {
      await _player.pause();
    } finally {
      await _releaseSession();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final int generation = _generation;
    if (!_isCurrentGeneration(generation) || _loadedGeneration != generation) {
      throw const TimelineAudioCancelled('seek');
    }
    await _player.seek(position);
    if (!_isCurrentGeneration(generation) || _loadedGeneration != generation) {
      throw const TimelineAudioCancelled('seek');
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    _volume = volume.clamp(0.0, 1.0).toDouble();
    await _player.setVolume(_ducked ? _volume * 0.3 : _volume);
  }

  Future<void> _disposeInternal() async {
    _disposed = true;
    _generation++;
    _loadedGeneration = 0;
    try {
      await _player.stop();
    } catch (_) {
      // Player may already be stopped or released.
    }
    await _releaseSession();
    for (final StreamSubscription<dynamic> subscription in _subscriptions) {
      try {
        await subscription.cancel();
      } catch (_) {
        // Continue releasing the remaining resources.
      }
    }
    _subscriptions.clear();
    try {
      await _positions.close();
      await _durations.close();
      await _events.close();
      await _currentIndices.close();
    } catch (_) {
      // Stream shutdown is best-effort.
    }
    try {
      await _player.dispose();
    } catch (error) {
      debugPrint('JustAudioTimelinePort dispose: $error');
    }
  }

  @override
  Future<void> dispose() => _disposal ??= _disposeInternal();
}
