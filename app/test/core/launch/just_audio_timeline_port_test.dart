import 'dart:async';

import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/core/launch/just_audio_timeline_port.dart';
import 'package:ai_radio/src/core/launch/timeline_port.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'support/launch_fixtures.dart';

class _FakePlayer implements JustAudioPlayerDriver {
  _FakePlayer(this.log);

  final List<String> log;
  final StreamController<PlayerState> stateController =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<Duration> positionController =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration?> durationController =
      StreamController<Duration?>.broadcast(sync: true);
  final StreamController<PlayerException> errorController =
      StreamController<PlayerException>.broadcast(sync: true);
  final StreamController<int?> indexController =
      StreamController<int?>.broadcast(sync: true);

  final List<double> volumes = <double>[];
  final List<String> urls = <String>[];
  final List<List<String>> setUrlsCalls = <List<String>>[];
  final List<({int fromIndex, List<String> urls})> replaceUpcomingCalls =
      <({int fromIndex, List<String> urls})>[];
  final List<Duration> seeks = <Duration>[];
  final List<Completer<void>> playbackCompletions = <Completer<void>>[];

  List<String> activeQueue = <String>[];
  int? _currentIndex;
  bool lastPlaying = false;
  ProcessingState lastProcessingState = ProcessingState.idle;
  bool emitPausedOnPause = false;
  bool reportErrorStreamOnSetUrlError = false;
  Object? pauseError;
  Object? stopError;
  Object? disposeError;
  Object? setUrlError;
  Object? replaceUpcomingError;
  bool replaceUpcomingResult = true;
  Completer<void>? pendingSeekNext;
  Completer<void>? pendingStopOnce;

  @override
  Stream<PlayerState> get playerStateStream => stateController.stream;

  @override
  Stream<Duration> get positionStream => positionController.stream;

  @override
  Stream<Duration?> get durationStream => durationController.stream;

  @override
  Stream<PlayerException> get errorStream => errorController.stream;

  @override
  Stream<int?> get currentIndexStream => indexController.stream;

  @override
  int? get currentIndex => _currentIndex;

  void emitState(PlayerState state) {
    lastPlaying = state.playing;
    lastProcessingState = state.processingState;
    stateController.add(state);
  }

  void emitIndex(int? index) {
    _currentIndex = index;
    indexController.add(index);
  }

  @override
  Future<void> setVolume(double volume) async {
    log.add('player.setVolume($volume)');
    volumes.add(volume);
  }

  @override
  Future<void> setUrl(String url) async {
    log.add('player.setUrl($url)');
    urls.add(url);
    activeQueue = <String>[url];
    _currentIndex = 0;
    final Object? error = setUrlError;
    if (error != null) {
      if (reportErrorStreamOnSetUrlError && error is PlayerException) {
        errorController.add(error);
      }
      throw error;
    }
  }

  @override
  Future<void> setUrls(
    List<String> queueUrls, {
    int initialIndex = 0,
    Duration? initialPosition,
  }) async {
    log.add(
      'player.setUrls(${queueUrls.join(',')}, pos=${initialPosition?.inMilliseconds})',
    );
    setUrlsCalls.add(List<String>.from(queueUrls));
    urls.addAll(queueUrls);
    activeQueue = List<String>.from(queueUrls);
    _currentIndex = initialIndex;
    final Object? error = setUrlError;
    if (error != null) {
      if (reportErrorStreamOnSetUrlError && error is PlayerException) {
        errorController.add(error);
      }
      throw error;
    }
  }

  @override
  Future<bool> replaceUpcomingUrls(
    int fromIndex,
    List<String> queueUrls,
  ) async {
    log.add('player.replaceUpcomingUrls($fromIndex, ${queueUrls.join(',')})');
    replaceUpcomingCalls.add((
      fromIndex: fromIndex,
      urls: List<String>.from(queueUrls),
    ));
    final Object? error = replaceUpcomingError;
    if (error != null) throw error;
    if (!replaceUpcomingResult) return false;
    final int safeStart = fromIndex.clamp(0, activeQueue.length);
    activeQueue = <String>[...activeQueue.take(safeStart), ...queueUrls];
    return true;
  }

  @override
  Future<void> play() {
    log.add('player.play');
    final Completer<void> completion = Completer<void>();
    playbackCompletions.add(completion);
    return completion.future;
  }

  @override
  Future<void> pause() async {
    log.add('player.pause');
    final Object? error = pauseError;
    if (error != null) throw error;
    if (emitPausedOnPause && lastPlaying) {
      emitState(PlayerState(false, lastProcessingState));
    }
  }

  @override
  Future<void> seekToNext() async {
    final Completer<void>? pending = pendingSeekNext;
    pendingSeekNext = null;
    if (pending != null) await pending.future;
    final int? index = _currentIndex;
    if (index == null || index + 1 >= activeQueue.length) return;
    log.add('player.seekToNext');
    _currentIndex = index + 1;
    indexController.add(_currentIndex);
  }

  @override
  Future<void> stop() async {
    log.add('player.stop');
    final Completer<void>? pending = pendingStopOnce;
    pendingStopOnce = null;
    if (pending != null) await pending.future;
    final Object? error = stopError;
    if (error != null) throw error;
    if (lastPlaying) {
      emitState(PlayerState(false, lastProcessingState));
    }
  }

  @override
  Future<void> seek(Duration position) async {
    log.add('player.seek(${position.inMilliseconds})');
    seeks.add(position);
  }

  @override
  Future<void> dispose() async {
    log.add('player.dispose');
    final Object? error = disposeError;
    if (error != null) throw error;
  }

  Future<void> close() async {
    await stateController.close();
    await positionController.close();
    await durationController.close();
    await errorController.close();
    await indexController.close();
  }
}

class _FakeSession implements JustAudioSessionDriver {
  _FakeSession(this.log);

  final List<String> log;
  final StreamController<AudioInterruptionEvent> interruptionController =
      StreamController<AudioInterruptionEvent>.broadcast(sync: true);
  final StreamController<void> noisyController =
      StreamController<void>.broadcast(sync: true);
  final List<AudioSessionConfiguration> configurations =
      <AudioSessionConfiguration>[];
  final List<bool> setActiveCalls = <bool>[];

  Completer<bool>? pendingActivation;
  bool activationResult = true;
  Object? activationError;

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      interruptionController.stream;

  @override
  Stream<void> get becomingNoisyEventStream => noisyController.stream;

  @override
  Future<void> configure(AudioSessionConfiguration configuration) async {
    log.add('session.configure');
    configurations.add(configuration);
  }

  @override
  Future<bool> setActive(bool active) async {
    log.add('session.setActive($active)');
    setActiveCalls.add(active);
    final Completer<bool>? pending = pendingActivation;
    if (pending != null) return pending.future;
    final Object? error = activationError;
    if (error != null) throw error;
    return activationResult;
  }

  Future<void> close() async {
    await interruptionController.close();
    await noisyController.close();
  }
}

class _Harness {
  _Harness({bool sessionAvailable = true}) {
    player = _FakePlayer(log);
    final _FakeSession fakeSession = _FakeSession(log);
    session = fakeSession;
    port = JustAudioTimelinePort(
      player: player,
      session: sessionAvailable ? fakeSession : null,
      sessionLoader: () async => sessionAvailable ? fakeSession : null,
    );
    _eventSub = port.eventStream.listen(events.add);
    _positionSub = port.positionStream.listen(positions.add);
    _durationSub = port.durationStream.listen(durations.add);
    _indexSub = port.currentIndexStream.listen(indices.add);
  }

  final List<String> log = <String>[];
  final List<TimelineAudioEvent> events = <TimelineAudioEvent>[];
  final List<Duration> positions = <Duration>[];
  final List<Duration> durations = <Duration>[];
  final List<int?> indices = <int?>[];
  late final _FakePlayer player;
  late final _FakeSession session;
  late final JustAudioTimelinePort port;
  late final StreamSubscription<TimelineAudioEvent> _eventSub;
  late final StreamSubscription<Duration> _positionSub;
  late final StreamSubscription<Duration> _durationSub;
  late final StreamSubscription<int?> _indexSub;

  List<TimelineAudioEventType> get eventTypes => _eventTypes(events);

  Future<void> dispose() async {
    await _eventSub.cancel();
    await _positionSub.cancel();
    await _durationSub.cancel();
    await _indexSub.cancel();
    await port.dispose();
    await player.close();
    await session.close();
  }
}

List<TimelineAudioEventType> _eventTypes(List<TimelineAudioEvent> events) {
  return events.map((TimelineAudioEvent event) => event.type).toList();
}

_Harness _newHarness({bool sessionAvailable = true}) {
  final _Harness harness = _Harness(sessionAvailable: sessionAvailable);
  addTearDown(harness.dispose);
  return harness;
}

Future<void> _settle() => pumpEventQueue(times: 20);

void main() {
  group('JustAudioTimelineEventMapper', () {
    test('idle, loading, buffering and ready never produce completed', () {
      final JustAudioTimelineEventMapper mapper =
          JustAudioTimelineEventMapper();

      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.idle)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.ready)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.loading))?.type,
        TimelineAudioEventType.playing,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.buffering)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready)),
        isNull,
      );
    });

    test('completed is emitted once per source and reset on a new load', () {
      final JustAudioTimelineEventMapper mapper =
          JustAudioTimelineEventMapper();
      mapper.resetForLoad();

      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.loading)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.ready)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready))?.type,
        TimelineAudioEventType.playing,
      );
      expect(
        mapper
            .onPlayerState(PlayerState(true, ProcessingState.completed))
            ?.type,
        TimelineAudioEventType.completed,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.completed)),
        isNull,
      );
      // Replaying the same source after leaving completed must not emit again.
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.completed)),
        isNull,
      );

      mapper.resetForLoad();
      // A stale sticky completed snapshot from the stopped source is ignored.
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.completed)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.completed)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.loading)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.completed)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready))?.type,
        TimelineAudioEventType.playing,
      );
      expect(
        mapper
            .onPlayerState(PlayerState(true, ProcessingState.completed))
            ?.type,
        TimelineAudioEventType.completed,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.completed)),
        isNull,
      );
    });

    test('paused mapping distinguishes external and library pauses', () {
      final JustAudioTimelineEventMapper mapper =
          JustAudioTimelineEventMapper();
      mapper.resetForLoad();
      mapper.onPlayerState(PlayerState(false, ProcessingState.loading));

      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready))?.type,
        TimelineAudioEventType.playing,
      );
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.ready))?.type,
        TimelineAudioEventType.paused,
      );

      mapper.onPlayerState(PlayerState(true, ProcessingState.ready));
      mapper.expectOwnPause();
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.ready)),
        isNull,
      );
      // A late/duplicate not-playing snapshot stays suppressed until playback
      // is observed again.
      expect(
        mapper.onPlayerState(PlayerState(false, ProcessingState.ready)),
        isNull,
      );
      expect(
        mapper.onPlayerState(PlayerState(true, ProcessingState.ready))?.type,
        TimelineAudioEventType.playing,
      );
      expect(
        mapper
            .onPlayerState(PlayerState(false, ProcessingState.buffering))
            ?.type,
        TimelineAudioEventType.paused,
      );
    });

    test('errors are latched until a new load', () {
      final JustAudioTimelineEventMapper mapper =
          JustAudioTimelineEventMapper();
      expect(mapper.onError()?.type, TimelineAudioEventType.error);
      expect(mapper.onError(), isNull);
      mapper.resetForLoad();
      expect(mapper.onError()?.type, TimelineAudioEventType.error);
    });
  });

  group('JustAudioTimelinePort load and focus policy', () {
    test(
      'configures music session lazily and load sets volume then URL without playing',
      () async {
        final _Harness h = _newHarness();
        expect(h.session.configurations, isEmpty);
        expect(h.log, isEmpty);

        await h.port.load('https://cdn.example/a.m4a', volume: 0.4);
        final AudioSessionConfiguration config =
            h.session.configurations.single;
        expect(config.avAudioSessionCategory, AVAudioSessionCategory.playback);
        expect(config.androidAudioAttributes?.usage, AndroidAudioUsage.media);
        expect(
          config.androidAudioAttributes?.contentType,
          AndroidAudioContentType.music,
        );
        expect(
          config.androidAudioFocusGainType,
          AndroidAudioFocusGainType.gain,
        );
        expect(h.log, <String>[
          'session.configure',
          'player.stop',
          'player.setVolume(0.4)',
          'player.setUrl(https://cdn.example/a.m4a)',
        ]);
        expect(h.player.volumes, <double>[0.4]);
        expect(h.player.playbackCompletions, isEmpty);
        expect(h.session.setActiveCalls, isEmpty);

        await h.port.load('https://cdn.example/b.m4a', volume: 2.0);
        expect(h.session.configurations.length, 1);
        expect(h.player.urls, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        expect(h.player.volumes.last, 1.0);
        expect(h.player.playbackCompletions, isEmpty);
        expect(h.session.setActiveCalls, isEmpty);
      },
    );

    test(
      'load stops a completed playing source before setting the next URL',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
          TimelineAudioEventType.completed,
        ]);

        h.log.clear();
        h.events.clear();
        await h.port.load('https://cdn.example/b.m4a', volume: 0.5);
        expect(h.log, <String>[
          'player.stop',
          'player.setVolume(0.5)',
          'player.setUrl(https://cdn.example/b.m4a)',
        ]);
        expect(h.player.playbackCompletions.length, 1);
        await _settle();
        expect(h.events, isEmpty);
      },
    );

    test('play awaits session activation before starting the player', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      h.log.clear();
      final Completer<bool> activation = Completer<bool>();
      h.session.pendingActivation = activation;

      final Future<void> playing = h.port.play();
      await _settle();
      expect(h.log, <String>['session.setActive(true)']);
      expect(h.player.playbackCompletions, isEmpty);

      activation.complete(true);
      await playing;
      await _settle();
      expect(h.log, <String>['session.setActive(true)', 'player.play']);
      expect(h.player.playbackCompletions.length, 1);
    });

    test(
      'play does not start the player when session activation is denied',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.log.clear();
        final Completer<bool> activation = Completer<bool>();
        h.session.pendingActivation = activation;

        final Future<void> playing = h.port.play();
        final Future<void> denied = expectLater(
          playing,
          throwsA(
            isA<StateError>().having(
              (StateError error) => error.message,
              'message',
              'Audio session activation denied',
            ),
          ),
        );
        await _settle();
        expect(h.log, <String>['session.setActive(true)']);
        expect(h.player.playbackCompletions, isEmpty);
        activation.complete(false);
        await denied;
        await _settle();

        expect(h.log, <String>['session.setActive(true)']);
        expect(h.player.playbackCompletions, isEmpty);
      },
    );

    test(
      'play throws StateError and does not start player when session is unavailable',
      () async {
        final _Harness h = _newHarness(sessionAvailable: false);
        await h.port.load('https://cdn.example/a.m4a');
        h.log.clear();

        await expectLater(
          h.port.play(),
          throwsA(
            isA<StateError>().having(
              (StateError error) => error.message,
              'message',
              'Audio session unavailable',
            ),
          ),
        );
        await _settle();

        expect(h.log, isEmpty);
        expect(h.session.setActiveCalls, isEmpty);
        expect(h.player.playbackCompletions, isEmpty);
      },
    );

    test(
      'play does not start the player when session activation throws',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.log.clear();
        h.session.activationError = StateError('focus denied');

        await expectLater(h.port.play(), throwsStateError);
        expect(h.log, <String>['session.setActive(true)']);
        expect(h.player.playbackCompletions, isEmpty);
      },
    );

    test('play returns before just_audio playback future completes', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      h.log.clear();

      await h.port.play().timeout(const Duration(milliseconds: 500));
      expect(h.log, <String>['session.setActive(true)', 'player.play']);
      expect(h.player.playbackCompletions.length, 1);
      expect(h.player.playbackCompletions.single.isCompleted, isFalse);
    });

    test('play after dispose is silent and never starts the player', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      await h.port.dispose();
      h.log.clear();
      h.session.setActiveCalls.clear();

      await expectLater(h.port.play(), completes);
      await _settle();

      expect(h.log, isEmpty);
      expect(h.session.setActiveCalls, isEmpty);
      expect(h.player.playbackCompletions, isEmpty);
    });

    test(
      'explicit pause pauses player first, deactivates focus, and suppresses the paused event',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
        ]);

        h.player.emitPausedOnPause = true;
        h.log.clear();
        await h.port.pause();
        await _settle();
        expect(h.log, <String>['player.pause', 'session.setActive(false)']);
        expect(h.player.lastPlaying, isFalse);
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
        ]);

        h.player.emitState(PlayerState(false, ProcessingState.ready));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
        ]);
      },
    );
  });

  group('JustAudioTimelinePort interruptions and lifecycle', () {
    test(
      'pause interruption pauses, deactivates focus, emits paused, and does not auto-resume',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        h.events.clear();
        h.log.clear();
        h.player.emitPausedOnPause = true;

        h.session.interruptionController.add(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await _settle();
        expect(h.log, <String>['player.pause', 'session.setActive(false)']);
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.paused,
        ]);
        expect(h.player.lastPlaying, isFalse);

        h.log.clear();
        h.events.clear();
        h.session.interruptionController.add(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await _settle();
        expect(h.log, isEmpty);
        expect(h.events, isEmpty);
        expect(h.player.playbackCompletions.length, 1);
        expect(h.session.setActiveCalls, <bool>[true, false]);
      },
    );

    test('becoming noisy pauses, releases focus and emits paused', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      await h.port.play();
      h.player.emitState(PlayerState(true, ProcessingState.ready));
      await _settle();
      h.events.clear();
      h.log.clear();
      h.player.emitPausedOnPause = true;

      h.session.noisyController.add(null);
      await _settle();
      expect(h.log, <String>['player.pause', 'session.setActive(false)']);
      expect(h.eventTypes, <TimelineAudioEventType>[
        TimelineAudioEventType.paused,
      ]);
      expect(h.player.lastPlaying, isFalse);
    });

    test(
      'ducking scales volume, keeps focus, and restores the latest volume on duck end',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a', volume: 0.8);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        h.events.clear();

        h.session.interruptionController.add(
          AudioInterruptionEvent(true, AudioInterruptionType.duck),
        );
        await _settle();
        expect(h.player.volumes.last, closeTo(0.24, 1e-9));
        expect(h.session.setActiveCalls, <bool>[true]);
        expect(h.events, isEmpty);

        await h.port.setVolume(0.5);
        expect(h.player.volumes.last, closeTo(0.15, 1e-9));
        h.session.interruptionController.add(
          AudioInterruptionEvent(false, AudioInterruptionType.duck),
        );
        await _settle();
        expect(h.player.volumes.last, 0.5);
        expect(h.session.setActiveCalls, <bool>[true]);

        final int volumeCalls = h.player.volumes.length;
        h.session.interruptionController.add(
          AudioInterruptionEvent(false, AudioInterruptionType.duck),
        );
        await _settle();
        expect(h.player.volumes.length, volumeCalls);
      },
    );

    test('system pause and focus release failures are swallowed', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      await h.port.play();
      h.player.emitState(PlayerState(true, ProcessingState.ready));
      await _settle();
      h.log.clear();
      h.player.pauseError = StateError('pause failed');
      h.session.activationError = StateError('release failed');

      h.session.interruptionController.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await _settle();
      expect(h.log, <String>['player.pause', 'session.setActive(false)']);
      expect(
        h.events.where(
          (TimelineAudioEvent event) =>
              event.type == TimelineAudioEventType.paused,
        ),
        isEmpty,
      );
    });
  });

  group('JustAudioTimelinePort state, errors and streams', () {
    test(
      'maps playing/completed once per loaded source and resets the latch on load',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.player.emitState(PlayerState(false, ProcessingState.idle));
        h.player.emitState(PlayerState(false, ProcessingState.ready));
        await _settle();
        expect(h.events, isEmpty);

        h.player.emitState(PlayerState(true, ProcessingState.loading));
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
          TimelineAudioEventType.completed,
        ]);

        h.events.clear();
        await h.port.load('https://cdn.example/b.m4a');
        await _settle();
        expect(h.events, isEmpty);
        h.player.emitState(PlayerState(false, ProcessingState.loading));
        h.player.emitState(PlayerState(false, ProcessingState.ready));
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.playing,
          TimelineAudioEventType.completed,
        ]);
      },
    );

    test('maps external paused snapshots', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a');
      h.player.emitState(PlayerState(true, ProcessingState.ready));
      await _settle();
      h.player.emitState(PlayerState(false, ProcessingState.ready));
      await _settle();
      expect(h.eventTypes, <TimelineAudioEventType>[
        TimelineAudioEventType.playing,
        TimelineAudioEventType.paused,
      ]);
    });

    test(
      'errorStream emits one error per load and duplicates are ignored',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.player.errorController.add(PlayerException(1, 'first failure', null));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);

        h.player.errorController.add(
          PlayerException(1, 'duplicate storm', null),
        );
        h.player.errorController.add(
          PlayerException(2, 'duplicate storm', null),
        );
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);

        await h.port.load('https://cdn.example/b.m4a');
        h.events.clear();
        h.player.errorController.add(
          PlayerException(3, 'new source failure', null),
        );
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);
      },
    );

    test(
      'load failure emits one error even when errorStream reports it, then rethrows',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.events.clear();
        final PlayerException failure = PlayerException(2, 'bad url', null);
        h.player.setUrlError = failure;
        h.player.reportErrorStreamOnSetUrlError = true;

        await expectLater(
          h.port.load('https://cdn.example/bad.m4a'),
          throwsA(failure),
        );
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);

        h.player.setUrlError = null;
        h.player.reportErrorStreamOnSetUrlError = false;
        await h.port.load('https://cdn.example/c.m4a');
        h.events.clear();
        h.player.errorController.add(failure);
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);
      },
    );

    test(
      'native queue index change re-arms the error latch for the next source',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        h.events.clear();
        h.player.errorController.add(PlayerException(1, 'first item', null));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);

        h.player.emitIndex(1);
        await _settle();
        h.player.errorController.add(PlayerException(2, 'second item', null));
        await _settle();
        expect(
          h.eventTypes.where((TimelineAudioEventType e) => e == TimelineAudioEventType.error),
          hasLength(2),
        );
      },
    );

    test(
      'playback future errors emit error without throwing from play',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        await h.port.play();
        expect(h.player.playbackCompletions.length, 1);

        h.player.playbackCompletions.single.completeError(
          PlayerException(4, 'decode failed', null),
        );
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);
        h.player.errorController.add(PlayerException(4, 'decode failed', null));
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);
      },
    );

    test(
      'forwards position and non-null duration and maps stream errors',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        const Duration position = Duration(seconds: 1, milliseconds: 250);
        const Duration duration = Duration(minutes: 3);

        h.player.positionController.add(position);
        h.player.durationController.add(duration);
        h.player.durationController.add(null);
        await _settle();
        expect(h.positions, <Duration>[position]);
        expect(h.durations, <Duration>[duration]);
        expect(h.events, isEmpty);

        h.player.positionController.addError(
          PlayerException(5, 'position failure', null),
        );
        await _settle();
        expect(h.eventTypes, <TimelineAudioEventType>[
          TimelineAudioEventType.error,
        ]);
      },
    );

    test('setVolume clamps and seek forwards like the old port', () async {
      final _Harness h = _newHarness();
      await h.port.load('https://cdn.example/a.m4a', volume: 2.0);
      expect(h.player.volumes, <double>[1.0]);

      await h.port.setVolume(-0.5);
      expect(h.player.volumes.last, 0.0);
      await h.port.setVolume(0.7);
      expect(h.player.volumes.last, 0.7);
      const Duration target = Duration(seconds: 3);
      await h.port.seek(target);
      expect(h.player.seeks, <Duration>[target]);
      expect(h.player.urls, <String>['https://cdn.example/a.m4a']);
    });

    test(
      'dispose stops player, releases focus, closes streams, disposes player and is idempotent',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        h.log.clear();

        await h.port.dispose();
        expect(h.log, <String>[
          'player.stop',
          'session.setActive(false)',
          'player.dispose',
        ]);
        expect(await h.port.eventStream.isEmpty, isTrue);
        expect(await h.port.positionStream.isEmpty, isTrue);
        expect(await h.port.durationStream.isEmpty, isTrue);

        await h.port.dispose();
        expect(h.log, <String>[
          'player.stop',
          'session.setActive(false)',
          'player.dispose',
        ]);
      },
    );

    test(
      'dispose swallows player stop, focus release and player dispose failures',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        h.player.stopError = StateError('stop failed');
        h.player.disposeError = StateError('dispose failed');
        h.session.activationError = StateError('release failed');
        h.log.clear();

        await expectLater(h.port.dispose(), completes);
        expect(h.log, <String>[
          'player.stop',
          'session.setActive(false)',
          'player.dispose',
        ]);
      },
    );

    test(
      'a newer load cancels a delayed old load before it reaches the player',
      () async {
        final _Harness h = _newHarness();
        final Completer<void> gate = Completer<void>();
        h.player.pendingStopOnce = gate;

        final Future<void> oldLoad = h.port.load('https://cdn.example/old.m4a');
        await _settle();
        expect(h.player.urls, isEmpty, reason: 'old load is parked in stop');

        await h.port.load('https://cdn.example/new.m4a');
        expect(h.player.urls, <String>['https://cdn.example/new.m4a']);

        gate.complete();
        await expectLater(oldLoad, throwsA(isA<TimelineAudioCancelled>()));
        await _settle();
        expect(h.player.urls, <String>['https://cdn.example/new.m4a']);
        expect(
          h.log.where((String entry) => entry.startsWith('player.setUrl')),
          <String>['player.setUrl(https://cdn.example/new.m4a)'],
        );
        expect(
          h.log.where((String entry) => entry.startsWith('player.setVolume')),
          hasLength(1),
        );
      },
    );

    test(
      'pause and a new source cancel a play waiting on session activation',
      () async {
        final _Harness h = _newHarness();
        await h.port.load('https://cdn.example/a.m4a');
        final Completer<bool> activation = Completer<bool>();
        h.session.pendingActivation = activation;
        final Future<void> delayedPlay = h.port.play();
        await _settle();
        expect(h.log.where((String entry) => entry == 'player.play'), isEmpty);

        // Pause and resume/load a new source while the old activation is pending.
        h.session.pendingActivation = null;
        await h.port.pause();
        await h.port.load('https://cdn.example/b.m4a');
        await h.port.play();
        await _settle();
        expect(h.player.playbackCompletions, hasLength(1));

        activation.complete(true);
        await expectLater(delayedPlay, throwsA(isA<TimelineAudioCancelled>()));
        await _settle();
        expect(h.player.urls, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        expect(h.player.playbackCompletions, hasLength(1));
        expect(
          h.log.where((String entry) => entry == 'player.play'),
          hasLength(1),
        );
      },
    );
  });

  test(
    'external interruption during load latches paused and allows fresh Play',
    () async {
      final _Harness h = _newHarness();
      final Completer<void> stopGate = Completer<void>();
      h.player.pendingStopOnce = stopGate;
      int nowCalls = 0;
      final ProviderContainer container = ProviderContainer(
        overrides: [
          launchEnvironmentProvider.overrideWithValue(
            LaunchEnvironment.fromEnvironment(
              environment: const <String, String>{},
              isRelease: false,
            ),
          ),
          bootstrapFetcherProvider.overrideWithValue(
            FakeBootstrapFetcher((Uri _) async => bootstrapJson()),
          ),
          launchTransportProvider.overrideWithValue(
            FakeLaunchTransport((LaunchHttpRequest _) async {
              nowCalls++;
              return jsonResponse(
                200,
                nowJson(
                  serverTimeMs: 1000000,
                  offsetSec: 50,
                  startedAtMs: 1000000 - 50000,
                ),
              );
            }),
          ),
          timelineAudioPortProvider.overrideWithValue(h.port),
        ],
      );
      addTearDown(h.dispose);
      addTearDown(container.dispose);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      final Future<void> starting = controller.start();
      await _settle();
      expect(h.player.log, contains('player.stop'));
      expect(h.player.urls, isEmpty);

      // A real audio-session interruption while the load is parked in stop.
      h.session.interruptionController.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      await _settle();
      stopGate.complete();
      await starting;
      await _settle();

      expect(state().phase, TimelinePhase.paused);
      expect(state().isPlaying, isFalse);
      expect(state().hasTrack, isTrue);
      expect(h.player.urls, isEmpty, reason: 'cancelled load never setUrl');
      expect(h.player.playbackCompletions, isEmpty);

      final int nowAtPause = nowCalls;
      await controller.onAppResumed();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      expect(nowCalls, nowAtPause, reason: 'no automatic live rejoin');

      // Only an explicit Play gesture fetches fresh now and reloads.
      await controller.resume();
      await _settle();
      expect(state().phase, TimelinePhase.playing);
      expect(state().isPlaying, isTrue);
      expect(nowCalls, nowAtPause + 1);
      expect(h.player.urls, hasLength(1));
      expect(h.player.playbackCompletions, hasLength(1));
    },
  );

  group('replaceUpcomingInPlaylist transactions', () {
    test('rolls back appended items when the index advances during add', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      final bool applied = await replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async {
          items.addAll(added);
          current = 1;
        },
        removeItemAt: (int index) async => items.removeAt(index),
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      expect(applied, isFalse);
      expect(items, <String>['A', 'B', 'C']);
      expect(current, 1);
    });

    test('restores the old tail when the index advances during remove', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      final bool applied = await replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async => items.addAll(added),
        removeItemAt: (int index) async {
          items.removeAt(index);
          if (index == 2) current = 1;
        },
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      expect(applied, isFalse);
      expect(items, <String>['A', 'B', 'C']);
      expect(current, 1);
    });

    test('restores the old tail and rethrows when a remove fails', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      bool shouldFail = true;
      final Future<bool> operation = replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async => items.addAll(added),
        removeItemAt: (int index) async {
          if (index == 1 && shouldFail) throw StateError('remove failed');
          items.removeAt(index);
        },
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      await expectLater(operation, throwsA(isA<StateError>()));
      shouldFail = false;
      expect(items, <String>['A', 'B', 'C']);
    });

    test('appends and removes the old tail only after all checks pass', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      final bool applied = await replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async => items.addAll(added),
        removeItemAt: (int index) async => items.removeAt(index),
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      expect(applied, isTrue);
      expect(items, <String>['A', 'D', 'E']);
    });

    test('restores from the original snapshot when remove mutates then throws', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      final Future<bool> operation = replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async => items.addAll(added),
        removeItemAt: (int index) async {
          items.removeAt(index);
          if (index == 1) throw StateError('platform remove failed');
        },
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      await expectLater(operation, throwsA(isA<StateError>()));
      expect(items, <String>['A', 'B', 'C']);
    });

    test('treats a native advance during the final removal as applied', () async {
      final List<String> items = <String>['A', 'B', 'C'];
      int current = 0;
      final bool applied = await replaceUpcomingInPlaylist<String>(
        readItems: () => items,
        readCurrentIndex: () => current,
        addItems: (List<String> added) async => items.addAll(added),
        removeItemAt: (int index) async {
          items.removeAt(index);
          if (index == 1) current = 1; // native advances to the added tail item
        },
        removeRange: (int start, int end) async => items.removeRange(start, end),
        insertItemAt: (int index, String item) async => items.insert(index, item),
        fromIndex: 1,
        added: const <String>['D', 'E'],
      );

      expect(applied, isTrue);
      expect(items, <String>['A', 'D', 'E']);
      expect(current, 1);
    });
  });

  group('JustAudioTimelinePort native queue', () {
    test('fresh port refuses queue mutations before a queue has loaded', () async {
      final _Harness h = _newHarness();
      final bool applied = await h.port.replaceUpcoming(
        const <String>['https://cdn.example/a.m4a'],
        expectedCurrentIndex: 0,
      );
      await h.port.advanceToNextQueueItem();

      expect(applied, isFalse);
      expect(
        h.log.where((String entry) =>
            entry.startsWith('player.replaceUpcomingUrls') ||
            entry == 'player.seekToNext'),
        isEmpty,
      );
    });

    test(
      'loadQueue passes all URLs and initialPosition, and replaceUpcoming swaps tail without stop',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(
          const <String>[
            'https://cdn.example/a.m4a',
            'https://cdn.example/b.m4a',
          ],
          volume: 0.7,
          initialPosition: const Duration(seconds: 42),
        );
        expect(h.player.setUrlsCalls, <List<String>>[
          <String>['https://cdn.example/a.m4a', 'https://cdn.example/b.m4a'],
        ]);
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);

        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        await _settle();
        h.log.clear();

        final bool applied = await h.port.replaceUpcoming(
          const <String>[
            'https://cdn.example/c.m4a',
            'https://cdn.example/d.m4a',
          ],
          expectedCurrentIndex: 0,
        );
        expect(applied, isTrue);
        expect(
          h.log.where((String entry) => entry == 'player.stop'),
          isEmpty,
          reason: 'hot-swapping upcoming items must never stop active playback',
        );
        expect(h.player.replaceUpcomingCalls, hasLength(1));
        expect(h.player.replaceUpcomingCalls.single.fromIndex, 1);
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/c.m4a',
          'https://cdn.example/d.m4a',
        ]);
      },
    );

    test(
      'replaceUpcoming refuses a stale expected index without touching the native queue',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitIndex(1);
        await _settle();
        expect(h.port.currentIndex, 1);
        h.log.clear();

        final bool applied = await h.port.replaceUpcoming(
          const <String>['https://cdn.example/c.m4a'],
          expectedCurrentIndex: 0,
        );

        expect(applied, isFalse);
        expect(h.player.replaceUpcomingCalls, isEmpty);
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        expect(
          h.log.where((String entry) => entry == 'player.stop'),
          isEmpty,
        );
      },
    );

    test(
      'replaceUpcoming reports false when the driver rolls back a conflicted mutation',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.replaceUpcomingResult = false;

        final bool applied = await h.port.replaceUpcoming(
          const <String>['https://cdn.example/c.m4a'],
          expectedCurrentIndex: 0,
        );

        expect(applied, isFalse);
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
      },
    );

    test(
      'advanceToNextQueueItem calls seekToNext without stopping or reloading the queue',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.log.clear();

        await h.port.advanceToNextQueueItem();
        await _settle();

        expect(h.log, contains('player.seekToNext'));
        expect(
          h.log.where((String entry) => entry == 'player.stop'),
          isEmpty,
        );
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        expect(h.port.currentIndex, 1);
        expect(h.indices, contains(1));
      },
    );

    test(
      'replaceUpcoming queued during an in-flight native seek waits for the new index',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
          'https://cdn.example/c.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        final Completer<void> gate = Completer<void>();
        h.player.pendingSeekNext = gate;

        final Future<void> advance = h.port.advanceToNextQueueItem();
        final Future<bool> replace = h.port.replaceUpcoming(
          const <String>['https://cdn.example/d.m4a'],
          expectedCurrentIndex: 0,
        );
        await _settle();
        expect(
          h.player.replaceUpcomingCalls,
          isEmpty,
          reason: 'tail mutation must wait behind the in-flight native seek',
        );

        gate.complete();
        await advance;
        expect(await replace, isFalse);
        expect(h.player.replaceUpcomingCalls, isEmpty);
        expect(h.port.currentIndex, 1);
        expect(h.player.activeQueue, <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
          'https://cdn.example/c.m4a',
        ]);
      },
    );

    test(
      'currentIndexStream forwards index changes and rearms completion latch',
      () async {
        final _Harness h = _newHarness();
        await h.port.loadQueue(const <String>[
          'https://cdn.example/a.m4a',
          'https://cdn.example/b.m4a',
        ]);
        await h.port.play();
        h.player.emitState(PlayerState(true, ProcessingState.ready));
        h.player.emitIndex(1);
        await _settle();

        expect(h.indices, <int?>[1]);
        h.player.emitState(PlayerState(true, ProcessingState.completed));
        await _settle();
        expect(
          h.eventTypes,
          contains(TimelineAudioEventType.completed),
        );
      },
    );
  });
}
