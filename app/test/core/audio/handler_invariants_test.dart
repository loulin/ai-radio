import 'dart:async';

import 'package:ai_radio/src/core/audio/radio_audio_handler.dart';
import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../launch/support/fake_timeline_port.dart';
import '../launch/support/launch_fixtures.dart';

const String _trackA = '11111111-1111-4111-8111-111111111111';
const String _trackB = '22222222-2222-4222-8222-222222222222';

Map<String, dynamic> _nowA({int offsetMs = 50000, double durationSec = 600}) {
  return nowJson(
    serverTimeMs: 1000000,
    scheduleVersion: 42,
    trackId: _trackA,
    title: 'Neon Rain on the Overpass',
    durationSec: durationSec,
    startedAtMs: 1000000 - offsetMs,
    offsetSec: offsetMs ~/ 1000,
    nextTitle: 'Paper Lanterns',
  );
}

Map<String, dynamic> _nowB() {
  return nowJson(
    serverTimeMs: 1000000,
    scheduleVersion: 44,
    trackId: _trackB,
    trackNo: 232,
    title: 'Paper Lanterns',
    caption: 'A gentle duet for the small hours.',
    durationSec: 150,
    startedAtMs: 1000000 - 1000,
    offsetSec: 1,
    audioPath: '/tracks/$_trackB.m4a',
    nextTrackId: '33333333-3333-4333-8333-333333333333',
    nextTitle: 'Third Song',
  );
}

class _RecordingTransport implements LaunchTransport {
  _RecordingTransport(this.onNow, {this.onOther});

  final Future<LaunchHttpResponse> Function() onNow;
  final Future<LaunchHttpResponse> Function(LaunchHttpRequest request)? onOther;
  final List<LaunchHttpRequest> requests = <LaunchHttpRequest>[];

  int get nowRequests => requests
      .where((LaunchHttpRequest r) => r.uri.path == '/v1/station/now')
      .length;

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) {
    requests.add(request);
    if (request.uri.path == '/v1/station/now') {
      return onNow();
    }
    if (onOther != null) {
      return onOther!(request);
    }
    return Future<LaunchHttpResponse>.value(
      jsonResponse(404, <String, dynamic>{'title': 'Not found'}),
    );
  }
}

/// Holds selected `/v1/station/now` responses open so tests can deliver them
/// after a pause or sleep expiry.
class _DeferredNowTransport implements LaunchTransport {
  bool deferNext = false;
  final List<Completer<LaunchHttpResponse>> pending =
      <Completer<LaunchHttpResponse>>[];
  int nowRequests = 0;

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) {
    if (request.uri.path != '/v1/station/now') {
      return Future<LaunchHttpResponse>.value(
        jsonResponse(404, <String, dynamic>{'title': 'Not found'}),
      );
    }
    nowRequests++;
    if (deferNext) {
      final Completer<LaunchHttpResponse> completer =
          Completer<LaunchHttpResponse>();
      pending.add(completer);
      return completer.future;
    }
    return Future<LaunchHttpResponse>.value(jsonResponse(200, _nowA()));
  }

  void completeNext(Map<String, dynamic> body) {
    pending.removeAt(0).complete(jsonResponse(200, body));
  }

  void completeAll() {
    while (pending.isNotEmpty) {
      completeNext(_nowA());
    }
  }
}

class _GatedPlayPort extends FakeTimelineAudioPort {
  final Completer<void> playGate = Completer<void>();
  int playCalls = 0;

  @override
  Future<void> play() async {
    playCalls++;
    await playGate.future;
    return super.play();
  }
}

class _GatedLoadPort extends FakeTimelineAudioPort {
  final Completer<void> loadGate = Completer<void>();
  int loadCalls = 0;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    loadCalls++;
    await loadGate.future;
    return super.load(url, volume: volume);
  }
}

/// Counts play attempts while delegating failure behavior to the fake's
/// [FakeTimelineAudioPort.failPlayWith] hook.
class _CountingPlayPort extends FakeTimelineAudioPort {
  int playCalls = 0;

  @override
  Future<void> play() async {
    playCalls++;
    return super.play();
  }
}

ProviderContainer _makeContainer({
  required LaunchTransport transport,
  required FakeTimelineAudioPort port,
  int Function()? monotonicMs,
}) {
  return ProviderContainer(
    overrides: [
      launchEnvironmentProvider.overrideWithValue(
        LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{},
          isRelease: false,
        ),
      ),
      bootstrapFetcherProvider.overrideWithValue(
        FakeBootstrapFetcher((Uri url) async => bootstrapJson()),
      ),
      launchTransportProvider.overrideWithValue(transport),
      timelineAudioPortProvider.overrideWithValue(port),
      timelineMonotonicMsProvider.overrideWithValue(
        monotonicMs ?? () => DateTime.now().millisecondsSinceEpoch,
      ),
      guestTokenStorageProvider.overrideWithValue(InMemoryGuestTokenStorage()),
    ],
  );
}

Future<void> _settle([int ms = 20]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _waitFor(bool Function() condition, String label) async {
  final Stopwatch watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 2)) {
      fail('timed out waiting for $label');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'handler reports resume/buffering intent while the port is still silent, then follows real state',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _GatedPlayPort port = _GatedPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      final Future<void> startFuture = controller.start();
      try {
        await _waitFor(
          () => port.playCalls == 1 && state().hasTrack,
          'controller to reach play',
        );
        // Controller state is buffering with a real track, but the port has
        // not produced audio yet (`port.playing` is still false).
        expect(state().phase, TimelinePhase.buffering);
        expect(state().isPlaying, isFalse);
        expect(port.playing, isFalse);
        expect(handler.mediaItem.value?.title, 'Neon Rain on the Overpass');
        expect(
          handler.playbackState.value.playing,
          isTrue,
          reason: 'buffering with a track must keep playback intent',
        );
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.buffering,
        );
        expect(
          handler.playbackState.value.controls.map(
            (MediaControl c) => c.action,
          ),
          <MediaAction>[MediaAction.pause],
        );

        port.playGate.complete();
        await startFuture;
        await _settle();
        expect(state().phase, TimelinePhase.playing);
        expect(port.playing, isTrue);
        expect(handler.playbackState.value.playing, isTrue);
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.ready,
        );

        await handler.pause();
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
        expect(
          handler.playbackState.value.controls.map(
            (MediaControl c) => c.action,
          ),
          <MediaAction>[MediaAction.play],
        );
        expect(
          handler.mediaItem.value?.title,
          'Neon Rain on the Overpass',
          reason: 'paused Now Playing keeps the last real track',
        );
      } finally {
        if (!port.playGate.isCompleted) port.playGate.complete();
        await startFuture;
      }
    },
  );

  test(
    'sleep expiry keeps the handler paused across timers and lifecycle callbacks',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        final _RecordingTransport transport = _RecordingTransport(
          () async => jsonResponse(200, _nowA()),
        );
        final ProviderContainer container = _makeContainer(
          transport: transport,
          port: port,
          monotonicMs: () => async.elapsed.inMilliseconds,
        );
        addTearDown(container.dispose);
        final RadioAudioHandler handler = RadioAudioHandler(
          container: container,
        );
        final subscription = attachRadioAudioHandler(container, handler);
        addTearDown(subscription.close);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);
        final List<PlaybackState> emitted = <PlaybackState>[];
        final stateSubscription = handler.playbackState.listen(emitted.add);
        addTearDown(stateSubscription.cancel);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        expect(state().phase, TimelinePhase.playing);
        expect(handler.playbackState.value.playing, isTrue);
        expect(port.playing, isTrue);

        controller.setSleepTimer(const Duration(seconds: 2));
        async.flushMicrotasks();
        expect(state().sleepRemainingSec, 2);
        expect(handler.playbackState.value.playing, isTrue);

        async.elapse(const Duration(milliseconds: 2250));
        async.flushMicrotasks();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(port.volumes.last, closeTo(0.0, 0.001));
        expect(handler.playbackState.value.playing, isFalse);
        expect(
          handler.playbackState.value.controls.map(
            (MediaControl c) => c.action,
          ),
          <MediaAction>[MediaAction.play],
        );
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.ready,
        );

        final int nowAtPause = transport.nowRequests;
        final int loadsAtPause = port.loadCount;
        final int emittedAtPause = emitted.length;

        async.elapse(const Duration(seconds: 60));
        async.flushMicrotasks();
        controller.onAppResumed();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        controller.onGateCleared();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();

        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(port.loadCount, loadsAtPause);
        expect(transport.nowRequests, nowAtPause);
        expect(handler.playbackState.value.playing, isFalse);
        expect(
          emitted
              .skip(emittedAtPause)
              .where((PlaybackState s) => s.playing)
              .toList(),
          isEmpty,
          reason: 'no callback after expiry may advertise playing intent',
        );
      });
    },
  );

  test(
    'a stale poll response arriving after sleep expiry must not load or advertise intent',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        final _DeferredNowTransport transport = _DeferredNowTransport();
        final ProviderContainer container = _makeContainer(
          transport: transport,
          port: port,
          monotonicMs: () => async.elapsed.inMilliseconds,
        );
        addTearDown(container.dispose);
        final RadioAudioHandler handler = RadioAudioHandler(
          container: container,
        );
        final subscription = attachRadioAudioHandler(container, handler);
        addTearDown(subscription.close);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);
        final List<PlaybackState> emitted = <PlaybackState>[];
        final stateSubscription = handler.playbackState.listen(emitted.add);
        addTearDown(stateSubscription.cancel);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        expect(state().phase, TimelinePhase.playing);
        expect(port.playing, isTrue);

        // Start a poll whose response stays in flight across sleep expiry.
        transport.deferNext = true;
        controller.onAppResumed();
        async.flushMicrotasks();
        expect(transport.pending, hasLength(1));

        controller.setSleepTimer(const Duration(seconds: 1));
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 1250));
        async.flushMicrotasks();
        expect(state().phase, TimelinePhase.paused);
        expect(handler.playbackState.value.playing, isFalse);
        final int loadsAtPause = port.loadCount;
        final int emittedAtPause = emitted.length;

        // The station has moved on to the next track by the time the
        // pre-expiry poll response lands.
        transport.completeNext(_nowB());
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        async.flushMicrotasks();

        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(
          port.loadCount,
          loadsAtPause,
          reason: 'a late callback must not load audio after expiry',
        );
        expect(
          emitted
              .skip(emittedAtPause)
              .where((PlaybackState s) => s.playing)
              .toList(),
          isEmpty,
          reason: 'a late callback must not revive playing intent',
        );
        expect(handler.playbackState.value.playing, isFalse);
      });
    },
  );

  test(
    'a port error delivered after a manual pause must not auto-restart playback',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        final _RecordingTransport transport = _RecordingTransport(
          () async => jsonResponse(200, _nowA()),
        );
        final ProviderContainer container = _makeContainer(
          transport: transport,
          port: port,
          monotonicMs: () => async.elapsed.inMilliseconds,
        );
        addTearDown(container.dispose);
        final RadioAudioHandler handler = RadioAudioHandler(
          container: container,
        );
        final subscription = attachRadioAudioHandler(container, handler);
        addTearDown(subscription.close);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        expect(state().phase, TimelinePhase.playing);
        expect(port.playing, isTrue);

        handler.pause();
        async.flushMicrotasks();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
        final int nowAtPause = transport.nowRequests;
        final int loadsAtPause = port.loadCount;

        port.emitError('late decoder error');
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 100));
        async.flushMicrotasks();

        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(transport.nowRequests, nowAtPause);
        expect(port.loadCount, loadsAtPause);
        expect(handler.playbackState.value.playing, isFalse);
      });
    },
  );

  test(
    'a pause gesture while resume is fetching live cancels the pending resume',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final _DeferredNowTransport transport = _DeferredNowTransport();
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      expect(state().phase, TimelinePhase.playing);
      await handler.pause();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);

      transport.deferNext = true;
      final Future<void> playFuture = handler.play();
      try {
        await _waitFor(
          () => transport.pending.isNotEmpty,
          'resume now request to be in flight',
        );
        await _settle();
        expect(state().phase, TimelinePhase.buffering);
        expect(
          handler.playbackState.value.playing,
          isTrue,
          reason: 'a resume in flight advertises playback intent',
        );

        await handler.pause();
        await _settle();
        expect(
          handler.playbackState.value.playing,
          isFalse,
          reason: 'Pause must withdraw the pending resume intent',
        );
        expect(state().phase, TimelinePhase.paused);

        transport.completeNext(_nowA());
        await playFuture;
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
      } finally {
        transport.completeAll();
        await playFuture;
        await _settle();
      }
    },
  );

  test(
    'fallback resume still starts the backup playlist after a manual pause',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => throw LaunchApiException.network(),
        onOther: (LaunchHttpRequest request) async {
          if (request.uri.path == '/manifests/fallback.json') {
            return jsonResponse(200, fallbackManifestJson(epochMs: 0));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      expect(state().source, TimelineSource.fallback);
      expect(state().phase, TimelinePhase.fallback);
      expect(port.playing, isTrue);
      expect(handler.playbackState.value.playing, isTrue);

      await handler.pause();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      expect(state().source, TimelineSource.fallback);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      final int loadsAtPause = port.loadCount;

      await handler.play();
      await _settle();
      expect(state().phase, TimelinePhase.fallback);
      expect(state().source, TimelineSource.fallback);
      expect(state().trackId, isNotNull);
      expect(port.loadCount, loadsAtPause + 1);
      expect(port.playing, isTrue);
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.pause],
      );
    },
  );

  test(
    'pause while startLiveSegment awaits load cancels seeking and play',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _GatedLoadPort port = _GatedLoadPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      final Future<void> startFuture = controller.start();
      try {
        await _waitFor(
          () => port.loadCalls == 1 && state().hasTrack,
          'controller to await port.load',
        );
        expect(state().phase, TimelinePhase.buffering);
        expect(port.playing, isFalse);
        expect(handler.playbackState.value.playing, isTrue);

        await handler.pause();
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(handler.playbackState.value.playing, isFalse);

        port.loadGate.complete();
        await startFuture;
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(port.seeks, isEmpty);
        expect(handler.playbackState.value.playing, isFalse);
      } finally {
        if (!port.loadGate.isCompleted) port.loadGate.complete();
        await startFuture;
      }
    },
  );

  test(
    'pause while startLiveSegment awaits play stops the late-starting audio',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _GatedPlayPort port = _GatedPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      final Future<void> startFuture = controller.start();
      try {
        await _waitFor(
          () => port.playCalls == 1 && state().hasTrack,
          'controller to await port.play',
        );
        expect(state().phase, TimelinePhase.buffering);
        expect(handler.playbackState.value.playing, isTrue);

        await handler.pause();
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(handler.playbackState.value.playing, isFalse);

        port.playGate.complete();
        await startFuture;
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.playing, isFalse);
        expect(handler.playbackState.value.playing, isFalse);
        expect(
          handler.playbackState.value.controls.map(
            (MediaControl c) => c.action,
          ),
          <MediaAction>[MediaAction.play],
        );
      } finally {
        if (!port.playGate.isCompleted) port.playGate.complete();
        await startFuture;
      }
    },
  );

  test(
    'a late external paused event during load latches paused until Play',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _GatedLoadPort port = _GatedLoadPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      final Future<void> startFuture = controller.start();
      try {
        await _waitFor(
          () => port.loadCalls == 1 && state().hasTrack,
          'controller to await port.load',
        );
        final int requestsBeforeEvent = transport.nowRequests;
        port.emitExternalPause();
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(handler.playbackState.value.playing, isFalse);

        port.loadGate.complete();
        await startFuture;
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.seeks, isEmpty);
        expect(port.playing, isFalse);

        await controller.onAppResumed();
        await _settle();
        expect(state().phase, TimelinePhase.paused);
        expect(port.loadCount, 1);
        expect(transport.nowRequests, requestsBeforeEvent);

        await handler.play();
        await _waitFor(
          () => state().phase == TimelinePhase.playing,
          'explicit Play to rejoin after external pause',
        );
        expect(transport.nowRequests, requestsBeforeEvent + 1);
        expect(port.loadCount, 2);
        expect(port.playing, isTrue);
      } finally {
        if (!port.loadGate.isCompleted) port.loadGate.complete();
        await startFuture;
      }
    },
  );

  test(
    'initial start with a rejecting port.play ends in explicit error, never playing',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort()
        ..failPlayWith = StateError('audio session activation denied');
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
        onOther: (LaunchHttpRequest request) async {
          if (request.uri.path == '/manifests/fallback.json') {
            return jsonResponse(200, fallbackManifestJson(epochMs: 0));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();

      expect(state().phase, TimelinePhase.error);
      expect(state().isError, isTrue);
      expect(state().isPlaying, isFalse);
      expect(state().isFallback, isTrue);
      expect(state().isFallbackFromLive, isTrue);
      expect(state().errorMessage, isNotEmpty);
      expect(port.playCalls, 3, reason: 'two live attempts then fallback');
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );
    },
  );

  test(
    'live port.play rejection can still fall back to a working backup playlist',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort()
        ..failPlayWith = StateError('audio session activation denied');
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
        onOther: (LaunchHttpRequest request) async {
          if (request.uri.path == '/manifests/fallback.json') {
            port.failPlayWith = null;
            return jsonResponse(200, fallbackManifestJson(epochMs: 0));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();

      expect(state().phase, TimelinePhase.fallback);
      expect(state().isFallback, isTrue);
      expect(state().source, TimelineSource.fallback);
      expect(state().isPlaying, isTrue);
      expect(port.playCalls, 3);
      expect(port.playing, isTrue);
      expect(handler.playbackState.value.playing, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );
    },
  );

  test(
    'manual live resume denied by port.play ends in error without play intent',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);
      expect(handler.playbackState.value.playing, isTrue);

      await handler.pause();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      final int nowBefore = transport.nowRequests;
      final int loadsBefore = port.loadCount;

      port.failPlayWith = StateError('audio session activation denied');
      await handler.play();
      await _settle();

      expect(state().phase, TimelinePhase.error);
      expect(state().isError, isTrue);
      expect(state().isPlaying, isFalse);
      expect(state().errorMessage, contains("Couldn't rejoin"));
      expect(transport.nowRequests, nowBefore + 1);
      expect(port.loadCount, loadsBefore + 1);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );
    },
  );

  test(
    'manual fallback resume denied by port.play ends in error without play intent',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => throw LaunchApiException.network(),
        onOther: (LaunchHttpRequest request) async {
          if (request.uri.path == '/manifests/fallback.json') {
            return jsonResponse(200, fallbackManifestJson(epochMs: 0));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      expect(state().phase, TimelinePhase.fallback);
      expect(state().source, TimelineSource.fallback);
      expect(port.playing, isTrue);

      await handler.pause();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      final int loadsBefore = port.loadCount;

      port.failPlayWith = StateError('audio session activation denied');
      await handler.play();
      await _settle();

      expect(state().phase, TimelinePhase.error);
      expect(state().source, TimelineSource.fallback);
      expect(state().isPlaying, isFalse);
      expect(state().errorMessage, contains('backup playlist'));
      expect(port.loadCount, loadsBefore + 1);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );
    },
  );

  test(
    'resume load failure ends in error without starting audio or play intent',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      await handler.pause();
      await _settle();
      expect(state().phase, TimelinePhase.paused);
      final int callsBefore = port.playCalls;
      final int loadsBefore = port.loadCount;

      port.failLoadWith = StateError('decoder init failed');
      await handler.play();
      await _settle();

      expect(state().phase, TimelinePhase.error);
      expect(state().isPlaying, isFalse);
      expect(port.loadCount, loadsBefore + 1);
      expect(port.playCalls, callsBefore);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
    },
  );

  test(
    'recovery with a rejecting port.play ends in error, not buffering intent',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final _CountingPlayPort port = _CountingPlayPort();
      final _RecordingTransport transport = _RecordingTransport(
        () async => jsonResponse(200, _nowA()),
        onOther: (LaunchHttpRequest request) async {
          if (request.uri.path == '/manifests/fallback.json') {
            return jsonResponse(200, fallbackManifestJson(epochMs: 0));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      final ProviderContainer container = _makeContainer(
        transport: transport,
        port: port,
      );
      addTearDown(container.dispose);
      final RadioAudioHandler handler = RadioAudioHandler(container: container);
      final subscription = attachRadioAudioHandler(container, handler);
      addTearDown(subscription.close);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      await controller.start();
      await _settle();
      expect(state().phase, TimelinePhase.playing);

      port.failPlayWith = StateError('audio session activation denied');
      port.emitError('decoder error');
      await _waitFor(
        () =>
            state().phase == TimelinePhase.error &&
            state().source == TimelineSource.fallback &&
            port.playCalls >= 4,
        'recovery to exhaust live and fallback play attempts',
      );
      await _settle();

      expect(state().phase, TimelinePhase.error);
      expect(state().isError, isTrue);
      expect(state().source, TimelineSource.fallback);
      expect(state().isPlaying, isFalse);
      expect(port.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(
        handler.playbackState.value.controls.map((MediaControl c) => c.action),
        <MediaAction>[MediaAction.play],
      );
    },
  );
}
