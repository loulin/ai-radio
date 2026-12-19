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

ProviderContainer _makeContainer(FakeAsync async, FakeTimelineAudioPort port) {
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
      launchTransportProvider.overrideWithValue(
        FakeLaunchTransport((LaunchHttpRequest request) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(200, nowJson(durationSec: 600));
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        }),
      ),
      timelineAudioPortProvider.overrideWithValue(port),
      timelineMonotonicMsProvider.overrideWithValue(
        () => async.elapsed.inMilliseconds,
      ),
      guestTokenStorageProvider.overrideWithValue(InMemoryGuestTokenStorage()),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'background position-stream silence does not trigger stall recovery',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        final ProviderContainer container = _makeContainer(async, port);
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        expect(state().phase, TimelinePhase.playing);
        port.emitPosition(const Duration(seconds: 55));
        async.flushMicrotasks();
        expect(state().playerPositionSec, 55);

        controller.onAppBackgrounded();
        async.elapse(const Duration(seconds: 10));
        expect(
          state().phase,
          TimelinePhase.playing,
          reason: 'no position ticks while locked must not be a false stall',
        );
        expect(port.playing, isTrue);
        expect(port.loadCount, 1);

        controller.onAppResumed();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        expect(state().phase, TimelinePhase.playing);
        expect(port.loadCount, 1);

        // Foreground stall recovery is preserved: 7s without position movement
        // still triggers a reconnect.
        async.elapse(const Duration(seconds: 8));
        async.flushMicrotasks();
        expect(port.loadCount, greaterThan(1));
        expect(state().phase, TimelinePhase.playing);
        expect(port.playing, isTrue);
      });
    },
  );

  test('real player errors still recover while backgrounded', () {
    fakeAsync((FakeAsync async) {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final FakeTimelineAudioPort port = FakeTimelineAudioPort();
      final ProviderContainer container = _makeContainer(async, port);
      addTearDown(container.dispose);
      final TimelineController controller = container.read(
        timelineControllerProvider.notifier,
      );
      TimelineState state() => container.read(timelineControllerProvider);

      controller.start();
      async.flushMicrotasks();
      async.elapse(const Duration(milliseconds: 50));
      port.emitPosition(const Duration(seconds: 55));
      async.flushMicrotasks();

      controller.onAppBackgrounded();
      async.elapse(const Duration(seconds: 2));
      expect(port.loadCount, 1);

      port.emitError('decoder stalled');
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      expect(port.loadCount, greaterThan(1));
      expect(state().phase, TimelinePhase.playing);
      expect(port.playing, isTrue);
    });
  });
}
