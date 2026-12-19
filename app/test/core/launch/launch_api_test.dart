import 'dart:async';

import 'package:ai_radio/src/core/launch/launch_api.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_fixtures.dart';

LaunchApi apiWith(
  FakeLaunchTransport transport, {
  Duration nowTimeout = const Duration(milliseconds: 500),
}) {
  return LaunchApi(
    transport: transport,
    apiOrigin: Uri.parse('http://127.0.0.1:3300'),
    nowTimeout: nowTimeout,
  );
}

void main() {
  group('Station now', () {
    test('fetches and parses the virtual timeline snapshot', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => jsonResponse(200, nowJson()),
      );
      final LaunchApi api = apiWith(transport);
      final StationNow now = await api.fetchNow();
      expect(transport.requests.single.method, 'GET');
      expect(transport.requests.single.uri.path, '/v1/station/now');
      expect(
        transport.requests.single.headers.containsKey('Authorization'),
        isFalse,
      );
      expect(now.schemaVersion, 1);
      expect(now.serverTimeMs, 1766113902000);
      expect(now.scheduleVersion, 42);
      expect(now.track.id, '11111111-1111-4111-8111-111111111111');
      expect(now.track.trackNo, 231);
      expect(now.track.title, 'Neon Rain on the Overpass');
      expect(now.track.durationSec, 200.0);
      expect(now.track.isAiGenerated, isTrue);
      expect(now.track.audioPath, endsWith('.m4a'));
      expect(now.offsetSec, 50.0);
      expect(now.startedAtMs, 1766113902000 - 50000);
      expect(now.endsAtMs, 1766113902000 + 150000);
      expect(now.nextTrack?.title, 'Paper Lanterns');
      expect(now.nextTrackId, '22222222-2222-4222-8222-222222222222');
    });

    test(
      'rejects wrong schema or missing track fields at the boundary',
      () async {
        final FakeLaunchTransport badSchema = FakeLaunchTransport(
          (LaunchHttpRequest request) async =>
              jsonResponse(200, nowJson()..['schema_version'] = 2),
        );
        await expectLater(apiWith(badSchema).fetchNow(), throwsFormatException);

        final Map<String, dynamic> missingTrack = nowJson();
        (missingTrack['track'] as Map<String, dynamic>).remove('audio_path');
        final FakeLaunchTransport badTrack = FakeLaunchTransport(
          (LaunchHttpRequest request) async => jsonResponse(200, missingTrack),
        );
        await expectLater(apiWith(badTrack).fetchNow(), throwsFormatException);
      },
    );

    test('maps ProblemDetails for playback-disabled responses', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(503, <String, dynamic>{
              'type': 'urn:ai-radio:problem:playback-disabled',
              'title': 'Playback disabled',
              'status': 503,
              'detail': 'Radio playback is disabled by feature flag.',
              'instance': '/v1/station/now',
              'code': 'PLAYBACK_DISABLED',
            }),
      );
      try {
        await apiWith(transport).fetchNow();
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.statusCode, 503);
        expect(error.code, 'PLAYBACK_DISABLED');
        expect(error.isPlaybackDisabled, isTrue);
        expect(
          error.problem.detail,
          'Radio playback is disabled by feature flag.',
        );
      }
    });
  });

  group('Library', () {
    test('sends q/limit/offset and parses tracks', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, libraryJson(total: 12)),
      );
      final LaunchApi api = apiWith(transport);
      final LibraryPage page = await api.fetchLibrary(
        query: ' rainy ',
        limit: 10,
        offset: 20,
      );
      final LaunchHttpRequest request = transport.requests.single;
      expect(request.uri.path, '/v1/library');
      expect(request.uri.queryParameters['q'], 'rainy');
      expect(request.uri.queryParameters['limit'], '10');
      expect(request.uri.queryParameters['offset'], '20');
      expect(page.total, 12);
      expect(page.items.single.title, 'Neon Rain on the Overpass');
      expect(page.items.single.tags, <String>['synth', 'rain', 'night']);
      expect(page.items.single.language, 'english');
      expect(page.items.single.vocalStyle, 'female vocal');
      expect(page.items.single.isAiGenerated, isTrue);
      expect(page.items.single.duration.inMilliseconds, 200000);
    });

    test('omits an empty search query', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, libraryJson(items: <Map<String, dynamic>>[])),
      );
      await apiWith(transport).fetchLibrary(query: '   ');
      expect(
        transport.requests.single.uri.queryParameters.containsKey('q'),
        isFalse,
      );
    });

    test('feature-disabled 403 carries the code', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(403, <String, dynamic>{
              'type': 'about:blank',
              'title': 'Forbidden',
              'status': 403,
              'detail': 'Library browsing is disabled.',
              'instance': '/v1/library',
              'code': 'FEATURE_DISABLED',
            }),
      );
      try {
        await apiWith(transport).fetchLibrary();
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.isFeatureDisabled, isTrue);
        expect(error.code, 'FEATURE_DISABLED');
        expect(error.statusCode, 403);
      }
    });

    test('rejects malformed library payloads', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, <String, dynamic>{
              'items': <dynamic>[
                <String, dynamic>{'id': 'x'},
              ],
              'total': 1,
            }),
      );
      await expectLater(
        apiWith(transport).fetchLibrary(),
        throwsFormatException,
      );
    });
  });

  group('Guest session endpoint', () {
    test('issues a token with an app JSON body and no web header', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, <String, dynamic>{
              'schema_version': 1,
              'guest_token': 'tok-abc',
              'token_id': 'tid-1',
              'expires_at': '2027-01-17T12:00:00.000Z',
            }),
      );
      final SessionIssue issue = await apiWith(transport).issueSession();
      final LaunchHttpRequest request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/v1/session');
      expect(request.headers.containsKey('X-Radio-Client'), isFalse);
      expect(issue.guestToken, 'tok-abc');
      expect(issue.tokenId, 'tid-1');
      expect(
        issue.expiresAtMs,
        DateTime.utc(2027, 1, 17, 12).millisecondsSinceEpoch,
      );
    });

    test('rejects an invalid session response', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, <String, dynamic>{
              'guest_token': '',
              'token_id': 'tid',
              'expires_at': '2027-01-17T12:00:00.000Z',
            }),
      );
      await expectLater(
        apiWith(transport).issueSession(),
        throwsFormatException,
      );
    });
  });

  group('Song requests', () {
    test(
      'submit sends bearer token, idempotency key and optional fields',
      () async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async => jsonResponse(
            200,
            requestResultJson(
              outcome: 'library_match',
              track: <String, dynamic>{
                'id': '11111111-1111-4111-8111-111111111111',
                'title': 'Morning Sun',
                'caption': 'Warm acoustic folk.',
                'duration_sec': 180.0,
                'audio_path': '/tracks/morning.m4a',
                'is_ai_generated': true,
              },
              etaSeconds: 12,
              scheduledStartAtMs: 1766114000000,
            ),
          ),
        );
        final LaunchApi api = apiWith(transport);
        final SongRequestResult result = await api.submitRequest(
          prompt: 'Morning sunlight acoustic indie folk',
          idempotencyKey: 'idem-1',
          bearerToken: 'guest-token-1',
          vocalStyle: 'female',
          language: 'english',
          targetDurationSec: 180,
          waitPolicy: 'queue',
        );
        final LaunchHttpRequest request = transport.requests.single;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/requests');
        expect(request.headers['Authorization'], 'Bearer guest-token-1');
        expect(request.headers['Idempotency-Key'], 'idem-1');
        expect(request.body, <String, dynamic>{
          'prompt': 'Morning sunlight acoustic indie folk',
          'vocal_style': 'female',
          'language': 'english',
          'target_duration_sec': 180,
          'wait_policy': 'queue',
        });
        expect(result.outcome, SongRequestOutcome.libraryMatch);
        expect(result.degraded, isFalse);
        expect(result.disabledReason, isNull);
        expect(result.track?.title, 'Morning Sun');
        expect(result.effectiveEtaSeconds, 12);
        expect(result.scheduledStartAtMs, 1766114000000);
        expect(result.isSuccessOutcome, isTrue);
      },
    );

    test(
      'parses a queued result with request queue position and ETA',
      () async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async => jsonResponse(
            200,
            requestResultJson(
              outcome: 'queued',
              queuePosition: 2,
              etaSeconds: 45,
              request: <String, dynamic>{
                'id': 'req-1',
                'status': 'queued',
                'prompt': 'a new song',
                'queue_position': 2,
                'eta_seconds': 45,
              },
              message: 'Your song is queued for live generation.',
            ),
          ),
        );
        final SongRequestResult result = await apiWith(transport).submitRequest(
          prompt: 'a new song',
          idempotencyKey: 'idem-2',
          bearerToken: 't',
        );
        expect(result.outcome, SongRequestOutcome.queued);
        expect(result.effectiveQueuePosition, 2);
        expect(result.effectiveEtaSeconds, 45);
        expect(result.request?.status, 'queued');
        expect(result.message, contains('queued'));
      },
    );

    test('parses a degraded library match and explicit no_match', () async {
      final FakeLaunchTransport matchTransport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => jsonResponse(
          200,
          requestResultJson(
            outcome: 'library_match',
            degraded: true,
            disabledReason: 'WORKER_OFFLINE',
            track: <String, dynamic>{
              'id': 'fallback-id',
              'title': 'Library Pick',
              'caption': '',
              'duration_sec': 120.0,
              'audio_path': '/tracks/pick.m4a',
              'is_ai_generated': true,
            },
            message: 'Playing the closest library match.',
          ),
        ),
      );
      final SongRequestResult matched = await apiWith(matchTransport)
          .submitRequest(
            prompt: 'anything',
            idempotencyKey: 'idem-3',
            bearerToken: 't',
          );
      expect(matched.outcome, SongRequestOutcome.libraryMatch);
      expect(matched.degraded, isTrue);
      expect(matched.disabledReason, 'WORKER_OFFLINE');
      expect(matched.track?.title, 'Library Pick');

      final FakeLaunchTransport noMatchTransport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => jsonResponse(
          200,
          requestResultJson(
            outcome: 'no_match',
            degraded: true,
            disabledReason: 'WORKER_OFFLINE',
            message: 'No matching track was found.',
          ),
        ),
      );
      final SongRequestResult noMatch = await apiWith(noMatchTransport)
          .submitRequest(
            prompt: 'anything',
            idempotencyKey: 'idem-4',
            bearerToken: 't',
          );
      expect(noMatch.outcome, SongRequestOutcome.noMatch);
      expect(noMatch.isSuccessOutcome, isFalse);
      expect(noMatch.degraded, isTrue);
      expect(noMatch.disabledReason, 'WORKER_OFFLINE');
      expect(noMatch.track, isNull);
    });

    test('fetchRequest hits the request id with the bearer token', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => jsonResponse(
          200,
          requestResultJson(
            outcome: 'queued',
            requestId: 'req-42',
            request: <String, dynamic>{
              'id': 'req-42',
              'status': 'generating',
              'prompt': 'x',
              'queue_position': 1,
              'eta_seconds': 20,
            },
          ),
        ),
      );
      final SongRequestResult result = await apiWith(
        transport,
      ).fetchRequest('req-42', bearerToken: 'guest-token');
      expect(transport.requests.single.method, 'GET');
      expect(transport.requests.single.uri.path, '/v1/requests/req-42');
      expect(
        transport.requests.single.headers['Authorization'],
        'Bearer guest-token',
      );
      expect(result.request?.status, 'generating');
    });

    test('maps validation, auth and rate-limit problems', () async {
      Future<void> expectProblem(
        int status,
        String code,
        void Function(LaunchApiException) check,
      ) async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async =>
              jsonResponse(status, <String, dynamic>{
                'type': 'urn:ai-radio:problem:$code',
                'title': 'Error',
                'status': status,
                'detail': 'detail-$code',
                'instance': request.uri.path,
                'code': code,
              }),
        );
        try {
          await apiWith(
            transport,
          ).submitRequest(prompt: 'p', idempotencyKey: 'i', bearerToken: 't');
          fail('expected LaunchApiException');
        } on LaunchApiException catch (error) {
          check(error);
        }
      }

      await expectProblem(401, 'GUEST_TOKEN_REQUIRED', (LaunchApiException e) {
        expect(e.isUnauthorized, isTrue);
        expect(e.code, 'GUEST_TOKEN_REQUIRED');
      });
      await expectProblem(422, 'CONTENT_FILTERED', (LaunchApiException e) {
        expect(e.statusCode, 422);
        expect(e.code, 'CONTENT_FILTERED');
        expect(e.problem.detail, 'detail-CONTENT_FILTERED');
      });
      await expectProblem(429, 'IP_RATE_LIMITED', (LaunchApiException e) {
        expect(e.isRateLimited, isTrue);
        expect(e.code, 'IP_RATE_LIMITED');
      });
      await expectProblem(403, 'FEATURE_DISABLED', (LaunchApiException e) {
        expect(e.isFeatureDisabled, isTrue);
      });
    });

    test('unknown outcomes and malformed payloads fail explicitly', () async {
      final FakeLaunchTransport unknownOutcome = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(200, requestResultJson(outcome: 'teleported')),
      );
      await expectLater(
        apiWith(
          unknownOutcome,
        ).submitRequest(prompt: 'p', idempotencyKey: 'i', bearerToken: 't'),
        throwsFormatException,
      );

      final FakeLaunchTransport malformed = FakeLaunchTransport(
        (LaunchHttpRequest request) async => const LaunchHttpResponse(
          statusCode: 200,
          json: null,
          body: '<html>not json</html>',
        ),
      );
      try {
        await apiWith(
          malformed,
        ).submitRequest(prompt: 'p', idempotencyKey: 'i', bearerToken: 't');
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.code, 'MALFORMED_RESPONSE');
        expect(error.statusCode, 200);
      }
    });

    test(
      'submitTrackRequest sends only track_id with auth and idempotency',
      () async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async => jsonResponse(
            200,
            requestResultJson(
              outcome: 'library_match',
              queuePosition: 2,
              etaSeconds: 40,
              track: <String, dynamic>{
                'id': '11111111-1111-4111-8111-111111111111',
                'title': 'Morning Sun',
                'caption': 'Warm acoustic folk.',
                'duration_sec': 180.0,
                'audio_path': '/tracks/morning.m4a',
                'is_ai_generated': true,
              },
            ),
          ),
        );
        final SongRequestResult result = await apiWith(transport)
            .submitTrackRequest(
              trackId: '11111111-1111-4111-8111-111111111111',
              idempotencyKey: 'idem-track-1',
              bearerToken: 'guest-token',
            );
        final LaunchHttpRequest request = transport.requests.single;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/requests');
        expect(request.headers['Authorization'], 'Bearer guest-token');
        expect(request.headers['Idempotency-Key'], 'idem-track-1');
        expect(request.body, <String, dynamic>{
          'track_id': '11111111-1111-4111-8111-111111111111',
        });
        expect(result.outcome, SongRequestOutcome.libraryMatch);
        expect(result.effectiveQueuePosition, 2);
        expect(result.effectiveEtaSeconds, 40);
      },
    );

    test('parses similar_tracks on a no_match result', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => jsonResponse(
          200,
          requestResultJson(
            outcome: 'no_match',
            similarTracks: <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'track-near-1',
                'title': 'Closest Light',
                'caption': 'A gentle match.',
                'duration_sec': 120.0,
                'audio_path': '/tracks/near-1.m4a',
                'is_ai_generated': true,
              },
              <String, dynamic>{
                'id': 'track-near-2',
                'title': 'Almost Rain',
                'caption': 'Another close match.',
                'duration_sec': 130.0,
                'audio_path': '/tracks/near-2.m4a',
                'is_ai_generated': true,
              },
            ],
          ),
        ),
      );
      final SongRequestResult result = await apiWith(transport).submitRequest(
        prompt: 'an odd idea',
        idempotencyKey: 'idem-similar',
        bearerToken: 't',
      );
      expect(result.outcome, SongRequestOutcome.noMatch);
      expect(result.similarTracks, hasLength(2));
      expect(result.similarTracks.first.id, 'track-near-1');
      expect(result.similarTracks.last.title, 'Almost Rain');
    });

    test(
      'fetchTrack reads GET /v1/tracks/:id and parses the library item',
      () async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async =>
              jsonResponse(200, <String, dynamic>{
                'schema_version': 1,
                'track': libraryItemJson(id: 'track-9', title: 'Late Signal'),
              }),
        );
        final LibraryTrack track = await apiWith(
          transport,
        ).fetchTrack('track-9');
        expect(transport.requests.single.method, 'GET');
        expect(transport.requests.single.uri.path, '/v1/tracks/track-9');
        expect(track.id, 'track-9');
        expect(track.title, 'Late Signal');
        expect(track.tags, contains('synth'));
      },
    );
  });

  group('Report', () {
    test('submits reason, track id, details and optional bearer', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(201, <String, dynamic>{
              'id': 'rep-1',
              'status': 'received',
              'created_at': '2026-12-18T12:00:00.000Z',
            }),
      );
      final ReportResult result = await apiWith(transport).submitReport(
        trackId: 'track-1',
        reason: 'copyright',
        details: '  matches another song  ',
        bearerToken: 'guest-token',
      );
      final LaunchHttpRequest request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/v1/report');
      expect(request.headers['Authorization'], 'Bearer guest-token');
      expect(request.body, <String, dynamic>{
        'track_id': 'track-1',
        'reason': 'copyright',
        'details': 'matches another song',
      });
      expect(result.id, 'rep-1');
      expect(result.status, 'received');
      expect(
        result.createdAtMs,
        DateTime.utc(2026, 12, 18, 12).millisecondsSinceEpoch,
      );
    });

    test(
      'report works without a bearer token and omits empty details',
      () async {
        final FakeLaunchTransport transport = FakeLaunchTransport(
          (LaunchHttpRequest request) async =>
              jsonResponse(201, <String, dynamic>{
                'id': 'rep-2',
                'status': 'received',
                'created_at': 1766113902000,
              }),
        );
        final ReportResult result = await apiWith(
          transport,
        ).submitReport(requestId: 'req-1', reason: 'other', details: '   ');
        final LaunchHttpRequest request = transport.requests.single;
        expect(request.headers.containsKey('Authorization'), isFalse);
        expect(request.body, <String, dynamic>{
          'request_id': 'req-1',
          'reason': 'other',
        });
        expect(result.id, 'rep-2');
      },
    );

    test('maps report rate limit and validation errors', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async =>
            jsonResponse(429, <String, dynamic>{
              'type': 'about:blank',
              'title': 'Too many requests',
              'status': 429,
              'detail': 'Daily report limit reached.',
              'instance': '/v1/report',
              'code': 'IP_RATE_LIMITED',
            }),
      );
      try {
        await apiWith(transport).submitReport(trackId: 't', reason: 'other');
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.isRateLimited, isTrue);
        expect(error.statusCode, 429);
        expect(error.problem.detail, 'Daily report limit reached.');
      }
    });
  });

  group('Transport failures', () {
    test('thrown transport errors become network exceptions', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => throw StateError('socket closed'),
      );
      try {
        await apiWith(transport).fetchNow();
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.isNetwork, isTrue);
        expect(error.code, 'NETWORK_ERROR');
      }
    });

    test('now requests time out with a network exception', () async {
      final Completer<LaunchHttpResponse> never =
          Completer<LaunchHttpResponse>();
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) => never.future,
      );
      final LaunchApi api = apiWith(
        transport,
        nowTimeout: const Duration(milliseconds: 30),
      );
      await expectLater(
        api.fetchNow(),
        throwsA(
          isA<LaunchApiException>().having(
            (LaunchApiException e) => e.isNetwork,
            'isNetwork',
            isTrue,
          ),
        ),
      );
    });

    test('non-JSON error responses still produce a typed exception', () async {
      final FakeLaunchTransport transport = FakeLaunchTransport(
        (LaunchHttpRequest request) async => const LaunchHttpResponse(
          statusCode: 502,
          body: '<html>Bad Gateway</html>',
        ),
      );
      try {
        await apiWith(transport).fetchConfigJson();
        fail('expected LaunchApiException');
      } on LaunchApiException catch (error) {
        expect(error.statusCode, 502);
        expect(error.code, isNull);
        expect(error.problem.message, 'Request failed');
      }
    });
  });
}
