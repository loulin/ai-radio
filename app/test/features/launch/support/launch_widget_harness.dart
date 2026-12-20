import 'dart:convert';

import 'package:ai_radio/src/app/launch_radio_app.dart';
import 'package:ai_radio/src/core/launch/guest_session.dart';
import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_bootstrap.dart';
import 'package:ai_radio/src/core/launch/launch_flags.dart';
import 'package:ai_radio/src/core/launch/launch_links.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/features/launch/launch_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/launch/support/fake_timeline_port.dart';
import '../../../core/launch/support/launch_fixtures.dart';

final List<ProviderContainer> _activeContainers = <ProviderContainer>[];

/// Like [testWidgets], but unmounts the app and disposes the ProviderContainer
/// before the binding checks for pending timers (the timeline ticker/poll and
/// request polling are periodic timers).
void launchTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (WidgetTester tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      for (final ProviderContainer container in List<ProviderContainer>.of(
        _activeContainers,
      )) {
        try {
          container.dispose();
        } catch (_) {
          // Already disposed by the test.
        }
      }
      _activeContainers.clear();
      await tester.pump();
    }
  });
}

/// In-memory launch API used by widget tests. No network is touched.
class FakeLaunchBackend {
  bool nowFails = false;
  bool playbackDisabled = false;
  bool maintenance = false;
  String maintenanceMessage = '';
  String minSupportedVersion = '1.0.0';
  String latestVersion = '1.0.0';
  int flagsVersion = 3;
  bool textSongRequest = true;
  bool libraryBrowse = true;
  bool reportButton = true;
  bool reportFails = false;
  bool libraryFails = false;
  bool requestFails = false;
  bool configFails = false;
  int configTtlSec = 60;
  int? requestErrorStatus;
  String? requestErrorCode;
  String? requestErrorMessage;
  Future<LaunchHttpResponse?> Function(LaunchHttpRequest request)?
  requestInterceptor;
  String? configEtagOverride;
  String? iosStoreUrl;
  String? androidStoreUrl;

  int nowServerTimeMs = 1766113902000;
  int nowOffsetSec = 50;
  double nowDurationSec = 200;
  int scheduleVersion = 42;
  String nowTrackId = '11111111-1111-4111-8111-111111111111';
  String nowTitle = 'Neon Rain on the Overpass';
  String nowCaption = 'A slow synth ballad for the last train home.';
  String nowNextTitle = 'Paper Lanterns';
  String nowAudioPath = '/tracks/11111111-1111-4111-8111-111111111111.m4a';

  Map<String, dynamic>? requestResponse;
  Map<String, dynamic>? pollResponse;
  List<Map<String, dynamic>>? libraryItems;

  final List<LaunchHttpRequest> requests = <LaunchHttpRequest>[];

  List<String> get paths =>
      requests.map((LaunchHttpRequest r) => r.uri.path).toList();

  List<LaunchHttpRequest> requestsTo(String path, {String? method}) {
    return requests
        .where(
          (LaunchHttpRequest r) =>
              r.uri.path == path && (method == null || r.method == method),
        )
        .toList();
  }

  Map<String, dynamic> defaultRequestResponse() => requestResultJson(
    outcome: 'library_match',
    queuePosition: 1,
    etaSeconds: 12,
    scheduledStartAtMs: nowServerTimeMs + 12000,
    message:
        'Matched in the library and scheduled as the next available track.',
    track: <String, dynamic>{
      'id': 'track-morning',
      'title': 'Morning Sun',
      'caption': 'Warm acoustic folk for first light.',
      'duration_sec': 180.0,
      'audio_path': '/tracks/track-morning.m4a',
      'is_ai_generated': true,
    },
  );

  List<Map<String, dynamic>> defaultLibraryItems() => <Map<String, dynamic>>[
    libraryItemJson(
      id: 'track-morning',
      trackNo: 12,
      title: 'Morning Sun',
      caption: 'Warm acoustic folk for first light.',
      durationSec: 180,
      tags: <String>['acoustic', 'folk', 'morning'],
      language: 'english',
      vocalStyle: 'male vocal',
    ),
    libraryItemJson(
      id: 'track-neon',
      trackNo: 231,
      title: 'Neon Rain on the Overpass',
      caption: 'A slow synth ballad for the last train home.',
      durationSec: 200,
      tags: <String>['synth', 'rain', 'night'],
      language: 'english',
      vocalStyle: 'female vocal',
    ),
  ];

  Future<LaunchHttpResponse> handle(LaunchHttpRequest request) async {
    requests.add(request);
    final Future<LaunchHttpResponse?> Function(LaunchHttpRequest)? interceptor =
        requestInterceptor;
    if (interceptor != null) {
      final LaunchHttpResponse? intercepted = await interceptor(request);
      if (intercepted != null) return intercepted;
    }
    final String path = request.uri.path;
    if (request.method == 'GET' && path == '/v1/config') {
      if (configFails) throw LaunchApiException.network();
      final Map<String, dynamic> body = configJson(
        flagsVersion: flagsVersion,
        ttlSec: configTtlSec,
        textSongRequest: textSongRequest,
        libraryBrowse: libraryBrowse,
        reportButton: reportButton,
        maintenance: maintenance,
        maintenanceMessage: maintenanceMessage,
        minSupportedVersion: minSupportedVersion,
        latestVersion: latestVersion,
        iosStoreUrl: iosStoreUrl,
        androidStoreUrl: androidStoreUrl,
      );
      final String etag = configEtagOverride ?? '"fake-${body.hashCode}"';
      if (request.headers['If-None-Match'] == etag) {
        return LaunchHttpResponse(
          statusCode: 304,
          headers: <String, String>{'etag': etag},
        );
      }
      return LaunchHttpResponse(
        statusCode: 200,
        json: body,
        body: jsonEncode(body),
        headers: <String, String>{'etag': etag},
      );
    }
    if (request.method == 'POST' && path == '/v1/session') {
      return jsonResponse(200, <String, dynamic>{
        'schema_version': 1,
        'guest_token': 'test-guest-token',
        'token_id': 'test-token-id',
        'expires_at': DateTime.now()
            .add(const Duration(days: 30))
            .toUtc()
            .toIso8601String(),
      });
    }
    if (request.method == 'GET' && path == '/v1/station/now') {
      if (playbackDisabled) {
        return jsonResponse(503, <String, dynamic>{
          'type': 'urn:ai-radio:problem:playback-disabled',
          'title': 'Playback disabled',
          'status': 503,
          'detail': 'Radio playback is disabled by feature flag.',
          'instance': '/v1/station/now',
          'code': 'PLAYBACK_DISABLED',
        });
      }
      if (nowFails) throw LaunchApiException.network();
      return jsonResponse(
        200,
        nowJson(
          serverTimeMs: nowServerTimeMs,
          scheduleVersion: scheduleVersion,
          trackId: nowTrackId,
          title: nowTitle,
          caption: nowCaption,
          durationSec: nowDurationSec,
          startedAtMs: nowServerTimeMs - nowOffsetSec * 1000,
          offsetSec: nowOffsetSec,
          audioPath: nowAudioPath,
          nextTitle: nowNextTitle,
        ),
      );
    }
    if (request.method == 'GET' && path == '/v1/library') {
      if (libraryFails) {
        return jsonResponse(500, <String, dynamic>{
          'type': 'about:blank',
          'title': 'Library error',
          'status': 500,
          'detail': 'Temporary failure.',
          'instance': path,
        });
      }
      final String q = (request.uri.queryParameters['q'] ?? '')
          .trim()
          .toLowerCase();
      final List<Map<String, dynamic>> items =
          libraryItems ?? defaultLibraryItems();
      final List<Map<String, dynamic>> filtered = q.isEmpty
          ? items
          : items.where((Map<String, dynamic> item) {
              final String haystack = <String>[
                item['title'].toString(),
                item['caption'].toString(),
                (item['tags'] as List<dynamic>).join(' '),
              ].join(' ').toLowerCase();
              return haystack.contains(q);
            }).toList();
      return jsonResponse(
        200,
        libraryJson(items: filtered, total: filtered.length),
      );
    }
    if (request.method == 'POST' && path == '/v1/requests') {
      if (requestFails) {
        if (requestErrorStatus != null) {
          return jsonResponse(requestErrorStatus!, <String, dynamic>{
            'type': 'urn:ai-radio:problem:request-error',
            'title': 'Request failed',
            'status': requestErrorStatus,
            'detail': requestErrorMessage ?? 'Request could not be accepted.',
            'instance': path,
            'code': requestErrorCode ?? 'REQUEST_FAILED',
          });
        }
        throw LaunchApiException.network();
      }
      return jsonResponse(200, requestResponse ?? defaultRequestResponse());
    }
    if (request.method == 'GET' && path.startsWith('/v1/requests/')) {
      final String id = path.split('/').last;
      return jsonResponse(
        200,
        pollResponse ??
            requestResultJson(
              outcome: 'queued',
              requestId: id,
              queuePosition: 1,
              etaSeconds: 5,
              message: 'Your idea is already being prepared.',
              request: <String, dynamic>{
                'id': id,
                'status': 'scheduled',
                'prompt': 'x',
                'queue_position': 1,
                'eta_seconds': 5,
              },
            ),
      );
    }
    if (request.method == 'POST' && path == '/v1/report') {
      if (reportFails) {
        return jsonResponse(500, <String, dynamic>{
          'type': 'about:blank',
          'title': 'Report failed',
          'status': 500,
          'detail': 'Temporary failure.',
          'instance': path,
        });
      }
      return jsonResponse(201, <String, dynamic>{
        'id': 'report-1',
        'status': 'received',
        'created_at': '2026-12-18T12:00:00.000Z',
      });
    }
    if (request.method == 'GET' && path == '/manifests/fallback.json') {
      return jsonResponse(200, fallbackManifestJson(epochMs: 0));
    }
    return jsonResponse(404, <String, dynamic>{
      'type': 'about:blank',
      'title': 'Not Found',
      'status': 404,
      'detail': 'No such route',
      'instance': path,
      'code': 'NOT_FOUND',
    });
  }
}

class SharedTrackCall {
  const SharedTrackCall({
    required this.title,
    required this.caption,
    required this.url,
    this.message,
    this.sharePositionOrigin,
  });

  final String title;
  final String caption;
  final Uri url;
  final String? message;
  final Rect? sharePositionOrigin;
}

class RecordingShareService implements TrackShareService {
  final List<SharedTrackCall> calls = <SharedTrackCall>[];

  @override
  Future<void> shareTrack({
    required String title,
    required String caption,
    required Uri url,
    String? message,
    Rect? sharePositionOrigin,
  }) async {
    calls.add(
      SharedTrackCall(
        title: title,
        caption: caption,
        url: url,
        message: message,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}

class RecordingExternalLinkLauncher implements ExternalLinkLauncher {
  final List<Uri> uris = <Uri>[];

  @override
  Future<bool> launch(Uri uri) async {
    uris.add(uri);
    return true;
  }
}

class LaunchTestHarness {
  LaunchTestHarness({
    required this.container,
    required this.backend,
    required this.port,
    required this.shareService,
    required this.linkLauncher,
  });

  final ProviderContainer container;
  final FakeLaunchBackend backend;
  final FakeTimelineAudioPort port;
  final RecordingShareService shareService;
  final RecordingExternalLinkLauncher linkLauncher;

  TimelineState get state => container.read(timelineControllerProvider);
  TimelineController get controller =>
      container.read(timelineControllerProvider.notifier);
}

Future<LaunchTestHarness> pumpLaunchApp(
  WidgetTester tester, {
  FakeLaunchBackend? backend,
  Map<String, Object>? prefs,
  bool welcomeConfirmed = true,
  Size size = const Size(390, 844),
  LaunchFlagsSyncPolicy? syncPolicy,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final FakeLaunchBackend b = backend ?? FakeLaunchBackend();
  final Map<String, Object> mockPrefs = Map<String, Object>.of(
    prefs ?? <String, Object>{},
  );
  if (welcomeConfirmed) {
    mockPrefs[launchWelcomeConfirmedKey] = true;
  }
  SharedPreferences.setMockInitialValues(mockPrefs);

  final FakeTimelineAudioPort port = FakeTimelineAudioPort();
  final RecordingShareService shareService = RecordingShareService();
  final RecordingExternalLinkLauncher linkLauncher =
      RecordingExternalLinkLauncher();
  final ProviderContainer container = ProviderContainer(
    overrides: [
      trackShareServiceProvider.overrideWithValue(shareService),
      externalLinkLauncherProvider.overrideWithValue(linkLauncher),
      launchEnvironmentProvider.overrideWithValue(
        LaunchEnvironment.fromEnvironment(
          environment: const <String, String>{},
          isRelease: false,
        ),
      ),
      bootstrapFetcherProvider.overrideWithValue(
        FakeBootstrapFetcher(
          (Uri url) async => bootstrapJson(
            maintenance: b.maintenance,
            maintenanceMessage: b.maintenanceMessage,
            minSupportedVersion: b.minSupportedVersion,
            latestVersion: b.latestVersion,
          ),
        ),
      ),
      launchTransportProvider.overrideWithValue(FakeLaunchTransport(b.handle)),
      if (syncPolicy != null)
        launchFlagsSyncPolicyProvider.overrideWithValue(syncPolicy),
      timelineAudioPortProvider.overrideWithValue(port),
      guestTokenStorageProvider.overrideWithValue(InMemoryGuestTokenStorage()),
    ],
  );
  _activeContainers.add(container);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const LaunchRadioApp(),
    ),
  );
  await pumpFor(tester, const Duration(milliseconds: 200));
  return LaunchTestHarness(
    container: container,
    backend: b,
    port: port,
    shareService: shareService,
    linkLauncher: linkLauncher,
  );
}

Future<void> pumpFor(
  WidgetTester tester,
  Duration duration, {
  Duration step = const Duration(milliseconds: 50),
}) async {
  final int iterations = (duration.inMilliseconds / step.inMilliseconds)
      .ceil()
      .clamp(1, 400);
  for (int i = 0; i < iterations; i++) {
    await tester.pump(step);
  }
}

Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 120,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (int i = 0; i < maxPumps; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(step);
  }
  fail('Widget not found after $maxPumps pumps: $finder');
}

Future<void> pumpUntilGone(
  WidgetTester tester,
  Finder finder, {
  int maxPumps = 120,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (int i = 0; i < maxPumps; i++) {
    if (finder.evaluate().isEmpty) return;
    await tester.pump(step);
  }
  fail('Widget still present after $maxPumps pumps: $finder');
}

Future<void> tapKey(WidgetTester tester, Key key) async {
  final Finder finder = find.byKey(key);
  await pumpUntilFound(tester, finder);
  // Bottom sheets animate in and long forms live in scroll views: wait for
  // layout to settle, scroll the target into view and verify it is on screen
  // before tapping.
  await pumpFor(tester, const Duration(milliseconds: 260));
  for (int attempt = 0; attempt < 3; attempt++) {
    try {
      await tester.ensureVisible(finder);
    } catch (_) {
      // Not inside a scrollable.
    }
    await pumpFor(tester, const Duration(milliseconds: 160));
    final Offset center = tester.getCenter(finder);
    final Size view = tester.view.physicalSize / tester.view.devicePixelRatio;
    final bool onScreen =
        center.dx >= 0 &&
        center.dx <= view.width &&
        center.dy >= 0 &&
        center.dy <= view.height;
    if (onScreen) break;
  }
  await tester.tap(finder);
  await pumpFor(tester, const Duration(milliseconds: 120));
}

/// Reads the visible text of a keyed Text / composite control.
String textOf(WidgetTester tester, Key key) {
  final Finder finder = find.byKey(key);
  expect(
    finder,
    findsOneWidget,
    reason: 'expected exactly one widget for $key',
  );
  final Widget widget = tester.widget(finder);
  if (widget is Text) {
    return widget.data ?? widget.textSpan?.toPlainText() ?? '';
  }
  final Finder descendant = find.descendant(
    of: finder,
    matching: find.byType(Text),
  );
  if (descendant.evaluate().isNotEmpty) {
    final Text text = tester.widget<Text>(descendant.first);
    return text.data ?? text.textSpan?.toPlainText() ?? '';
  }
  return '';
}

String encodeManifest(Map<String, dynamic> manifest) => jsonEncode(manifest);
