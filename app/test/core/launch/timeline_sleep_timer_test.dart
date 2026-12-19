import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_timeline_port.dart';
import 'support/launch_fixtures.dart';

class _CountingTransport implements LaunchTransport {
  _CountingTransport(this.handler);

  final Future<LaunchHttpResponse> Function(LaunchHttpRequest) handler;
  final List<LaunchHttpRequest> requests = <LaunchHttpRequest>[];

  int get nowRequests => requests
      .where((LaunchHttpRequest r) => r.uri.path == '/v1/station/now')
      .length;

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) {
    requests.add(request);
    return handler(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sleep timer counts down, fades, pauses and never auto-rejoins', () {
    fakeAsync((FakeAsync async) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final _CountingTransport transport = _CountingTransport((
        LaunchHttpRequest request,
      ) async {
        if (request.uri.path == '/v1/station/now') {
          return jsonResponse(
            200,
            nowJson(serverTimeMs: 1000000, durationSec: 600, offsetSec: 50),
          );
        }
        return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
      });
      final ProviderContainer container = ProviderContainer(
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
            () => async.elapsed.inMilliseconds,
          ),
          guestTokenStorageProvider.overrideWithValue(
            InMemoryGuestTokenStorage(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      controller.start();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 50));
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);

      controller.setSleepTimer(const Duration(seconds: 32));
      async.flushMicrotasks();
      expect(state().sleepRemainingSec, 32);
      expect(state().sleepTimerActive, isTrue);
      expect(port.volumes.last, closeTo(1.0, 0.001));

      async.elapse(const Duration(seconds: 2));
      expect(state().sleepRemainingSec, inInclusiveRange(30, 31));
      expect(port.volumes.last, closeTo(1.0, 0.05));

      async.elapse(const Duration(seconds: 15));
      expect(state().sleepRemainingSec, inInclusiveRange(15, 16));
      expect(port.volumes.last, closeTo(0.5, 0.06));
      expect(port.playing, isTrue);

      async.elapse(const Duration(seconds: 14));
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);

      async.elapse(const Duration(seconds: 2));
      expect(state().phase, TimelinePhase.paused);
      expect(state().sleepRemainingSec, isNull);
      expect(port.playing, isFalse);
      expect(port.volumes.last, closeTo(0.0, 0.001));
      expect(state().sleepTimerActive, isFalse);

      final int nowBefore = transport.nowRequests;
      final int loadsBefore = port.loadCount;
      async.elapse(const Duration(seconds: 60));
      expect(state().phase, TimelinePhase.paused);
      expect(port.playing, isFalse);
      expect(port.loadCount, loadsBefore);
      expect(transport.nowRequests, nowBefore);

      // Manual play after the timer ends rejoins live and restores volume.
      controller.resume();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 50));
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);
      expect(port.loadCount, loadsBefore + 1);
      expect(transport.nowRequests, greaterThan(nowBefore));
      expect(port.volumes.last, closeTo(1.0, 0.001));
    });
  });

  test('cancelling the sleep timer restores volume and clears countdown', () {
    fakeAsync((FakeAsync async) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final _CountingTransport transport = _CountingTransport((
        LaunchHttpRequest request,
      ) async {
        if (request.uri.path == '/v1/station/now') {
          return jsonResponse(200, nowJson(durationSec: 600));
        }
        return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
      });
      final ProviderContainer container = ProviderContainer(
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
            () => async.elapsed.inMilliseconds,
          ),
          guestTokenStorageProvider.overrideWithValue(
            InMemoryGuestTokenStorage(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      controller.start();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 50));

      controller.setSleepTimer(const Duration(seconds: 20));
      async.flushMicrotasks();
      expect(state().sleepRemainingSec, 20);
      expect(port.volumes.last, lessThan(1.0));

      controller.setSleepTimer(null);
      async.flushMicrotasks();
      expect(state().sleepRemainingSec, isNull);
      expect(port.volumes.last, closeTo(1.0, 0.001));

      async.elapse(const Duration(seconds: 30));
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);
    });
  });

  test('mute combines with the sleep fade', () {
    fakeAsync((FakeAsync async) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final _CountingTransport transport = _CountingTransport((
        LaunchHttpRequest request,
      ) async {
        if (request.uri.path == '/v1/station/now') {
          return jsonResponse(200, nowJson(durationSec: 600));
        }
        return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
      });
      final ProviderContainer container = ProviderContainer(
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
            () => async.elapsed.inMilliseconds,
          ),
          guestTokenStorageProvider.overrideWithValue(
            InMemoryGuestTokenStorage(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      controller.start();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 50));

      controller.setSleepTimer(const Duration(seconds: 30));
      async.flushMicrotasks();
      controller.toggleMute();
      async.flushMicrotasks();
      expect(port.volumes.last, 0.0);
      controller.toggleMute();
      async.flushMicrotasks();
      expect(port.volumes.last, closeTo(1.0, 0.01));
      async.elapse(const Duration(seconds: 15));
      expect(port.volumes.last, closeTo(0.5, 0.06));
    });
  });
}
