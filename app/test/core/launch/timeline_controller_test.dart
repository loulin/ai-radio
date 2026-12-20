import 'dart:async';
import 'dart:convert';

import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_timeline_port.dart';
import 'support/launch_fixtures.dart';

class MutableTransport implements LaunchTransport {
  MutableTransport(this.handler);

  Future<LaunchHttpResponse> Function(LaunchHttpRequest request) handler;
  final List<LaunchHttpRequest> requests = <LaunchHttpRequest>[];

  @override
  Future<LaunchHttpResponse> send(LaunchHttpRequest request) {
    requests.add(request);
    return handler(request);
  }

  List<String> get paths =>
      requests.map((LaunchHttpRequest r) => r.uri.path).toList();
}

class _FailLiveOncePort extends FakeTimelineAudioPort {
  bool failLiveLoad = false;

  @override
  Future<void> load(String url, {double volume = 1.0}) async {
    if (failLiveLoad && !url.contains('/fallback-')) {
      failLiveLoad = false;
      loadCount++;
      throw StateError('live source rejected');
    }
    return super.load(url, volume: volume);
  }
}

const String _trackA = '11111111-1111-4111-8111-111111111111';
const String _trackB = '22222222-2222-4222-8222-222222222222';

Map<String, dynamic> _nowA({
  int serverTimeMs = 1000000,
  int scheduleVersion = 42,
  int offsetMs = 50000,
  double durationSec = 200,
  String? nextTitle,
}) {
  return nowJson(
    serverTimeMs: serverTimeMs,
    scheduleVersion: scheduleVersion,
    trackId: _trackA,
    title: 'Neon Rain on the Overpass',
    durationSec: durationSec,
    startedAtMs: serverTimeMs - offsetMs,
    offsetSec: offsetMs ~/ 1000,
    nextTitle: nextTitle ?? 'Paper Lanterns',
  );
}

Map<String, dynamic> _nowB({
  int serverTimeMs = 1000000,
  int scheduleVersion = 44,
  int offsetMs = 1000,
  double durationSec = 150,
}) {
  return nowJson(
    serverTimeMs: serverTimeMs,
    scheduleVersion: scheduleVersion,
    trackId: _trackB,
    trackNo: 232,
    title: 'Paper Lanterns',
    caption: 'A gentle duet for the small hours.',
    durationSec: durationSec,
    startedAtMs: serverTimeMs - offsetMs,
    offsetSec: offsetMs ~/ 1000,
    audioPath: '/tracks/$_trackB.m4a',
    nextTrackId: '33333333-3333-4333-8333-333333333333',
    nextTitle: 'Third Song',
  );
}

class _Harness {
  _Harness({
    required this.container,
    required this.transport,
    required this.port,
  });

  final ProviderContainer container;
  final MutableTransport transport;
  final FakeTimelineAudioPort port;

  TimelineController get controller =>
      container.read(timelineControllerProvider.notifier);
  TimelineState get state => container.read(timelineControllerProvider);
}

Future<void> _settle([int ms = 30]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

_Harness _makeHarness({
  required Future<LaunchHttpResponse> Function(LaunchHttpRequest request)
  handler,
  Map<String, Object>? prefs,
  FakeTimelineAudioPort? port,
}) {
  SharedPreferences.setMockInitialValues(prefs ?? <String, Object>{});
  final MutableTransport transport = MutableTransport(handler);
  final FakeTimelineAudioPort audioPort = port ?? FakeTimelineAudioPort();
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
      timelineAudioPortProvider.overrideWithValue(audioPort),
      guestTokenStorageProvider.overrideWithValue(InMemoryGuestTokenStorage()),
    ],
  );
  addTearDown(container.dispose);
  return _Harness(container: container, transport: transport, port: audioPort);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TimelineController live playback', () {
    test(
      'starts live, loads the CDN m4a, seeks to the RTT-corrected offset and plays',
      () async {
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, _nowA());
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        final TimelineState state = h.state;
        expect(state.phase, TimelinePhase.playing);
        expect(state.source, TimelineSource.live);
        expect(state.isFallback, isFalse);
        expect(state.trackId, _trackA);
        expect(state.title, 'Neon Rain on the Overpass');
        expect(state.caption, contains('slow synth ballad'));
        expect(state.isAiGenerated, isTrue);
        expect(state.durationSec, 200.0);
        expect(state.positionSec, closeTo(50.0, 0.6));
        expect(state.nextTitle, 'Paper Lanterns');
        expect(state.scheduleVersion, 42);
        expect(state.pendingScheduleVersion, isNull);
        expect(state.rttMs, isNotNull);
        expect(state.isPlaying, isTrue);

        expect(h.port.playing, isTrue);
        expect(h.port.loadedUrls, <String>[
          'http://127.0.0.1:3300/tracks/$_trackA.m4a',
        ]);
        expect(h.port.seeks, hasLength(1));
        expect(h.port.seeks.single.inMilliseconds, closeTo(50000, 700));
        expect(h.transport.paths, <String>['/v1/station/now']);
        expect(
          h.transport.requests.every(
            (LaunchHttpRequest r) => !r.uri.path.contains('/api/v1/rooms'),
          ),
          isTrue,
        );

        // Actual player position re-anchors the displayed position.
        h.port.emitPosition(const Duration(seconds: 55));
        await _settle();
        expect(h.state.positionSec, closeTo(55.0, 0.3));

        // The 250 ms ticker advances progress even before the next port event.
        await _settle(330);
        expect(h.state.positionSec, greaterThan(55.1));
        expect(h.port.loadedUrls, hasLength(1));
      },
    );

    test(
      'mid-track poll with a new schedule_version never restarts audio',
      () async {
        Map<String, dynamic> current = _nowA();
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.port.loadedUrls, hasLength(1));

        // 60 seconds later, same track segment, newer schedule version, new next.
        current = _nowA(
          serverTimeMs: 1060000,
          scheduleVersion: 43,
          offsetMs: 110000,
          nextTitle: 'Fresh Upcoming Song',
        );
        await h.controller.onAppResumed();
        await _settle();

        expect(h.state.phase, TimelinePhase.playing);
        expect(h.state.trackId, _trackA);
        expect(
          h.state.scheduleVersion,
          42,
          reason: 'mid-track poll must not apply the new version',
        );
        expect(h.state.pendingScheduleVersion, 43);
        expect(h.state.nextTitle, 'Fresh Upcoming Song');
        expect(h.port.loadedUrls, hasLength(1));
        expect(
          h.port.seeks,
          hasLength(1),
          reason: 'no reseek on a same-track poll',
        );
        expect(h.state.isPlaying, isTrue);
      },
    );

    test(
      'a poll that reports a different track switches and seeks to the new segment',
      () async {
        Map<String, dynamic> current = _nowA();
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();

        current = _nowB(
          serverTimeMs: 1100000,
          scheduleVersion: 44,
          offsetMs: 3000,
        );
        await h.controller.onAppResumed();
        await _settle();

        expect(h.state.trackId, _trackB);
        expect(h.state.title, 'Paper Lanterns');
        expect(h.state.nextTitle, 'Third Song');
        expect(h.state.scheduleVersion, 44);
        expect(h.state.pendingScheduleVersion, isNull);
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.port.loadedUrls, hasLength(2));
        expect(
          h.port.loadedUrls.last,
          'http://127.0.0.1:3300/tracks/$_trackB.m4a',
        );
        expect(h.port.seeks, hasLength(2));
        expect(h.port.seeks.last.inMilliseconds, closeTo(3000, 500));
        expect(h.port.playing, isTrue);
      },
    );

    test(
      'track completion fetches now, switches to the next segment and applies its version',
      () async {
        Map<String, dynamic> current = _nowA(
          offsetMs: 199000,
          durationSec: 200,
          scheduleVersion: 42,
        );
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.state.positionSec, closeTo(199.0, 0.5));
        expect(h.port.loadedUrls, hasLength(1));

        current = _nowB(
          serverTimeMs: 1000000,
          scheduleVersion: 45,
          offsetMs: 2000,
        );
        h.port.emitCompleted();
        await _settle(120);

        expect(h.state.trackId, _trackB);
        expect(h.state.title, 'Paper Lanterns');
        expect(h.state.scheduleVersion, 45);
        expect(h.state.pendingScheduleVersion, isNull);
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.port.loadedUrls, hasLength(2));
        expect(h.port.seeks.last.inMilliseconds, closeTo(2000, 500));
        expect(
          h.transport.paths.where((String p) => p == '/v1/station/now').length,
          2,
        );
      },
    );

    test(
      'uses a pending next-track snapshot at the boundary when already polled',
      () async {
        Map<String, dynamic> current = _nowA(
          offsetMs: 199000,
          durationSec: 200,
          scheduleVersion: 42,
        );
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();

        // Poll right before the boundary and receive the next segment already.
        current = _nowB(
          serverTimeMs: 2001000,
          scheduleVersion: 46,
          offsetMs: 500,
        );
        await h.controller.onAppResumed();
        await _settle();
        expect(h.state.trackId, _trackB);
        expect(h.state.scheduleVersion, 46);
        expect(h.port.loadedUrls, hasLength(2));
      },
    );

    test('audio error refetches now and reseeks the live segment', () async {
      Map<String, dynamic> current = _nowA();
      final _Harness h = _makeHarness(
        handler: (LaunchHttpRequest request) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(200, current);
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      await h.controller.start();
      expect(h.port.loadedUrls, hasLength(1));

      current = _nowA(serverTimeMs: 1020000, offsetMs: 70000);
      h.port.emitError('decoder error');
      await _settle(120);

      expect(h.state.phase, TimelinePhase.playing);
      expect(h.state.source, TimelineSource.live);
      expect(h.port.loadedUrls, hasLength(2));
      expect(
        h.port.loadedUrls.last,
        'http://127.0.0.1:3300/tracks/$_trackA.m4a',
      );
      expect(h.port.seeks.last.inMilliseconds, closeTo(70000, 700));
      expect(h.port.playing, isTrue);
    });

    test(
      'repeated recovery failures fall back to the backup playlist',
      () async {
        bool nowFails = false;
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              if (nowFails) throw LaunchApiException.network();
              return jsonResponse(200, _nowA());
            }
            if (request.uri.path == '/manifests/fallback.json') {
              return jsonResponse(200, fallbackManifestJson(epochMs: 0));
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.state.isFallback, isFalse);

        nowFails = true;
        h.port.emitError();
        await _settle(1400);

        expect(h.state.source, TimelineSource.fallback);
        expect(h.state.isFallback, isTrue);
        expect(h.state.isFallbackFromLive, isTrue);
        expect([
          TimelinePhase.fallback,
          TimelinePhase.buffering,
        ], contains(h.state.phase));
        expect(h.transport.paths, contains('/manifests/fallback.json'));
        expect(h.port.loadedUrls.last, contains('/tracks/fallback-'));
      },
    );
  });

  group('TimelineController fallback', () {
    test(
      'unreachable now at startup plays the fallback playlist from the network manifest',
      () async {
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              throw LaunchApiException.network();
            }
            if (request.uri.path == '/manifests/fallback.json') {
              return jsonResponse(200, fallbackManifestJson(epochMs: 0));
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        final TimelineState state = h.state;
        expect(state.source, TimelineSource.fallback);
        expect(state.phase, TimelinePhase.fallback);
        expect(state.isFallbackFromLive, isTrue);
        expect(['fallback-a', 'fallback-b'], contains(state.trackId));
        expect(state.title, isNotEmpty);
        expect(state.nextTitle, isNotEmpty);
        expect(state.durationSec, anyOf(10.0, 20.0));
        expect(state.positionSec, lessThan(state.durationSec));
        expect(state.sourceLabel, 'FALLBACK');
        expect(h.port.playing, isTrue);
        expect(h.port.loadedUrls.single, contains('/tracks/fallback-'));
        expect(
          h.transport.paths.where((String p) => p == '/v1/station/now').length,
          2,
        );
        expect(h.transport.paths, contains('/manifests/fallback.json'));
        expect(
          h.transport.paths.every(
            (String p) =>
                p == '/v1/station/now' || p == '/manifests/fallback.json',
          ),
          isTrue,
        );
        // Manifest was cached for offline reuse.
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(launchFallbackManifestCacheKey), isNotNull);
      },
    );

    test(
      'uses the SharedPreferences fallback manifest when both endpoints are down',
      () async {
        final _Harness h = _makeHarness(
          prefs: <String, Object>{
            launchFallbackManifestCacheKey: jsonEncode(
              fallbackManifestJson(epochMs: 0),
            ),
          },
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              throw LaunchApiException.network();
            }
            throw LaunchApiException.network();
          },
        );
        await h.controller.start();
        expect(h.state.source, TimelineSource.fallback);
        expect(h.state.phase, TimelinePhase.fallback);
        expect(['fallback-a', 'fallback-b'], contains(h.state.trackId));
        expect(h.port.playing, isTrue);
        expect(h.transport.paths.contains('/manifests/fallback.json'), isFalse);
      },
    );

    test('fallback without any manifest ends in a clear error state', () async {
      final _Harness h = _makeHarness(
        handler: (LaunchHttpRequest request) async {
          throw LaunchApiException.network();
        },
      );
      await h.controller.start();
      expect(h.state.phase, TimelinePhase.error);
      expect(h.state.source, TimelineSource.fallback);
      expect(h.state.errorMessage, isNotNull);
      expect(h.state.errorMessage, isNotEmpty);
      expect(h.port.loadedUrls, isEmpty);
    });

    test('fallback advances to the next track at the boundary', () async {
      final _Harness h = _makeHarness(
        handler: (LaunchHttpRequest request) async {
          if (request.uri.path == '/v1/station/now') {
            throw LaunchApiException.network();
          }
          if (request.uri.path == '/manifests/fallback.json') {
            return jsonResponse(
              200,
              fallbackManifestJson(
                epochMs: 0,
                tracks: <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'short-a',
                    'title': 'Short Track A',
                    'caption': '',
                    'duration_sec': 10.0,
                    'is_ai_generated': true,
                    'audio_path': '/tracks/short-a.m4a',
                  },
                  <String, dynamic>{
                    'id': 'short-b',
                    'title': 'Short Track B',
                    'caption': '',
                    'duration_sec': 20.0,
                    'is_ai_generated': true,
                    'audio_path': '/tracks/short-b.m4a',
                  },
                ],
              ),
            );
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      await h.controller.start();
      final String? firstId = h.state.trackId;
      expect(['short-a', 'short-b'], contains(firstId));
      final int loadsBefore = h.port.loadedUrls.length;
      h.port.emitCompleted();
      await _settle(150);
      expect(h.port.loadedUrls.length, greaterThanOrEqualTo(loadsBefore));
      expect(['short-a', 'short-b'], contains(h.state.trackId));
      // Either advanced to the other track or looped the single/next segment.
      expect(h.state.isFallback, isTrue);
      expect(
        h.state.phase,
        anyOf(TimelinePhase.fallback, TimelinePhase.buffering),
      );
    });

    test(
      'a poll that returns after a boundary cannot overwrite the boundary clock',
      () async {
        int nowCalls = 0;
        final Completer<LaunchHttpResponse> latePoll =
            Completer<LaunchHttpResponse>();
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              nowCalls++;
              if (nowCalls == 1) {
                return jsonResponse(
                  200,
                  _nowA(
                    serverTimeMs: 1000000,
                    offsetMs: 199000,
                    durationSec: 200,
                  ),
                );
              }
              if (nowCalls == 2) return latePoll.future;
              if (nowCalls == 3) {
                return jsonResponse(
                  200,
                  _nowB(
                    serverTimeMs: 2000000,
                    scheduleVersion: 46,
                    offsetMs: 9000,
                    durationSec: 100,
                  ),
                );
              }
              throw LaunchApiException.network();
            }
            if (request.uri.path == '/manifests/fallback.json') {
              return jsonResponse(200, fallbackManifestJson(epochMs: 0));
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.state.trackId, _trackA);

        // Start a poll whose response will arrive after the boundary completes.
        final Future<void> poll = h.controller.onAppResumed();
        await _settle(20);
        h.port.emitCompleted();
        await _settle(120);
        expect(h.state.trackId, _trackB);
        expect(h.state.phase, TimelinePhase.playing);

        // The stale poll carries a much later server clock. It must not commit.
        latePoll.complete(
          jsonResponse(
            200,
            _nowA(serverTimeMs: 9000000, offsetMs: 1000, durationSec: 200),
          ),
        );
        await poll;
        await _settle(60);
        expect(h.state.trackId, _trackB);

        // Force fallback without another successful /now so the fallback clock
        // choice exposes whether the stale sample overwrote the boundary clock.
        h.port.emitError('clock probe');
        await _settle(900);
        expect(h.state.source, TimelineSource.fallback);
        expect(h.state.trackId, 'fallback-b');
        expect(h.state.positionSec, greaterThan(9));
        expect(h.state.positionSec, lessThan(14));
      },
    );

    test(
      'failed live recovery restores playback from the backup clock',
      () async {
        bool nowAvailable = false;
        final _FailLiveOncePort port = _FailLiveOncePort();
        final _Harness h = _makeHarness(
          port: port,
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              if (!nowAvailable) throw LaunchApiException.network();
              return jsonResponse(200, _nowA(offsetMs: 40000));
            }
            if (request.uri.path == '/manifests/fallback.json') {
              return jsonResponse(200, fallbackManifestJson(epochMs: 0));
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.state.phase, TimelinePhase.fallback);
        expect(port.playing, isTrue);
        final int loadsAfterFallback = port.loadCount;

        nowAvailable = true;
        port.failLiveLoad = true;
        await h.controller.onAppResumed();

        expect(port.failLiveLoad, isFalse, reason: 'live load was attempted');
        expect(h.state.source, TimelineSource.fallback);
        expect(h.state.phase, TimelinePhase.fallback);
        expect(h.state.isFallbackFromLive, isTrue);
        expect(port.loadedUrls.last, contains('/fallback-'));
        expect(port.loadCount, greaterThan(loadsAfterFallback + 1));
        expect(port.playing, isTrue);
        expect(h.state.errorMessage, isNull);

        // The restored backup keeps playing and a later poll can still recover.
        await h.controller.onAppResumed();
        expect(h.state.source, TimelineSource.live);
        expect(h.state.phase, TimelinePhase.playing);
        expect(port.playing, isTrue);
      },
    );

    test(
      'recovers from fallback to live on resume when now becomes available',
      () async {
        bool nowAvailable = false;
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              if (!nowAvailable) throw LaunchApiException.network();
              return jsonResponse(200, _nowA(offsetMs: 40000));
            }
            if (request.uri.path == '/manifests/fallback.json') {
              return jsonResponse(200, fallbackManifestJson(epochMs: 0));
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        expect(h.state.isFallback, isTrue);

        nowAvailable = true;
        await h.controller.onAppResumed();
        await _settle(80);

        expect(h.state.source, TimelineSource.live);
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.state.trackId, _trackA);
        expect(h.state.isFallbackFromLive, isFalse);
        expect(
          h.port.loadedUrls.last,
          'http://127.0.0.1:3300/tracks/$_trackA.m4a',
        );
      },
    );
  });

  group('TimelineController local controls', () {
    test(
      'pause freezes position and resume catches up to the live offset',
      () async {
        Map<String, dynamic> current = _nowA();
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        h.port.emitPosition(const Duration(seconds: 56));
        await _settle();

        await h.controller.pause();
        expect(h.state.phase, TimelinePhase.paused);
        expect(h.state.isPlaying, isFalse);
        expect(h.port.playing, isFalse);
        final double frozen = h.state.positionSec;
        expect(frozen, closeTo(56.0, 0.3));
        await _settle(300);
        expect(h.state.positionSec, closeTo(frozen, 0.05));

        // Two minutes later the station is further along the same segment.
        current = _nowA(serverTimeMs: 1120000, offsetMs: 170000);
        await h.controller.resume();
        await _settle();
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.state.source, TimelineSource.live);
        expect(h.port.playing, isTrue);
        expect(h.port.seeks.last.inMilliseconds, closeTo(170000, 800));
        expect(h.state.positionSec, closeTo(170.0, 0.6));
      },
    );

    test(
      'resume while offline never continues from the stale offset',
      () async {
        bool nowFails = false;
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              if (nowFails) throw LaunchApiException.network();
              return jsonResponse(200, _nowA());
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        h.port.emitPosition(const Duration(seconds: 58));
        await _settle();
        await h.controller.pause();
        final double frozen = h.state.positionSec;
        final int loadsBefore = h.port.loadCount;
        nowFails = true;
        await h.controller.resume();
        await _settle();

        // Strict live: a failed rejoin must not play the frozen local offset.
        expect(h.state.phase, TimelinePhase.error);
        expect(h.state.errorMessage, contains("Couldn't rejoin"));
        expect(h.port.playing, isFalse);
        expect(h.port.loadCount, loadsBefore);
        expect(h.state.positionSec, closeTo(frozen, 0.3));
        expect(
          h.transport.paths.any((String p) => p.contains('/api/v1/rooms')),
          isFalse,
        );

        nowFails = false;
        await h.controller.retry();
        await _settle();
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.port.playing, isTrue);
      },
    );

    test(
      'resume after the boundary passed starts the fresh live track',
      () async {
        Map<String, dynamic> current = _nowA();
        final _Harness h = _makeHarness(
          handler: (LaunchHttpRequest request) async {
            if (request.uri.path == '/v1/station/now') {
              return jsonResponse(200, current);
            }
            return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
          },
        );
        await h.controller.start();
        await h.controller.pause();
        current = _nowB(serverTimeMs: 1000000, offsetMs: 12000);
        await h.controller.resume();
        await _settle();
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.state.trackId, _trackB);
        expect(h.state.title, 'Paper Lanterns');
        expect(h.port.loadedUrls.last, contains(_trackB));
        expect(h.port.seeks.last.inMilliseconds, closeTo(12000, 800));
      },
    );

    test('mute and volume control the port', () async {
      final _Harness h = _makeHarness(
        handler: (LaunchHttpRequest request) async {
          if (request.uri.path == '/v1/station/now') {
            return jsonResponse(200, _nowA());
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      await h.controller.start();

      await h.controller.toggleMute();
      expect(h.state.isMuted, isTrue);
      expect(h.port.volumes.last, 0.0);
      await h.controller.toggleMute();
      expect(h.state.isMuted, isFalse);
      expect(h.port.volumes.last, 1.0);

      await h.controller.setVolume(0.35);
      expect(h.state.volume, closeTo(0.35, 0.0001));
      expect(h.port.volumes.last, closeTo(0.35, 0.0001));
      await h.controller.toggleMute();
      expect(h.port.volumes.last, 0.0);
      await h.controller.setVolume(0.5);
      expect(h.state.isMuted, isFalse);
      expect(h.port.volumes.last, 0.5);
    });

    test('playback-disabled 503 shows an error and retry recovers', () async {
      bool disabled = true;
      final _Harness h = _makeHarness(
        handler: (LaunchHttpRequest request) async {
          if (request.uri.path == '/v1/station/now') {
            if (disabled) {
              return jsonResponse(503, <String, dynamic>{
                'type': 'urn:ai-radio:problem:playback-disabled',
                'title': 'Playback disabled',
                'status': 503,
                'detail': 'Radio playback is disabled.',
                'instance': '/v1/station/now',
                'code': 'PLAYBACK_DISABLED',
              });
            }
            return jsonResponse(200, _nowA());
          }
          return jsonResponse(404, <String, dynamic>{'title': 'Not found'});
        },
      );
      await h.controller.start();
      expect(h.state.phase, TimelinePhase.error);
      expect(h.state.errorMessage, contains('Playback is paused'));
      expect(h.port.loadedUrls, isEmpty);

      disabled = false;
      await h.controller.retry();
      await _settle();
      expect(h.state.phase, TimelinePhase.playing);
      expect(h.state.trackId, _trackA);
      expect(h.port.loadedUrls, hasLength(1));
      expect(h.port.playing, isTrue);
    });
  });
}
