import 'dart:async';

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

Map<String, dynamic> _queueTrack(
  String id,
  String title, {
  double durationSec = 180,
  required int startedAtMs,
}) {
  return <String, dynamic>{
    'id': id,
    'track_no': 1,
    'title': title,
    'caption': '$title caption',
    'duration_sec': durationSec,
    'is_ai_generated': true,
    'audio_path': '/tracks/$id.m4a',
    'started_at_ms': startedAtMs,
    'ends_at_ms': startedAtMs + (durationSec * 1000).round(),
  };
}

Map<String, dynamic> _queueNowJson({
  required String trackId,
  required String title,
  required List<Map<String, dynamic>> upcoming,
  int serverTimeMs = 1000000,
  int scheduleVersion = 42,
  int startedAtMs = 950000,
  double durationSec = 200,
}) {
  final Map<String, dynamic> body = nowJson(
    serverTimeMs: serverTimeMs,
    scheduleVersion: scheduleVersion,
    trackId: trackId,
    title: title,
    durationSec: durationSec,
    startedAtMs: startedAtMs,
    offsetSec: ((serverTimeMs - startedAtMs) / 1000)
        .clamp(0, durationSec)
        .round(),
    audioPath: '/tracks/$trackId.m4a',
  );
  body['next_track'] = upcoming.isEmpty ? null : upcoming.first;
  body['next_track_id'] = upcoming.isEmpty ? null : upcoming.first['id'];
  body['upcoming_tracks'] = upcoming;
  return body;
}

ProviderContainer _makeQueueContainer(
  FakeAsync async,
  FakeTimelineAudioPort port,
  FakeLaunchTransport transport,
) {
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

  test(
    'repeated identical position events do not keep a foreground stall alive',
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
        const Duration stalledAt = Duration(seconds: 55);
        port.emitPosition(stalledAt);
        async.flushMicrotasks();

        // The decoder is stuck but its native layer keeps reporting the same
        // position every 250ms. Event arrival alone must not refresh the stall
        // timer.
        for (int i = 0; i < 36; i++) {
          async.elapse(const Duration(milliseconds: 250));
          port.emitPosition(stalledAt);
          async.flushMicrotasks();
        }

        expect(port.loadCount, greaterThan(1));
        expect(state().phase, TimelinePhase.playing);
        expect(port.playing, isTrue);
      });
    },
  );

  test(
    'live playback pre-queues upcoming tracks and advances natively without reloading',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        const String track4 = '44444444-4444-4444-8444-444444444444';
        int nowCall = 0;

        Map<String, dynamic> buildNow({
          required int serverTimeMs,
          required int scheduleVersion,
          required String currentId,
          required String currentTitle,
          required int startedAtMs,
          required List<Map<String, dynamic>> upcoming,
        }) {
          final Map<String, dynamic> body = nowJson(
            serverTimeMs: serverTimeMs,
            scheduleVersion: scheduleVersion,
            trackId: currentId,
            title: currentTitle,
            durationSec: 200,
            startedAtMs: startedAtMs,
            offsetSec: ((serverTimeMs - startedAtMs) / 1000).round(),
            audioPath: '/tracks/$currentId.m4a',
          );
          body['next_track'] = upcoming.isEmpty ? null : upcoming.first;
          body['next_track_id'] = upcoming.isEmpty
              ? null
              : upcoming.first['id'];
          body['upcoming_tracks'] = upcoming;
          return body;
        }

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
            launchTransportProvider.overrideWithValue(
              FakeLaunchTransport((LaunchHttpRequest request) async {
                if (request.uri.path != '/v1/station/now') {
                  return jsonResponse(404, <String, dynamic>{
                    'title': 'Not found',
                  });
                }
                nowCall++;
                if (nowCall == 1) {
                  return jsonResponse(
                    200,
                    buildNow(
                      serverTimeMs: 1000000,
                      scheduleVersion: 42,
                      currentId: track1,
                      currentTitle: 'Track One',
                      startedAtMs: 950000,
                      upcoming: <Map<String, dynamic>>[
                        <String, dynamic>{
                          'id': track2,
                          'track_no': 232,
                          'title': 'Track Two',
                          'caption': 'Second track.',
                          'duration_sec': 180.0,
                          'is_ai_generated': true,
                          'audio_path': '/tracks/$track2.m4a',
                          'started_at_ms': 1150000,
                          'ends_at_ms': 1330000,
                        },
                        <String, dynamic>{
                          'id': track3,
                          'track_no': 233,
                          'title': 'Track Three',
                          'caption': 'Third track.',
                          'duration_sec': 190.0,
                          'is_ai_generated': true,
                          'audio_path': '/tracks/$track3.m4a',
                          'started_at_ms': 1330000,
                          'ends_at_ms': 1520000,
                        },
                      ],
                    ),
                  );
                }
                // Poll after native advance to track2 returns track3 + track4.
                return jsonResponse(
                  200,
                  buildNow(
                    serverTimeMs: 1151000,
                    scheduleVersion: 43,
                    currentId: track2,
                    currentTitle: 'Track Two',
                    startedAtMs: 1150000,
                    upcoming: <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': track3,
                        'track_no': 233,
                        'title': 'Track Three',
                        'caption': 'Third track.',
                        'duration_sec': 190.0,
                        'is_ai_generated': true,
                        'audio_path': '/tracks/$track3.m4a',
                        'started_at_ms': 1330000,
                        'ends_at_ms': 1520000,
                      },
                      <String, dynamic>{
                        'id': track4,
                        'track_no': 234,
                        'title': 'Track Four',
                        'caption': 'Fourth track.',
                        'duration_sec': 210.0,
                        'is_ai_generated': true,
                        'audio_path': '/tracks/$track4.m4a',
                        'started_at_ms': 1520000,
                        'ends_at_ms': 1730000,
                      },
                    ],
                  ),
                );
              }),
            ),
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
        expect(state().trackId, track1);
        expect(port.loadCount, 1);
        expect(port.currentQueue.length, 3);
        expect(port.currentQueue[0], endsWith('/tracks/$track1.m4a'));
        expect(port.currentQueue[1], endsWith('/tracks/$track2.m4a'));
        expect(port.currentQueue[2], endsWith('/tracks/$track3.m4a'));

        // Simulate iOS lock-screen background native AVQueuePlayer advance.
        controller.onAppBackgrounded();
        port.emitIndexChanged(1);
        async.flushMicrotasks();

        expect(state().trackId, track2);
        expect(state().title, 'Track Two');
        expect(state().nextTitle, 'Track Three');
        expect(
          port.loadCount,
          1,
          reason: 'native queue advance must not stop/reload the player',
        );
        expect(port.advanceToNextCalls, 0);
        expect(port.replaceUpcomingCalls, isNotEmpty);
        expect(port.replaceUpcomingCalls.last.length, 2);
        expect(
          port.replaceUpcomingCalls.last[0],
          endsWith('/tracks/$track3.m4a'),
        );
        expect(
          port.replaceUpcomingCalls.last[1],
          endsWith('/tracks/$track4.m4a'),
        );
      });
    },
  );

  test(
    'real native completed event triggers boundary even when local position is well before duration - 2s',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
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
              FakeBootstrapFetcher((Uri url) async => bootstrapJson()),
            ),
            launchTransportProvider.overrideWithValue(
              FakeLaunchTransport((LaunchHttpRequest request) async {
                if (request.uri.path != '/v1/station/now') {
                  return jsonResponse(404, <String, dynamic>{
                    'title': 'Not found',
                  });
                }
                nowCalls++;
                if (nowCalls == 1) {
                  return jsonResponse(
                    200,
                    nowJson(
                      serverTimeMs: 1000000,
                      durationSec: 200,
                      offsetSec: 180,
                      startedAtMs: 820000,
                    ),
                  );
                }
                return jsonResponse(
                  200,
                  nowJson(
                    serverTimeMs: 1005000,
                    scheduleVersion: 43,
                    trackId: '22222222-2222-4222-8222-222222222222',
                    title: 'Paper Lanterns',
                    durationSec: 180,
                    offsetSec: 1,
                    startedAtMs: 1004000,
                    audioPath:
                        '/tracks/22222222-2222-4222-8222-222222222222.m4a',
                  ),
                );
              }),
            ),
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
        expect(port.loadCount, 1);

        // Actual audio ended 20s earlier than metadata duration_sec.
        port.emitCompleted();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));

        expect(nowCalls, greaterThan(1));
        expect(port.loadCount, 2);
        expect(state().trackId, '22222222-2222-4222-8222-222222222222');
      });
    },
  );

  test(
    'fallback playback pre-queues upcoming tracks and advances natively via currentIndexStream',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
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
            launchTransportProvider.overrideWithValue(
              FakeLaunchTransport((LaunchHttpRequest request) async {
                if (request.uri.path == '/manifests/fallback.json') {
                  return jsonResponse(200, fallbackManifestJson(epochMs: 0));
                }
                throw LaunchApiException.network();
              }),
            ),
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
        // Two live connect attempts back off 350 ms before entering fallback.
        async.elapse(const Duration(seconds: 1));
        expect(state().phase, TimelinePhase.fallback);
        expect(port.loadCount, 1);
        expect(port.currentQueue.length, 3);

        final String? firstTrackId = state().trackId;
        final String expectedNextTitle = state().nextTitle;
        port.emitIndexChanged(1);
        async.flushMicrotasks();

        expect(state().trackId, isNot(firstTrackId));
        expect(state().title, expectedNextTitle);
        expect(
          port.loadCount,
          1,
          reason: 'fallback native advance must not stop/reload the player',
        );
        expect(port.replaceUpcomingCalls, isNotEmpty);
      });
    },
  );

  test(
    'failed live tail hot-swap keeps the applied queue and retries on the next poll',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        const String track4 = '44444444-4444-4444-8444-444444444444';
        const String track5 = '55555555-5555-4555-8555-555555555555';
        int nowCalls = 0;
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path != '/v1/station/now') {
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          }
          nowCalls++;
          if (nowCalls == 1) {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: track1,
                title: 'Track One',
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(track2, 'Track Two', startedAtMs: 1150000),
                  _queueTrack(track3, 'Track Three', startedAtMs: 1330000),
                ],
              ),
            );
          }
          return jsonResponse(
            200,
            _queueNowJson(
              trackId: track1,
              title: 'Track One',
              serverTimeMs: 1015000,
              scheduleVersion: 43,
              upcoming: <Map<String, dynamic>>[
                _queueTrack(track4, 'Track Four', startedAtMs: 1150000),
                _queueTrack(track5, 'Track Five', startedAtMs: 1330000),
              ],
            ),
          );
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        expect(port.currentQueue, hasLength(3));

        port.failReplaceUpcomingWith = StateError('native queue busy');
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(nowCalls, 2);
        expect(port.replaceUpcomingCalls, hasLength(1));
        expect(port.currentQueue[1], endsWith('/tracks/$track2.m4a'));
        expect(port.currentQueue[2], endsWith('/tracks/$track3.m4a'));

        port.failReplaceUpcomingWith = null;
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();
        expect(nowCalls, 3);
        expect(port.replaceUpcomingCalls, hasLength(2));
        expect(port.currentQueue[1], endsWith('/tracks/$track4.m4a'));
        expect(port.currentQueue[2], endsWith('/tracks/$track5.m4a'));
        expect(port.loadCount, 1);
      });
    },
  );

  test(
    'queued boundary watchdog reconciles a delayed native index and ignores a stale poll',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final Map<String, dynamic> initialNow = _queueNowJson(
          trackId: track1,
          title: 'Track One',
          upcoming: <Map<String, dynamic>>[
            _queueTrack(track2, 'Track Two', startedAtMs: 1150000),
            _queueTrack(track3, 'Track Three', startedAtMs: 1330000),
          ],
        );
        // Simulates a server snapshot sampled just before the boundary: it keeps
        // naming track1 even after AVQueuePlayer already moved to track2.
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(200, initialNow);
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        controller.onAppBackgrounded();

        // Native moved to the queued next item, but its index stream event is
        // delayed past the Dart boundary watchdog.
        port.currentIndex = 1;
        async.elapse(const Duration(seconds: 154));
        async.flushMicrotasks();

        expect(state().trackId, track2);
        expect(state().phase, TimelinePhase.playing);
        expect(port.loadCount, 1);
        expect(port.playing, isTrue);
        expect(port.replaceUpcomingCalls, isEmpty);
        expect(port.advanceToNextCalls, 0);
      });
    },
  );

  test(
    'queued boundary watchdog nudges a stalled native queue without stopping or reloading',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: track1,
                title: 'Track One',
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(track2, 'Track Two', startedAtMs: 1150000),
                  _queueTrack(track3, 'Track Three', startedAtMs: 1330000),
                ],
              ),
            );
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
        );
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        controller.onAppBackgrounded();

        // Simulate a locked iPhone where AVQueuePlayer reached the end of the
        // current item but never emitted its auto-advance index event. The
        // 2.5 s slack must expire first; it must not cut the track at metadata
        // end +400 ms.
        async.elapse(const Duration(seconds: 151));
        async.flushMicrotasks();
        expect(state().trackId, track1);
        expect(port.advanceToNextCalls, 0);
        async.elapse(const Duration(seconds: 2));
        async.flushMicrotasks();
        expect(state().trackId, track2);
        expect(state().title, 'Track Two');
        expect(state().phase, TimelinePhase.playing);
        expect(port.loadCount, 1);
        expect(port.playing, isTrue);
        expect(port.advanceToNextCalls, 1);
        expect(port.currentIndex, 1);
      });
    },
  );

  test(
    'longer real player duration calibrates the watchdog and metadata-end positions do not cancel it',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: track1,
                title: 'Track One',
                serverTimeMs: 1000000,
                startedAtMs: 997000,
                durationSec: 12,
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(track2, 'Track Two', durationSec: 12, startedAtMs: 1009000),
                  _queueTrack(track3, 'Track Three', durationSec: 12, startedAtMs: 1021000),
                ],
              ),
            );
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        expect(state().positionSec, closeTo(3, 0.1));
        controller.onAppBackgrounded();

        // The real file is 16 s although the timeline metadata says 12 s.
        port.emitDuration(const Duration(seconds: 16));
        port.emitPosition(const Duration(seconds: 3));
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 11700));
        port.emitPosition(const Duration(milliseconds: 12200));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 4));
        expect(state().trackId, track1);
        expect(port.advanceToNextCalls, 0);

        // Raw position reaches the calibrated player duration: this position
        // callback must preserve the already armed timer, never cancel it.
        port.emitPosition(const Duration(seconds: 16));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 2));
        expect(state().trackId, track1);
        expect(port.advanceToNextCalls, 0);
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(state().trackId, track2);
        expect(port.advanceToNextCalls, 1);
        expect(port.loadCount, 1);
      });
    },
  );

  test(
    'a recurring track id later in history is synced as a new segment instead of being treated as stale',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String trackA = '11111111-1111-4111-8111-111111111111';
        const String trackB = '22222222-2222-4222-8222-222222222222';
        const String trackC = '33333333-3333-4333-8333-333333333333';
        int nowCalls = 0;
        final Map<String, dynamic> oldNow = _queueNowJson(
          trackId: trackA,
          title: 'Track A',
          serverTimeMs: 1003000,
          startedAtMs: 1000000,
          durationSec: 12,
          upcoming: <Map<String, dynamic>>[
            _queueTrack(trackB, 'Track B', durationSec: 12, startedAtMs: 1012000),
            _queueTrack(trackC, 'Track C', durationSec: 12, startedAtMs: 1024000),
          ],
        );
        final Map<String, dynamic> newNow = _queueNowJson(
          trackId: trackA,
          title: 'Track A Again',
          serverTimeMs: 1036000,
          startedAtMs: 1036000,
          durationSec: 12,
          upcoming: <Map<String, dynamic>>[],
        );
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path != '/v1/station/now') {
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          }
          nowCalls++;
          return jsonResponse(200, nowCalls <= 2 ? oldNow : newNow);
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
        );
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        port.emitIndexChanged(1); // Track B
        async.flushMicrotasks();
        expect(state().trackId, trackB);
        port.emitIndexChanged(2); // Track C, while old Track A is already history
        async.flushMicrotasks();

        expect(state().trackId, trackA);
        expect(state().title, 'Track A Again');
        expect(port.loadCount, 2);
      });
    },
  );

  test(
    'a stale poll right after native advance retries quickly and refills the tail',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String trackA = '11111111-1111-4111-8111-111111111111';
        const String trackB = '22222222-2222-4222-8222-222222222222';
        const String trackC = '33333333-3333-4333-8333-333333333333';
        const String trackD = '44444444-4444-4444-8444-444444444444';
        final Map<String, dynamic> oldNow = _queueNowJson(
          trackId: trackA,
          title: 'Track A',
          serverTimeMs: 1003000,
          startedAtMs: 1000000,
          durationSec: 12,
          upcoming: <Map<String, dynamic>>[
            _queueTrack(trackB, 'Track B', durationSec: 12, startedAtMs: 1012000),
            _queueTrack(trackC, 'Track C', durationSec: 12, startedAtMs: 1024000),
          ],
        );
        final Map<String, dynamic> freshNow = _queueNowJson(
          trackId: trackB,
          title: 'Track B',
          serverTimeMs: 1012500,
          startedAtMs: 1012000,
          durationSec: 12,
          upcoming: <Map<String, dynamic>>[
            _queueTrack(trackC, 'Track C', durationSec: 12, startedAtMs: 1024000),
            _queueTrack(trackD, 'Track D', durationSec: 12, startedAtMs: 1036000),
          ],
        );
        int nowCalls = 0;
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path != '/v1/station/now') {
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          }
          nowCalls++;
          return jsonResponse(200, nowCalls <= 2 ? oldNow : freshNow);
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
        );
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        port.emitIndexChanged(1);
        async.flushMicrotasks();

        expect(state().trackId, trackB);
        expect(nowCalls, 2);
        expect(port.replaceUpcomingCalls, isEmpty);

        async.elapse(const Duration(milliseconds: 1600));
        async.flushMicrotasks();
        expect(nowCalls, 3);
        expect(port.replaceUpcomingCalls, hasLength(1));
        expect(port.currentQueue.last, endsWith('/tracks/$trackD.m4a'));
      });
    },
  );

  test(
    'replaceUpcoming returning false after native moved reconciles the new index',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String trackA = '11111111-1111-4111-8111-111111111111';
        const String trackB = '22222222-2222-4222-8222-222222222222';
        const String trackC = '33333333-3333-4333-8333-333333333333';
        const String trackD = '44444444-4444-4444-8444-444444444444';
        const String trackE = '55555555-5555-4555-8555-555555555555';
        int nowCalls = 0;
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path != '/v1/station/now') {
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          }
          nowCalls++;
          if (nowCalls == 1) {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: trackA,
                title: 'Track A',
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(trackB, 'Track B', startedAtMs: 1150000),
                  _queueTrack(trackC, 'Track C', startedAtMs: 1330000),
                ],
              ),
            );
          }
          if (nowCalls == 2) {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: trackA,
                title: 'Track A',
                serverTimeMs: 1015000,
                scheduleVersion: 43,
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(trackD, 'Track D', startedAtMs: 1150000),
                  _queueTrack(trackE, 'Track E', startedAtMs: 1330000),
                ],
              ),
            );
          }
          // The follow-up poll requested while the first poll was still in
          // flight now sees Track B as current and refills the tail.
          return jsonResponse(
            200,
            _queueNowJson(
              trackId: trackB,
              title: 'Track B',
              serverTimeMs: 1151000,
              startedAtMs: 1150000,
              durationSec: 180,
              upcoming: <Map<String, dynamic>>[
                _queueTrack(trackC, 'Track C', durationSec: 180, startedAtMs: 1330000),
                _queueTrack(trackD, 'Track D', durationSec: 180, startedAtMs: 1510000),
              ],
            ),
          );
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        port.advanceIndexDuringUpcomingReplace = 1;

        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();

        expect(nowCalls, 3);
        expect(port.replaceUpcomingCalls, hasLength(2));
        expect(port.currentQueue.last, endsWith('/tracks/$trackD.m4a'));
        expect(state().trackId, trackB);
        expect(state().title, 'Track B');
        expect(state().nextTitle, 'Track C');
        expect(port.loadCount, 1);
        expect(port.advanceToNextCalls, 0);
      });
    },
  );

  test(
    'a successful replacement that advanced natively re-applies the new tail item as current',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String trackA = '11111111-1111-4111-8111-111111111111';
        const String trackB = '22222222-2222-4222-8222-222222222222';
        const String trackC = '33333333-3333-4333-8333-333333333333';
        const String trackD = '44444444-4444-4444-8444-444444444444';
        const String trackE = '55555555-5555-4555-8555-555555555555';
        int nowCalls = 0;
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path != '/v1/station/now') {
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          }
          nowCalls++;
          if (nowCalls == 1) {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: trackA,
                title: 'Track A',
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(trackB, 'Track B', startedAtMs: 1150000),
                  _queueTrack(trackC, 'Track C', startedAtMs: 1330000),
                ],
              ),
            );
          }
          return jsonResponse(
            200,
            _queueNowJson(
              trackId: trackA,
              title: 'Track A',
              serverTimeMs: 1015000,
              scheduleVersion: 43,
              upcoming: <Map<String, dynamic>>[
                _queueTrack(trackD, 'Track D', startedAtMs: 1150000),
                _queueTrack(trackE, 'Track E', startedAtMs: 1330000),
              ],
            ),
          );
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        port.appliedReplaceAdvanceIndex = 1;

        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();

        expect(port.replaceUpcomingCalls, hasLength(1));
        expect(port.currentQueue, hasLength(3));
        expect(port.currentQueue[0], endsWith('/tracks/$trackA.m4a'));
        expect(port.currentQueue[1], endsWith('/tracks/$trackD.m4a'));
        expect(port.currentQueue[2], endsWith('/tracks/$trackE.m4a'));
        expect(state().trackId, trackD);
        expect(state().title, 'Track D');
        expect(state().nextTitle, 'Track E');
        expect(port.currentIndex, 1);
        expect(port.loadCount, 1);
        expect(port.advanceToNextCalls, 0);
      });
    },
  );


  test(
    'repeated stalled position snapshots do not postpone the queued watchdog',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: track1,
                title: 'Track One',
                serverTimeMs: 1000000,
                startedAtMs: 1000000,
                durationSec: 12,
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(track2, 'Track Two', durationSec: 12, startedAtMs: 1012000),
                  _queueTrack(track3, 'Track Three', durationSec: 12, startedAtMs: 1024000),
                ],
              ),
            );
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
        );
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        async.elapse(const Duration(seconds: 8));
        port.emitPosition(const Duration(seconds: 8));
        async.flushMicrotasks();

        // Position stops advancing and the native player keeps reporting the
        // same 8.0 s snapshot every 250 ms while locked.
        final Timer spam = Timer.periodic(
          const Duration(milliseconds: 250),
          (_) => port.emitPosition(const Duration(seconds: 8)),
        );
        async.elapse(const Duration(seconds: 7));
        spam.cancel();
        async.flushMicrotasks();

        expect(state().trackId, track2);
        expect(port.advanceToNextCalls, 1);
        expect(port.loadCount, 1);
      });
    },
  );

  test(
    'a shorter native player duration calibrates the watchdog earlier than metadata end',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(
              200,
              _queueNowJson(
                trackId: track1,
                title: 'Track One',
                serverTimeMs: 1000000,
                startedAtMs: 997000,
                durationSec: 12,
                upcoming: <Map<String, dynamic>>[
                  _queueTrack(track2, 'Track Two', durationSec: 12, startedAtMs: 1009000),
                  _queueTrack(track3, 'Track Three', durationSec: 12, startedAtMs: 1021000),
                ],
              ),
            );
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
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
        controller.onAppBackgrounded();

        // The file is really 8 s while metadata says 12 s. With the real
        // duration the watchdog must fire around 8 s, not wait until >14 s.
        port.emitDuration(const Duration(seconds: 8));
        port.emitPosition(const Duration(seconds: 3));
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 8));
        async.flushMicrotasks();

        expect(state().trackId, track2);
        expect(port.advanceToNextCalls, 1);
        expect(port.loadCount, 1);
      });
    },
  );

  test(
    'a stale shorter duration from the previous track cannot truncate the new longer track',
    () {
      fakeAsync((FakeAsync async) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final FakeTimelineAudioPort port = FakeTimelineAudioPort();
        const String track1 = '11111111-1111-4111-8111-111111111111';
        const String track2 = '22222222-2222-4222-8222-222222222222';
        const String track3 = '33333333-3333-4333-8333-333333333333';
        final Map<String, dynamic> oldNow = _queueNowJson(
          trackId: track1,
          title: 'Track One',
          serverTimeMs: 1000000,
          startedAtMs: 1000000,
          durationSec: 12,
          upcoming: <Map<String, dynamic>>[
            _queueTrack(track2, 'Track Two', durationSec: 180, startedAtMs: 1012000),
            _queueTrack(track3, 'Track Three', durationSec: 180, startedAtMs: 1192000),
          ],
        );
        final FakeLaunchTransport transport = FakeLaunchTransport((
          LaunchHttpRequest request,
        ) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(200, oldNow);
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        });
        final ProviderContainer container = _makeQueueContainer(
          async,
          port,
          transport,
        );
        addTearDown(container.dispose);
        final TimelineController controller = container.read(
          timelineControllerProvider.notifier,
        );
        TimelineState state() => container.read(timelineControllerProvider);

        controller.start();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 50));
        controller.onAppBackgrounded();
        port.emitDuration(const Duration(seconds: 12));
        port.emitPosition(const Duration(seconds: 3));
        async.flushMicrotasks();
        // Fake leaves currentDuration at 12 s while native moves to Track Two
        // whose metadata duration is 180 s (duration event delayed).
        port.emitIndexChanged(1);
        async.flushMicrotasks();

        expect(state().trackId, track2);
        async.elapse(const Duration(seconds: 15));
        async.flushMicrotasks();

        expect(state().trackId, track2);
        expect(port.advanceToNextCalls, 0);
        expect(port.loadCount, 1);
      });
    },
  );
}
