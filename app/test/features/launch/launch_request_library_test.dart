import 'dart:async';

import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:ai_radio/src/core/launch/launch_flags.dart';
import 'package:ai_radio/src/core/launch/local_library.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/launch/support/launch_fixtures.dart';
import 'support/launch_widget_harness.dart';

Future<void> _openRequest(WidgetTester tester, LaunchTestHarness h) async {
  await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
  await pumpFor(tester, const Duration(milliseconds: 250));
  await tapKey(tester, LaunchKeys.tabRequest);
  await pumpUntilFound(tester, find.byKey(LaunchKeys.requestPromptInput));
  await pumpFor(tester, const Duration(milliseconds: 250));
}

Future<void> _submitPrompt(WidgetTester tester, String prompt) async {
  await tester.enterText(find.byKey(LaunchKeys.requestPromptInput), prompt);
  await pumpFor(tester, const Duration(milliseconds: 150));
  await tapKey(tester, LaunchKeys.requestSubmitButton);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  group('Request screen', () {
    launchTest(
      'library_match: lazy guest session, idempotency key and token reuse',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(tester);
        await _openRequest(tester, h);
        expect(
          textOf(tester, LaunchKeys.requestBroadcastNotice),
          "Your request may shape the public broadcast. Please don't include personal details.",
        );
        // No guest session is created until the first submission.
        expect(h.backend.requestsTo('/v1/session', method: 'POST'), isEmpty);
        expect(h.backend.requestsTo('/v1/requests', method: 'POST'), isEmpty);

        await _submitPrompt(tester, 'Morning sunlight acoustic indie folk');
        await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));

        expect(textOf(tester, LaunchKeys.requestResultOutcome), "You're next.");
        expect(textOf(tester, LaunchKeys.requestResultTitle), 'Morning Sun');
        expect(
          textOf(tester, LaunchKeys.requestResultEta),
          'Plays right after this song — about 12 seconds.',
        );
        expect(find.byKey(LaunchKeys.requestError), findsNothing);
        expect(find.textContaining('AI-GENERATED'), findsNothing);
        expect(find.text('AI-generated music'), findsOneWidget);

        final List<LaunchHttpRequest> sessions = h.backend.requestsTo(
          '/v1/session',
          method: 'POST',
        );
        final List<LaunchHttpRequest> requests = h.backend.requestsTo(
          '/v1/requests',
          method: 'POST',
        );
        expect(sessions, hasLength(1));
        expect(requests, hasLength(1));
        expect(
          sessions.single.headers.keys.map((String k) => k.toLowerCase()),
          isNot(contains('x-radio-client')),
        );
        expect(
          requests.single.headers['Authorization'],
          'Bearer test-guest-token',
        );
        expect(
          requests.single.headers['Idempotency-Key'],
          matches(
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ),
          ),
        );
        expect(
          requests.single.body!['prompt'],
          'Morning sunlight acoustic indie folk',
        );
        expect(requests.single.body!.containsKey('title'), isFalse);
        expect(
          h.backend.paths.indexOf('/v1/session'),
          lessThan(h.backend.paths.indexOf('/v1/requests')),
        );

        // A second submission reuses the in-memory guest token and a new key.
        await _submitPrompt(tester, 'A second quiet idea for the host');
        await pumpFor(tester, const Duration(milliseconds: 400));
        expect(
          h.backend.requestsTo('/v1/session', method: 'POST'),
          hasLength(1),
        );
        final List<LaunchHttpRequest> two = h.backend.requestsTo(
          '/v1/requests',
          method: 'POST',
        );
        expect(two, hasLength(2));
        expect(
          two[1].headers['Idempotency-Key'],
          isNot(two[0].headers['Idempotency-Key']),
        );
      },
    );

    launchTest('queued result shows queue position and polls until scheduled', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..requestResponse = requestResultJson(
          outcome: 'queued',
          requestId: 'req-42',
          queuePosition: 1,
          etaSeconds: 20,
          message: 'Your idea is in line for the live generator.',
          request: <String, dynamic>{
            'id': 'req-42',
            'status': 'queued',
            'prompt': 'x',
            'queue_position': 1,
            'eta_seconds': 20,
          },
        )
        ..pollResponse = requestResultJson(
          outcome: 'queued',
          requestId: 'req-42',
          queuePosition: 1,
          etaSeconds: 5,
          message: 'Your song is being prepared.',
          request: <String, dynamic>{
            'id': 'req-42',
            'status': 'scheduled',
            'prompt': 'x',
            'queue_position': 1,
            'eta_seconds': 5,
          },
        );
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await _openRequest(tester, h);
      await _submitPrompt(tester, 'A new song for the quiet hours');
      await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));

      expect(
        textOf(tester, LaunchKeys.requestResultOutcome),
        'Your song is in the studio.',
      );
      expect(textOf(tester, LaunchKeys.requestResultStatus), 'In the studio');
      expect(
        textOf(tester, LaunchKeys.requestResultEta),
        'Next in line · about 20 seconds',
      );
      expect(
        find.textContaining(
          'We\'ll add it to the show as soon as it\'s ready.',
        ),
        findsOneWidget,
      );
      expect(backend.requestsTo('/v1/requests/req-42'), isEmpty);

      // The 9s poll updates the same card in place and stops once scheduled.
      await tester.pump(const Duration(seconds: 9));
      await pumpFor(tester, const Duration(milliseconds: 400));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultStatus));
      expect(
        textOf(tester, LaunchKeys.requestResultOutcome),
        'Your song is on the way.',
      );
      expect(textOf(tester, LaunchKeys.requestResultStatus), 'On the way');
      expect(
        textOf(tester, LaunchKeys.requestResultEta),
        'Plays right after this song — about 5 seconds.',
      );
      final List<LaunchHttpRequest> polls = backend.requestsTo(
        '/v1/requests/req-42',
      );
      expect(polls, hasLength(1));
      expect(polls.single.method, 'GET');
      expect(polls.single.headers['Authorization'], 'Bearer test-guest-token');
    });

    launchTest(
      'no_match explains why and degraded library match is clearly labelled',
      (WidgetTester tester) async {
        final FakeLaunchBackend backend = FakeLaunchBackend()
          ..requestResponse = requestResultJson(
            outcome: 'no_match',
            degraded: true,
            disabledReason: 'WORKER_OFFLINE',
            message: 'No matching track was found in the library.',
          );
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          backend: backend,
        );
        await _openRequest(tester, h);
        await _submitPrompt(tester, 'An impossible idea with no match');
        await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));
        expect(
          textOf(tester, LaunchKeys.requestResultOutcome),
          'No match for that one yet.',
        );
        expect(
          find.text('Try a mood, a genre, or an instrument — or rephrase it.'),
          findsOneWidget,
        );
        expect(find.textContaining('No matching track'), findsNothing);
        expect(find.textContaining('WORKER_OFFLINE'), findsNothing);

        // A degraded library match is explicitly marked as a fallback pick.
        backend.requestResponse = requestResultJson(
          outcome: 'library_match',
          degraded: true,
          disabledReason: 'QUEUE_FULL',
          message: 'Closest library match selected.',
          track: <String, dynamic>{
            'id': 'pick-1',
            'title': 'Library Pick',
            'caption': 'A quiet fallback from the shelf.',
            'duration_sec': 120.0,
            'audio_path': '/tracks/pick-1.m4a',
            'is_ai_generated': true,
          },
        );
        await tester.enterText(
          find.byKey(LaunchKeys.requestPromptInput),
          'Another idea while the queue is full',
        );
        await pumpFor(tester, const Duration(milliseconds: 150));
        await tapKey(tester, LaunchKeys.requestSubmitButton);
        await pumpFor(tester, const Duration(milliseconds: 500));
        expect(
          textOf(tester, LaunchKeys.requestResultOutcome),
          'A library pick for now.',
        );
        expect(textOf(tester, LaunchKeys.requestResultTitle), 'Library Pick');
        expect(
          textOf(tester, LaunchKeys.requestResultReason),
          "The studio is busy right now, so we've queued a library pick instead.",
        );
        expect(find.textContaining('DEGRADED'), findsNothing);
        expect(find.textContaining('QUEUE_FULL'), findsNothing);
        expect(
          textOf(tester, LaunchKeys.requestResultEta),
          'Later in the show.',
        );
      },
    );

    launchTest('network failure retries with the same Idempotency-Key', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..requestFails = true;
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await _openRequest(tester, h);
      await _submitPrompt(tester, 'Morning sunlight acoustic indie folk');
      await pumpUntilFound(tester, find.byKey(LaunchKeys.requestError));
      expect(find.textContaining("Couldn't reach the station"), findsOneWidget);
      expect(find.byKey(LaunchKeys.requestResultCard), findsNothing);
      expect(find.byKey(LaunchKeys.requestRetryButton), findsOneWidget);

      backend.requestFails = false;
      await tapKey(tester, LaunchKeys.requestRetryButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));
      expect(textOf(tester, LaunchKeys.requestResultOutcome), "You're next.");
      expect(find.byKey(LaunchKeys.requestError), findsNothing);

      final List<LaunchHttpRequest> attempts = h.backend.requestsTo(
        '/v1/requests',
        method: 'POST',
      );
      expect(attempts, hasLength(2));
      expect(
        attempts[0].headers['Idempotency-Key'],
        attempts[1].headers['Idempotency-Key'],
      );
      expect(attempts[0].headers['Idempotency-Key'], isNotEmpty);
      expect(h.backend.requestsTo('/v1/session', method: 'POST'), hasLength(1));
    });

    launchTest(
      'content filter and feature-disabled errors are explicit and not retried',
      (WidgetTester tester) async {
        final FakeLaunchBackend backend = FakeLaunchBackend()
          ..requestFails = true
          ..requestErrorStatus = 422
          ..requestErrorCode = 'CONTENT_FILTERED'
          ..requestErrorMessage = 'That idea cannot be used. Try another.';
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          backend: backend,
        );
        await _openRequest(tester, h);
        await _submitPrompt(tester, 'Something filtered');
        await pumpUntilFound(tester, find.byKey(LaunchKeys.requestError));
        expect(
          find.text(
            'That request was blocked by our content rules. Try different words.',
          ),
          findsOneWidget,
        );
        expect(find.byKey(LaunchKeys.requestRetryButton), findsNothing);

        backend
          ..requestErrorStatus = 403
          ..requestErrorCode = 'FEATURE_DISABLED'
          ..requestErrorMessage = 'Song requests are paused by the station.';
        await tester.enterText(
          find.byKey(LaunchKeys.requestPromptInput),
          'Another prompt while disabled',
        );
        await pumpFor(tester, const Duration(milliseconds: 150));
        await tapKey(tester, LaunchKeys.requestSubmitButton);
        await pumpFor(tester, const Duration(milliseconds: 400));
        expect(
          find.text(
            "Requests aren't available right now. Please try again later.",
          ),
          findsOneWidget,
        );
        expect(find.byKey(LaunchKeys.requestRetryButton), findsNothing);
      },
    );

    launchTest('text_song_request disabled hides the form and explains why', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..textSongRequest = false;
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 300));
      await tapKey(tester, LaunchKeys.tabRequest);
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.requestDisabledNotice),
      );
      await pumpFor(tester, const Duration(milliseconds: 250));
      expect(find.text("Requests aren't available right now."), findsOneWidget);
      expect(find.textContaining('Keep listening'), findsOneWidget);
      expect(find.byKey(LaunchKeys.requestPromptInput), findsNothing);
      expect(find.byKey(LaunchKeys.requestSubmitButton), findsNothing);
      expect(find.byKey(LaunchKeys.requestResultCard), findsNothing);
      expect(find.textContaining('AI disclosure'), findsNothing);
      expect(find.byKey(LaunchKeys.tabRequest), findsOneWidget);
      expect(h.backend.requestsTo('/v1/requests'), isEmpty);
    });
  });

  launchTest(
    'no_match similar_tracks show candidate cards requestable by track_id',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..requestResponse = requestResultJson(
          outcome: 'no_match',
          similarTracks: <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'candidate-1',
              'title': 'Closest Light',
              'caption': 'A gentle near match.',
              'duration_sec': 120.0,
              'audio_path': '/tracks/candidate-1.m4a',
              'is_ai_generated': true,
            },
          ],
        );
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await _openRequest(tester, h);
      await _submitPrompt(tester, 'An impossible idea with no match');
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.requestSimilarTrack('candidate-1')),
      );
      expect(find.text('Closest Light'), findsOneWidget);

      backend.requestResponse = requestResultJson(
        outcome: 'library_match',
        queuePosition: 1,
        etaSeconds: 12,
        track: <String, dynamic>{
          'id': 'candidate-1',
          'title': 'Closest Light',
          'caption': 'A gentle near match.',
          'duration_sec': 120.0,
          'audio_path': '/tracks/candidate-1.m4a',
          'is_ai_generated': true,
        },
      );
      await tapKey(tester, LaunchKeys.requestSimilarButton('candidate-1'));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultTitle));
      expect(textOf(tester, LaunchKeys.requestResultTitle), 'Closest Light');
      final LaunchHttpRequest last = h.backend
          .requestsTo('/v1/requests', method: 'POST')
          .last;
      expect(last.body, <String, dynamic>{'track_id': 'candidate-1'});
    },
  );

  launchTest('request result shares the requested track Web URL', (
    WidgetTester tester,
  ) async {
    final LaunchTestHarness h = await pumpLaunchApp(tester);
    await _openRequest(tester, h);
    await _submitPrompt(tester, 'Morning sunlight acoustic indie folk');
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));
    await tapKey(tester, LaunchKeys.requestResultShareButton);
    await pumpFor(tester, const Duration(milliseconds: 100));
    expect(h.shareService.calls, hasLength(1));
    expect(
      h.shareService.calls.single.url.toString(),
      'http://127.0.0.1:3320/?track=track-morning',
    );
  });

  group('Library screen', () {
    Future<void> openLibrary(WidgetTester tester) async {
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
      );
      await pumpFor(tester, const Duration(milliseconds: 300));
    }

    launchTest(
      'lists tracks with AI label, duration, tags and reports a track',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(tester);
        await openLibrary(tester);
        expect(textOf(tester, LaunchKeys.libraryCount), '2 songs in rotation');
        expect(find.text('Morning Sun'), findsOneWidget);
        expect(find.text('Neon Rain on the Overpass'), findsOneWidget);
        expect(find.text('AI-GENERATED'), findsNothing);
        expect(find.text('Every song here is made with AI.'), findsOneWidget);
        expect(find.text('#231'), findsOneWidget);
        expect(find.text('PINNED'), findsNothing);
        expect(find.textContaining('ace-music'), findsNothing);
        expect(find.textContaining('zh'), findsNothing);
        expect(find.textContaining('3:00'), findsOneWidget);
        expect(find.textContaining('acoustic'), findsWidgets);
        expect(
          find.textContaining('Warm acoustic folk for first light.'),
          findsOneWidget,
        );
        expect(
          find.byKey(LaunchKeys.libraryRowMore('track-morning')),
          findsOneWidget,
        );
        expect(
          find.byKey(LaunchKeys.libraryRowMore('track-neon')),
          findsOneWidget,
        );
        expect(
          find.byKey(LaunchKeys.libraryRequest('track-morning')),
          findsOneWidget,
        );
        expect(
          find.byKey(LaunchKeys.libraryReport('track-morning')),
          findsNothing,
          reason: 'Report is secondary inside the row overflow menu',
        );

        await tapKey(tester, LaunchKeys.libraryRowMore('track-morning'));
        await pumpUntilFound(
          tester,
          find.byKey(LaunchKeys.libraryReport('track-morning')),
        );
        await tapKey(tester, LaunchKeys.libraryReport('track-morning'));
        await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSheet));
        await pumpFor(tester, const Duration(milliseconds: 300));
        expect(find.textContaining('Reporting: Morning Sun'), findsOneWidget);
        await tapKey(tester, LaunchKeys.reportReason('misinformation'));
        await tapKey(tester, LaunchKeys.reportSubmitButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSuccess));
        final Map<String, dynamic> body = h.backend
            .requestsTo('/v1/report', method: 'POST')
            .single
            .body!;
        expect(body['track_id'], 'track-morning');
        expect(body['reason'], 'misinformation');
        expect(body.containsKey('request_id'), isFalse);
        await tapKey(tester, LaunchKeys.reportDoneButton);
        await pumpUntilGone(tester, find.byKey(LaunchKeys.reportSheet));
      },
    );

    launchTest('search debounces, filters, shows empty state and clears', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await openLibrary(tester);
      final int initialCalls = h.backend.requestsTo('/v1/library').length;

      await tester.enterText(find.byKey(LaunchKeys.librarySearchInput), 'rain');
      await pumpFor(tester, const Duration(milliseconds: 650));
      expect(find.text('Neon Rain on the Overpass'), findsOneWidget);
      expect(find.text('Morning Sun'), findsNothing);
      expect(textOf(tester, LaunchKeys.libraryCount), '1 song found');
      expect(
        h.backend.requestsTo('/v1/library').length,
        greaterThan(initialCalls),
      );
      expect(
        h.backend.requestsTo('/v1/library').last.uri.queryParameters['q'],
        'rain',
      );

      await tester.enterText(find.byKey(LaunchKeys.librarySearchInput), 'zzz');
      await pumpFor(tester, const Duration(milliseconds: 700));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.libraryEmpty));
      expect(find.textContaining('No songs match'), findsOneWidget);
      expect(find.text('AI-GENERATED'), findsNothing);

      await tapKey(tester, LaunchKeys.librarySearchClear);
      await pumpFor(tester, const Duration(milliseconds: 600));
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
      );
      expect(find.text('Morning Sun'), findsOneWidget);
      expect(textOf(tester, LaunchKeys.libraryCount), '2 songs in rotation');
    });

    launchTest('load error shows retry and recovers', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..libraryFails = true;
      await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.libraryError));
      expect(find.textContaining("couldn't open the library"), findsOneWidget);
      expect(find.byKey(LaunchKeys.libraryRetryButton), findsOneWidget);

      backend.libraryFails = false;
      await tapKey(tester, LaunchKeys.libraryRetryButton);
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
      );
      expect(find.byKey(LaunchKeys.libraryError), findsNothing);
      expect(find.text('Morning Sun'), findsOneWidget);
    });

    launchTest(
      'row Request sends track_id and shows queue/ETA from the response',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(tester);
        await openLibrary(tester);

        await tapKey(tester, LaunchKeys.libraryRequest('track-morning'));
        await pumpUntilFound(
          tester,
          find.byKey(LaunchKeys.libraryRequestMessage('track-morning')),
        );
        expect(
          textOf(tester, LaunchKeys.libraryRequestMessage('track-morning')),
          'Requested · Next in line · about 12 seconds.',
        );
        final List<LaunchHttpRequest> requests = h.backend.requestsTo(
          '/v1/requests',
          method: 'POST',
        );
        expect(requests, hasLength(1));
        expect(requests.single.body, <String, dynamic>{
          'track_id': 'track-morning',
        });
        expect(
          requests.single.headers['Authorization'],
          'Bearer test-guest-token',
        );
        expect(requests.single.headers['Idempotency-Key'], isNotEmpty);
        expect(
          h.backend.requestsTo('/v1/session', method: 'POST'),
          hasLength(1),
        );
      },
    );

    launchTest('row Request maps TRACK_NOT_FOUND to user-facing copy', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..requestFails = true
        ..requestErrorStatus = 404
        ..requestErrorCode = 'TRACK_NOT_FOUND';
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await openLibrary(tester);
      await tapKey(tester, LaunchKeys.libraryRequest('track-morning'));
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryRequestError('track-morning')),
      );
      expect(
        textOf(tester, LaunchKeys.libraryRequestError('track-morning')),
        "This track isn't available right now.",
      );
      expect(find.textContaining('TRACK_NOT_FOUND'), findsNothing);
      expect(
        h.backend.requestsTo('/v1/requests', method: 'POST'),
        hasLength(1),
      );
    });

    launchTest('Liked and Recent shelves are local and clearly scoped', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(seconds: 6));
      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
      );
      await pumpFor(tester, const Duration(milliseconds: 250));

      await tapKey(tester, LaunchKeys.libraryFavourite('track-morning'));
      await pumpFor(tester, const Duration(milliseconds: 120));
      expect(
        h.container
            .read(localLibraryControllerProvider)
            .isFavourite('track-morning'),
        isTrue,
      );
      await tapKey(tester, LaunchKeys.libraryTabLiked);
      await pumpFor(tester, const Duration(milliseconds: 150));
      expect(
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
        findsOneWidget,
      );
      expect(
        textOf(tester, LaunchKeys.libraryLocalNote),
        contains('on this device only'),
      );

      await tapKey(tester, LaunchKeys.libraryTabRecent);
      await pumpFor(tester, const Duration(milliseconds: 150));
      expect(
        find.byKey(LaunchKeys.libraryTrack(h.state.trackId!)),
        findsOneWidget,
      );
      expect(
        textOf(tester, LaunchKeys.libraryLocalNote),
        contains('on this device only'),
      );
      expect(
        h.container.read(localLibraryControllerProvider).recent.first.id,
        h.state.trackId,
      );
    });

    launchTest('On Air saves without displaying a synthetic #0 serial', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.onAirFavouriteButton);
      await pumpFor(tester, const Duration(milliseconds: 200));
      final String savedId = h.state.trackId!;
      expect(
        h.container
            .read(localLibraryControllerProvider)
            .favourites
            .single
            .trackNo,
        isNull,
      );

      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.libraryView));
      await tapKey(tester, LaunchKeys.libraryTabLiked);
      await pumpFor(tester, const Duration(milliseconds: 200));
      expect(find.byKey(LaunchKeys.libraryTrack(savedId)), findsOneWidget);
      expect(find.text('#0'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(LaunchKeys.libraryTrack(savedId)),
          matching: find.textContaining('#'),
        ),
        findsNothing,
      );
    });

    launchTest('library_browse disabled hides the Library tab', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..libraryBrowse = false;
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 350));
      expect(find.byKey(LaunchKeys.tabLibrary), findsNothing);
      expect(find.byKey(LaunchKeys.tabRequest), findsOneWidget);
      expect(find.byKey(LaunchKeys.tabOnAir), findsOneWidget);
      expect(h.backend.requestsTo('/v1/library'), isEmpty);
    });

    launchTest('Library tab stays on On Air when library_browse returns', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.libraryView));

      h.backend.libraryBrowse = false;
      await h.container
          .read(launchFlagsControllerProvider.notifier)
          .refreshNow();
      await pumpFor(tester, const Duration(milliseconds: 250));
      expect(find.byKey(LaunchKeys.tabLibrary), findsNothing);
      expect(find.byKey(LaunchKeys.onAirView), findsOneWidget);

      h.backend.libraryBrowse = true;
      await h.container
          .read(launchFlagsControllerProvider.notifier)
          .refreshNow();
      await pumpFor(tester, const Duration(milliseconds: 250));
      expect(find.byKey(LaunchKeys.tabLibrary), findsOneWidget);
      expect(find.byKey(LaunchKeys.onAirView), findsOneWidget);
      expect(find.byKey(LaunchKeys.libraryView), findsNothing);
    });
  });

  launchTest('a stale queued poll cannot overwrite a newer request result', (
    WidgetTester tester,
  ) async {
    final FakeLaunchBackend backend = FakeLaunchBackend()
      ..requestResponse = requestResultJson(
        outcome: 'queued',
        requestId: 'req-old',
        queuePosition: 1,
        etaSeconds: 20,
        request: <String, dynamic>{
          'id': 'req-old',
          'status': 'queued',
          'prompt': 'old',
          'queue_position': 1,
          'eta_seconds': 20,
        },
      );
    final Completer<LaunchHttpResponse> oldPoll =
        Completer<LaunchHttpResponse>();
    backend.requestInterceptor = (LaunchHttpRequest request) async {
      if (request.method == 'GET' &&
          request.uri.path == '/v1/requests/req-old') {
        return oldPoll.future;
      }
      return null;
    };
    final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
    await _openRequest(tester, h);
    await _submitPrompt(tester, 'An older queued idea');
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));
    expect(
      textOf(tester, LaunchKeys.requestResultOutcome),
      'Your song is in the studio.',
    );

    await tester.pump(const Duration(seconds: 9));
    await pumpFor(tester, const Duration(milliseconds: 200));
    expect(backend.requestsTo('/v1/requests/req-old'), hasLength(1));

    backend.requestResponse = backend.defaultRequestResponse();
    await _submitPrompt(tester, 'A newer library idea');
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultTitle));
    expect(textOf(tester, LaunchKeys.requestResultOutcome), "You're next.");
    expect(textOf(tester, LaunchKeys.requestResultTitle), 'Morning Sun');

    oldPoll.complete(
      jsonResponse(
        200,
        requestResultJson(
          outcome: 'queued',
          requestId: 'req-old',
          queuePosition: 1,
          etaSeconds: 3,
          request: <String, dynamic>{
            'id': 'req-old',
            'status': 'scheduled',
            'prompt': 'old',
            'queue_position': 1,
            'eta_seconds': 3,
          },
        ),
      ),
    );
    await pumpFor(tester, const Duration(milliseconds: 350));
    expect(textOf(tester, LaunchKeys.requestResultOutcome), "You're next.");
    expect(textOf(tester, LaunchKeys.requestResultTitle), 'Morning Sun');
  });

  launchTest('editing a prompt after a retryable failure uses a new key', (
    WidgetTester tester,
  ) async {
    final FakeLaunchBackend backend = FakeLaunchBackend()..requestFails = true;
    final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
    await _openRequest(tester, h);
    await _submitPrompt(tester, 'Morning sunlight acoustic indie folk');
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestError));

    backend.requestFails = false;
    await tester.enterText(
      find.byKey(LaunchKeys.requestPromptInput),
      'A genuinely different quiet-hour idea',
    );
    await pumpFor(tester, const Duration(milliseconds: 150));
    await tapKey(tester, LaunchKeys.requestSubmitButton);
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultCard));

    final List<LaunchHttpRequest> attempts = backend.requestsTo(
      '/v1/requests',
      method: 'POST',
    );
    expect(attempts, hasLength(2));
    expect(attempts[0].body!['prompt'], isNot(attempts[1].body!['prompt']));
    expect(
      attempts[0].headers['Idempotency-Key'],
      isNot(attempts[1].headers['Idempotency-Key']),
    );
  });

  launchTest('candidate retry reuses the key bound to its track id', (
    WidgetTester tester,
  ) async {
    final FakeLaunchBackend backend = FakeLaunchBackend()
      ..requestResponse = requestResultJson(
        outcome: 'no_match',
        similarTracks: <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'candidate-retry',
            'title': 'Closest Light',
            'caption': 'A gentle near match.',
            'duration_sec': 120.0,
            'audio_path': '/tracks/candidate-retry.m4a',
            'is_ai_generated': true,
          },
        ],
      );
    final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
    await _openRequest(tester, h);
    await _submitPrompt(tester, 'An impossible idea');
    await pumpUntilFound(
      tester,
      find.byKey(LaunchKeys.requestSimilarButton('candidate-retry')),
    );

    backend.requestFails = true;
    await tapKey(tester, LaunchKeys.requestSimilarButton('candidate-retry'));
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestError));
    backend
      ..requestFails = false
      ..requestResponse = backend.defaultRequestResponse();
    await pumpFor(tester, const Duration(milliseconds: 200));
    await tapKey(tester, LaunchKeys.requestSimilarButton('candidate-retry'));
    await pumpUntilFound(tester, find.byKey(LaunchKeys.requestResultTitle));

    final List<LaunchHttpRequest> requests = backend.requestsTo(
      '/v1/requests',
      method: 'POST',
    );
    expect(requests, hasLength(3));
    expect(requests[1].body, <String, dynamic>{'track_id': 'candidate-retry'});
    expect(requests[2].body, <String, dynamic>{'track_id': 'candidate-retry'});
    expect(
      requests[1].headers['Idempotency-Key'],
      requests[2].headers['Idempotency-Key'],
    );
  });
}
