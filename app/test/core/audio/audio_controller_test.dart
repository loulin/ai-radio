import 'dart:async';

import 'package:ai_radio/src/app/app_config.dart';
import 'package:ai_radio/src/core/audio/audio_controller.dart';
import 'package:ai_radio/src/core/audio/audio_focus_port.dart';
import 'package:ai_radio/src/core/audio/audio_playback_port.dart';
import 'package:ai_radio/src/core/audio/pcm_playback_engine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAudioPlaybackPort implements AudioPlaybackPort {
  final StreamController<AudioPlaybackStatus> _statusController =
      StreamController<AudioPlaybackStatus>.broadcast();
  final List<Uri> startedUris = <Uri>[];
  final List<bool> muteCalls = <bool>[];
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  bool? muted;
  Object? startFailure;
  Object? muteFailure;

  @override
  int bufferedMillis = 0;

  @override
  Stream<AudioPlaybackStatus> get status => _statusController.stream;

  @override
  Future<void> start(Uri listenUri) async {
    startCalls++;
    startedUris.add(listenUri);
    final failure = startFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> setMuted(bool muted) async {
    muteCalls.add(muted);
    this.muted = muted;
    final failure = muteFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (!_statusController.isClosed) await _statusController.close();
  }

  void emit(AudioPlaybackStatus status) {
    if (!_statusController.isClosed) _statusController.add(status);
  }
}

class FakeAudioFocusPort implements AudioFocusPort {
  final StreamController<void> _pauseRequests =
      StreamController<void>.broadcast();
  int activateCalls = 0;
  int deactivateCalls = 0;
  int disposeCalls = 0;

  @override
  Stream<void> get pauseRequests => _pauseRequests.stream;

  void requestPause() {
    if (!_pauseRequests.isClosed) _pauseRequests.add(null);
  }

  @override
  Future<void> activate() async {
    activateCalls++;
  }

  @override
  Future<void> deactivate() async {
    deactivateCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (!_pauseRequests.isClosed) await _pauseRequests.close();
  }
}

class _Harness {
  _Harness({AudioRetryPolicy? retryPolicy}) {
    container = ProviderContainer(
      overrides: [
        audioPlaybackPortProvider.overrideWithValue(port),
        audioFocusPortProvider.overrideWithValue(focus),
        audioRetryPolicyProvider.overrideWithValue(
          retryPolicy ??
              const AudioRetryPolicy(
                initialDelay: Duration.zero,
                maxDelay: Duration.zero,
              ),
        ),
        audioListenUriProvider.overrideWithValue(listenUri),
      ],
    );
    container.read(audioControllerProvider);
  }

  final FakeAudioPlaybackPort port = FakeAudioPlaybackPort();
  final FakeAudioFocusPort focus = FakeAudioFocusPort();
  final Uri listenUri = Uri.parse(
    'ws://127.0.0.1:3310/ws/media/rooms/main/listen',
  );
  late final ProviderContainer container;
  bool _disposed = false;

  AudioController get controller =>
      container.read(audioControllerProvider.notifier);
  AudioState get state => container.read(audioControllerProvider);

  Future<void> settle([int turns = 8]) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> start() async {
    final future = controller.startListening();
    await settle();
    await future;
    await settle();
  }

  Future<void> listen() async {
    await start();
    port.emit(AudioPlaybackStatus.playing);
    await settle();
    expect(state.phase, AudioPhase.listening);
  }

  void disposeNow() {
    if (_disposed) return;
    _disposed = true;
    container.dispose();
  }

  Future<void> dispose() async {
    disposeNow();
    await settle();
  }
}

void main() {
  group('AudioRetryPolicy', () {
    test('grows 1 s by 1.5x and caps at 10 s', () {
      const policy = AudioRetryPolicy();
      expect(policy.delayFor(0), const Duration(seconds: 1));
      expect(policy.delayFor(1), const Duration(milliseconds: 1500));
      expect(policy.delayFor(2), const Duration(milliseconds: 2250));
      expect(policy.delayFor(3), const Duration(milliseconds: 3375));
      expect(policy.delayFor(20), const Duration(seconds: 10));
    });

    test('rejects a negative attempt', () {
      expect(() => const AudioRetryPolicy().delayFor(-1), throwsRangeError);
    });

    test('zero delay policy is supported for tests', () {
      const policy = AudioRetryPolicy(
        initialDelay: Duration.zero,
        maxDelay: Duration.zero,
      );
      expect(policy.delayFor(0), Duration.zero);
      expect(policy.delayFor(12), Duration.zero);
    });
  });

  group('AudioController', () {
    test(
      'starts in notStarted and reaches listening only after playing',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        expect(h.state.phase, AudioPhase.notStarted);
        expect(h.state.isActive, isFalse);

        final future = h.controller.startListening();
        expect(h.state.phase, AudioPhase.starting);
        await h.settle();
        await future;
        expect(h.state.phase, AudioPhase.starting);
        expect(h.port.startedUris, [h.listenUri]);
        expect(h.port.startCalls, 1);
        expect(h.focus.activateCalls, 1);

        h.port.emit(AudioPlaybackStatus.buffering);
        await h.settle();
        expect(h.state.phase, AudioPhase.starting);

        h.port.emit(AudioPlaybackStatus.playing);
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
        expect(h.state.retryAttempt, 0);
        expect(h.state.isActive, isTrue);
      },
    );

    test('startListening is idempotent while starting or listening', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      final a = h.controller.startListening();
      final b = h.controller.startListening();
      await Future.wait([a, b]);
      await h.settle();
      expect(h.port.startCalls, 1);

      h.port.emit(AudioPlaybackStatus.playing);
      await h.settle();
      await h.controller.startListening();
      await h.settle();
      expect(h.port.startCalls, 1);
      expect(h.state.phase, AudioPhase.listening);
    });

    test(
      'toggle pauses and resumes locally without another port.start',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.start();
        h.port.emit(AudioPlaybackStatus.playing);
        await h.settle();

        await h.controller.toggle();
        await h.settle();
        expect(h.state.phase, AudioPhase.paused);
        expect(h.port.muted, isTrue);
        expect(h.port.muteCalls.last, isTrue);
        expect(h.port.startCalls, 1);

        await h.controller.toggle();
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
        expect(h.port.muted, isFalse);
        expect(h.port.muteCalls.last, isFalse);
        expect(h.port.startCalls, 1);
      },
    );

    test(
      'toggle starting from notStarted and is a no-op while starting',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.controller.toggle();
        await h.settle();
        expect(h.state.phase, AudioPhase.starting);
        expect(h.port.startCalls, 1);

        await h.controller.toggle();
        await h.settle();
        expect(h.state.phase, AudioPhase.starting);
        expect(h.port.startCalls, 1);
        expect(h.port.stopCalls, 0);
      },
    );

    test(
      'stopListening resets state, stops the port, and ignores late events',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.listen();

        await h.controller.stopListening();
        expect(h.state.phase, AudioPhase.notStarted);
        expect(h.port.stopCalls, 1);
        expect(h.focus.deactivateCalls, 1);

        h.port.emit(AudioPlaybackStatus.playing);
        h.port.emit(AudioPlaybackStatus.disconnected);
        await h.settle();
        expect(h.state.phase, AudioPhase.notStarted);
        expect(h.port.startCalls, 1);

        // Stopping again is a no-op.
        await h.controller.stopListening();
        await h.settle();
        expect(h.port.stopCalls, 1);
      },
    );

    test(
      'a disconnect while listening reconnects and playing restores listening',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.listen();

        h.port.emit(AudioPlaybackStatus.disconnected);
        await h.settle();
        expect(h.state.phase, AudioPhase.reconnecting);
        expect(h.state.retryAttempt, 1);
        expect(h.port.startCalls, 2);
        expect(h.port.startedUris.last, h.listenUri);

        h.port.emit(AudioPlaybackStatus.buffering);
        await h.settle();
        expect(h.state.phase, AudioPhase.reconnecting);

        h.port.emit(AudioPlaybackStatus.playing);
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
        expect(h.state.retryAttempt, 0);
      },
    );

    test('a disconnect while starting also enters the retry loop', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.start();
      expect(h.state.phase, AudioPhase.starting);

      h.port.emit(AudioPlaybackStatus.disconnected);
      await h.settle();
      expect(h.state.phase, AudioPhase.reconnecting);
      expect(h.port.startCalls, 2);

      h.port.emit(AudioPlaybackStatus.playing);
      await h.settle();
      expect(h.state.phase, AudioPhase.listening);
    });

    testWidgets(
      'reconnect uses 1 s, 1.5 s, 2.25 s backoff and dispose cancels it',
      (tester) async {
        final h = _Harness(retryPolicy: const AudioRetryPolicy());
        h.controller.startListening();
        await tester.pump();
        expect(h.port.startCalls, 1);
        h.port.emit(AudioPlaybackStatus.playing);
        await tester.pump();
        expect(h.state.phase, AudioPhase.listening);

        h.port.emit(AudioPlaybackStatus.disconnected);
        await tester.pump();
        expect(h.state.phase, AudioPhase.reconnecting);
        await tester.pump(const Duration(milliseconds: 999));
        expect(h.port.startCalls, 1);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(h.port.startCalls, 2);

        h.port.emit(AudioPlaybackStatus.disconnected);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1499));
        expect(h.port.startCalls, 2);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(h.port.startCalls, 3);

        h.port.emit(AudioPlaybackStatus.disconnected);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 2249));
        expect(h.port.startCalls, 3);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(h.port.startCalls, 4);

        h.port.emit(AudioPlaybackStatus.disconnected);
        await tester.pump();
        h.disposeNow();
        await tester.pump(const Duration(seconds: 30));
        expect(h.port.startCalls, 4);
        expect(h.port.disposeCalls, 1);
        expect(h.focus.disposeCalls, 1);
        await tester.pump();
      },
    );

    test('stopListening cancels a pending reconnect timer', () async {
      final h = _Harness(
        retryPolicy: const AudioRetryPolicy(
          initialDelay: Duration(seconds: 30),
          maxDelay: Duration(seconds: 30),
        ),
      );
      addTearDown(h.dispose);
      await h.listen();
      h.port.emit(AudioPlaybackStatus.disconnected);
      await h.settle();
      expect(h.state.phase, AudioPhase.reconnecting);
      expect(h.port.startCalls, 1);

      await h.controller.stopListening();
      expect(h.state.phase, AudioPhase.notStarted);
      await h.settle();
      expect(h.port.startCalls, 1);
    });

    test(
      'an engine error enters error and can be retried by the user',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.listen();

        h.port.emit(AudioPlaybackStatus.error);
        await h.settle();
        expect(h.state.phase, AudioPhase.error);
        expect(h.state.isActive, isFalse);
        expect(h.port.stopCalls, 1);
        expect(h.focus.deactivateCalls, 1);

        h.port.emit(AudioPlaybackStatus.disconnected);
        await h.settle();
        expect(h.state.phase, AudioPhase.error);
        expect(h.port.startCalls, 1);

        await h.controller.startListening();
        await h.settle();
        expect(h.state.phase, AudioPhase.starting);
        expect(h.port.startCalls, 2);
        h.port.emit(AudioPlaybackStatus.playing);
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
      },
    );

    test(
      'a throwing port.start enters error, and startListening can retry',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        h.port.startFailure = Exception('boom');
        await h.controller.startListening();
        await h.settle();
        expect(h.state.phase, AudioPhase.error);
        expect(h.port.startCalls, 1);
        expect(h.port.stopCalls, 1);

        h.port.startFailure = null;
        await h.controller.startListening();
        await h.settle();
        expect(h.state.phase, AudioPhase.starting);
        expect(h.port.startCalls, 2);
      },
    );

    test(
      'an audio focus interruption pauses local audio and does not auto-resume',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.listen();

        h.focus.requestPause();
        await h.settle();
        expect(h.state.phase, AudioPhase.paused);
        expect(h.port.muted, isTrue);
        expect(h.port.startCalls, 1);

        // No further focus event may start playback again.
        await h.settle(20);
        expect(h.state.phase, AudioPhase.paused);

        await h.controller.resumeLocal();
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
        expect(h.port.muted, isFalse);
      },
    );

    test('focus pause is ignored before the user starts listening', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.focus.requestPause();
      await h.settle();
      expect(h.state.phase, AudioPhase.notStarted);
      expect(h.port.muteCalls, isEmpty);
    });

    test('pauseLocal is a no-op in notStarted', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.controller.pauseLocal();
      expect(h.state.phase, AudioPhase.notStarted);
      expect(h.port.muteCalls, isEmpty);
    });

    test(
      'pauseLocal during starting pauses, and playing does not override it',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.start();
        expect(h.state.phase, AudioPhase.starting);

        await h.controller.pauseLocal();
        await h.settle();
        expect(h.state.phase, AudioPhase.paused);
        expect(h.port.muted, isTrue);

        h.port.emit(AudioPlaybackStatus.playing);
        await h.settle();
        expect(h.state.phase, AudioPhase.paused);
        // The controller re-applies the mute if the engine reports playing.
        expect(h.port.muteCalls.length, greaterThanOrEqualTo(2));
        expect(h.port.muteCalls.last, isTrue);
      },
    );

    test(
      'pausing during reconnecting is retained once the session returns',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        await h.listen();
        h.port.emit(AudioPlaybackStatus.disconnected);
        await h.settle();
        expect(h.state.phase, AudioPhase.reconnecting);

        await h.controller.pauseLocal();
        await h.settle();
        expect(h.state.phase, AudioPhase.reconnecting);
        expect(h.port.muted, isTrue);

        h.port.emit(AudioPlaybackStatus.paused);
        await h.settle();
        expect(h.state.phase, AudioPhase.paused);
        expect(h.state.retryAttempt, 0);

        await h.controller.resumeLocal();
        await h.settle();
        expect(h.state.phase, AudioPhase.listening);
        expect(h.port.muted, isFalse);
      },
    );

    test(
      'dispose cancels subscriptions, releases the port, and deactivates focus',
      () async {
        final h = _Harness();
        await h.listen();

        await h.dispose();
        expect(h.port.disposeCalls, 1);
        expect(h.focus.disposeCalls, 1);
        expect(h.focus.deactivateCalls, 1);

        // Disposing again is harmless.
        await h.dispose();
        expect(h.port.disposeCalls, 1);
      },
    );

    testWidgets('dispose is a no-op for pending reconnect work', (
      tester,
    ) async {
      final h = _Harness(
        retryPolicy: const AudioRetryPolicy(
          initialDelay: Duration(milliseconds: 20),
          maxDelay: Duration(milliseconds: 20),
        ),
      );
      h.controller.startListening();
      await tester.pump();
      h.port.emit(AudioPlaybackStatus.playing);
      await tester.pump();
      h.port.emit(AudioPlaybackStatus.disconnected);
      await tester.pump();
      expect(h.port.startCalls, 1);
      h.disposeNow();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(h.port.startCalls, 1);
      expect(h.port.disposeCalls, 1);
    });

    test('startListening while paused resumes local playback', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.listen();
      await h.controller.pauseLocal();
      await h.settle();
      expect(h.state.phase, AudioPhase.paused);

      await h.controller.startListening();
      await h.settle();
      expect(h.state.phase, AudioPhase.listening);
      expect(h.port.muted, isFalse);
      expect(h.port.startCalls, 1);
    });

    test('stopListening during starting ignores later port events', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.start();
      expect(h.state.phase, AudioPhase.starting);
      await h.controller.stopListening();
      await h.settle();
      expect(h.state.phase, AudioPhase.notStarted);
      expect(h.port.stopCalls, 1);
      h.port.emit(AudioPlaybackStatus.playing);
      h.port.emit(AudioPlaybackStatus.disconnected);
      await h.settle();
      expect(h.state.phase, AudioPhase.notStarted);
      expect(h.port.startCalls, 1);
    });

    test('the listen URI provider follows appConfigProvider.listenUri', () {
      final container = ProviderContainer(
        overrides: [
          appConfigProvider.overrideWithValue(
            AppConfig(
              controlBaseUri: Uri.parse('https://control.example'),
              mediaBaseUri: Uri.parse('https://media.example'),
              roomSlug: 'main',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        container.read(audioListenUriProvider).toString(),
        'wss://media.example/ws/media/rooms/main/listen',
      );
    });

    test('the default port provider exposes a PcmPlaybackEngine', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(audioPlaybackPortProvider),
        isA<PcmPlaybackEngine>(),
      );
    });
  });
}
