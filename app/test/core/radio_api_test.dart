import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/session/uuid_v4.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

class RecordedRequest {
  RecordedRequest(this.options, this.body);

  final RequestOptions options;
  final String body;

  String? header(String name) {
    for (final entry in options.headers.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) {
        return entry.value?.toString();
      }
    }
    return null;
  }

  Map<String, dynamic>? get jsonBody =>
      body.isEmpty ? null : jsonDecode(body) as Map<String, dynamic>;
}

class RecordingAdapter implements HttpClientAdapter {
  RecordingAdapter(this.respond);

  Future<ResponseBody> Function(RequestOptions options) respond;
  final List<RecordedRequest> requests = <RecordedRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    var body = '';
    if (requestStream != null) {
      final bytes = <int>[];
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
      body = utf8.decode(bytes);
    }
    requests.add(RecordedRequest(options, body));
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonBody(Object? body, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
    },
  );
}

ResponseBody textBody(String body, {int status = 200}) {
  return ResponseBody.fromString(
    body,
    status,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['text/plain; charset=utf-8'],
    },
  );
}

({RadioApi api, RecordingAdapter adapter, Dio dio}) makeApi(
  Future<ResponseBody> Function(RequestOptions options) respond,
) {
  final adapter = RecordingAdapter(respond);
  final dio = Dio(BaseOptions(validateStatus: (status) => status != null));
  dio.httpClientAdapter = adapter;
  final api = RadioApi(
    controlBaseUri: Uri.parse('http://control.test:3300'),
    sessionId: 'session-abc',
    roomSlug: 'main',
    dio: dio,
  );
  return (api: api, adapter: adapter, dio: dio);
}

void main() {
  test(
    'getState sends X-Client-Session-Id and parses RoomSnapshotDto',
    () async {
      final holder = makeApi(
        (options) async => jsonBody(snapshotJson(version: 3)),
      );
      addTearDown(holder.dio.close);

      final snapshot = await holder.api.getState();

      expect(snapshot.version, 3);
      expect(snapshot.currentTrack!.trackNo, 104);
      expect(holder.adapter.requests, hasLength(1));
      final request = holder.adapter.requests.single;
      expect(request.options.method, 'GET');
      expect(
        request.options.uri.toString(),
        'http://control.test:3300/api/v1/rooms/main/state',
      );
      expect(request.header('X-Client-Session-Id'), 'session-abc');
    },
  );

  test(
    'submitSongRequest sends Idempotency-Key and omits empty optional fields',
    () async {
      final holder = makeApi(
        (options) async => jsonBody(createQueuedResponseJson()),
      );
      addTearDown(holder.dio.close);

      final response = await holder.api.submitSongRequest(
        prompt: '雨夜城市民谣',
        lyrics: '   ',
        vocalStyle: null,
        language: 'zh',
        targetDurationSec: 60,
        waitPolicy: WaitPolicy.oldFirst,
      );

      expect(response.outcome, CreateSongRequestOutcome.queued);
      final request = holder.adapter.requests.single;
      expect(request.options.method, 'POST');
      expect(request.options.uri.path, '/api/v1/rooms/main/requests');
      expect(request.header('X-Client-Session-Id'), 'session-abc');
      final key = request.header('Idempotency-Key');
      expect(key, isNotNull);
      expect(isValidUuidV4(key!), isTrue);
      expect(request.header('Content-Type'), contains('application/json'));
      expect(request.jsonBody, <String, dynamic>{
        'prompt': '雨夜城市民谣',
        'language': 'zh',
        'target_duration_sec': 60,
        'wait_policy': 'old_first',
      });
    },
  );

  test(
    'explicit idempotency key is sent verbatim and concurrent duplicate submissions share one HTTP call',
    () async {
      final gate = Completer<void>();
      final holder = makeApi((options) async {
        await gate.future;
        return jsonBody(createQueuedResponseJson());
      });
      addTearDown(holder.dio.close);

      final first = holder.api.submitSongRequest(
        prompt: '同一个意图',
        idempotencyKey: 'fixed-key-1',
      );
      final second = holder.api.submitSongRequest(
        prompt: '同一个意图',
        idempotencyKey: 'fixed-key-1',
      );

      // Let both calls reach the adapter before releasing it.
      for (var i = 0; i < 20 && holder.adapter.requests.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(holder.adapter.requests, hasLength(1));
      expect(
        holder.adapter.requests.single.header('Idempotency-Key'),
        'fixed-key-1',
      );
      gate.complete();
      final results = await Future.wait(<Future<CreateSongRequestResponse>>[
        first,
        second,
      ]);
      expect(results[0].request!.id, 'req-1');
      expect(results[1].request!.id, 'req-1');
      expect(holder.adapter.requests, hasLength(1));
    },
  );

  test('covers every REST endpoint method, path and body', () async {
    final holder = makeApi((options) async {
      final path = options.uri.path;
      if (path.endsWith('/wait-policy')) {
        return jsonBody(<String, dynamic>{
          'request': requestJson(waitPolicy: 'old_first'),
          'fallback_track': trackJson(id: 'fallback-track'),
        });
      }
      if (path.endsWith('/requests/req-1')) {
        return jsonBody(<String, dynamic>{'ok': true});
      }
      if (path.endsWith('/tracks')) {
        return jsonBody(<String, dynamic>{
          'items': <Object>[trackJson()],
          'total': 1,
        });
      }
      if (path.endsWith('/play-cached')) {
        return jsonBody(<String, dynamic>{
          'track': trackJson(),
          'inserted_as': 'next',
        });
      }
      if (path.endsWith('/regenerate')) {
        return jsonBody(createQueuedResponseJson());
      }
      if (path.endsWith('/pin')) return jsonBody(trackJson(isPinned: true));
      if (path.endsWith('/playback/skip')) {
        return jsonBody(snapshotJson(version: 2));
      }
      if (path.endsWith('/playback/pause')) {
        return jsonBody(snapshotJson(version: 3, playbackState: 'paused'));
      }
      if (path.endsWith('/playback/resume')) {
        return jsonBody(snapshotJson(version: 4));
      }
      if (path.endsWith('/mic/acquire')) {
        return jsonBody(<String, dynamic>{
          'mic_lease_token': 'lease-token',
          'expires_at': '2026-12-16T00:01:30.000Z',
          'room_id': 'room-1',
        });
      }
      if (path.endsWith('/mic/release')) {
        return jsonBody(<String, dynamic>{'ok': true});
      }
      return jsonBody(snapshotJson());
    });
    addTearDown(holder.dio.close);

    final wait = await holder.api.setWaitPolicy(
      'req-1',
      WaitPolicy.oldFirst,
      fallbackTrackId: 'fallback-track',
    );
    expect(wait.request!.waitPolicy, WaitPolicy.oldFirst);
    expect(wait.fallbackTrack!.id, 'fallback-track');

    final cancel = await holder.api.cancelRequest('req-1');
    expect(cancel.ok, isTrue);

    final tracks = await holder.api.listTracks(
      query: '  雨夜  ',
      audioStatus: TrackAudioStatus.available,
      pinned: true,
      limit: 30,
      offset: 30,
    );
    expect(tracks.total, 1);
    expect(tracks.items.single.trackNo, 104);

    final cached = await holder.api.playCached('fallback-track');
    expect(cached.insertedAs, PlayCachedInsertedAs.next);

    final regenerated = await holder.api.regenerateTrack('track-1');
    expect(regenerated.outcome, CreateSongRequestOutcome.queued);

    final pinned = await holder.api.setTrackPinned('track-1', true);
    expect(pinned.isPinned, isTrue);

    expect((await holder.api.skip()).version, 2);
    expect((await holder.api.pause()).playbackState, PlaybackState.paused);
    expect((await holder.api.resume()).version, 4);

    final lease = await holder.api.acquireMic();
    expect(lease.micLeaseToken, 'lease-token');
    expect(lease.expiresAt, DateTime.utc(2026, 12, 16, 0, 1, 30));
    expect((await holder.api.releaseMic()).ok, isTrue);

    // Aliases delegate to the same implementations.
    expect((await holder.api.acquireMicLease()).micLeaseToken, 'lease-token');
    expect((await holder.api.releaseMicLease()).ok, isTrue);

    final requests = holder.adapter.requests;
    expect(
      requests
          .map(
            (request) =>
                '${request.options.method} ${request.options.uri.path}',
          )
          .toList(),
      <String>[
        'PATCH /api/v1/rooms/main/requests/req-1/wait-policy',
        'DELETE /api/v1/rooms/main/requests/req-1',
        'GET /api/v1/rooms/main/tracks',
        'POST /api/v1/rooms/main/play-cached',
        'POST /api/v1/rooms/main/tracks/track-1/regenerate',
        'PATCH /api/v1/rooms/main/tracks/track-1/pin',
        'POST /api/v1/rooms/main/playback/skip',
        'POST /api/v1/rooms/main/playback/pause',
        'POST /api/v1/rooms/main/playback/resume',
        'POST /api/v1/rooms/main/mic/acquire',
        'POST /api/v1/rooms/main/mic/release',
        'POST /api/v1/rooms/main/mic/acquire',
        'POST /api/v1/rooms/main/mic/release',
      ],
    );
    for (final request in requests) {
      expect(request.header('X-Client-Session-Id'), 'session-abc');
    }

    expect(requests[0].jsonBody, <String, dynamic>{
      'wait_policy': 'old_first',
      'fallback_track_id': 'fallback-track',
    });
    expect(requests[2].options.uri.queryParameters, <String, String>{
      'q': '雨夜',
      'audio_status': 'available',
      'pinned': 'true',
      'limit': '30',
      'offset': '30',
    });
    expect(requests[3].jsonBody, <String, dynamic>{
      'track_id': 'fallback-track',
    });
    expect(requests[5].jsonBody, <String, dynamic>{'is_pinned': true});
  });

  test('listTracks validates paging arguments', () {
    final holder = makeApi((options) async => jsonBody(snapshotJson()));
    addTearDown(holder.dio.close);
    expect(() => holder.api.listTracks(limit: 0), throwsArgumentError);
    expect(() => holder.api.listTracks(limit: 101), throwsArgumentError);
    expect(() => holder.api.listTracks(offset: -1), throwsArgumentError);
    expect(
      () => holder.api.listTracks(audioStatus: TrackAudioStatus.pending),
      throwsArgumentError,
    );
  });

  group('error mapping', () {
    test('maps known business codes to fixed Chinese messages', () {
      expect(
        radioErrorMessageForCode('SESSION_ACTIVE_REQUEST_LIMIT'),
        '你已有一首正在生成。',
      );
      expect(radioErrorMessageForCode('MIC_OCCUPIED'), '另一个听众正在连麦');
      expect(radioErrorMessageForCode('SKIP_COOLDOWN'), '操作太频繁，请稍后再试。');
      expect(
        radioErrorMessageForCode('STORAGE_HARD_CAP_REACHED'),
        '曲库暂满，先听一会儿已有的歌。',
      );
      expect(radioErrorMessageForCode('REQUEST_NOT_CANCELLABLE'), '这首已经开始成形了。');
      expect(
        radioErrorMessageForCode('CACHED_TRACK_NOT_FOUND'),
        isNot(kRadioUnknownErrorMessage),
      );
      expect(radioErrorMessageForCode('WHATEVER'), kRadioUnknownErrorMessage);
      expect(radioErrorMessageForCode(null), kRadioUnknownErrorMessage);
    });

    test(
      '409 problem details become RadioApiException with code and status',
      () async {
        final holder = makeApi((options) async {
          return jsonBody(<String, dynamic>{
            'type': 'urn:ai-radio:problem:SKIP_COOLDOWN',
            'title': 'Conflict',
            'status': 409,
            'detail': 'Skip track is cooling down',
            'code': 'SKIP_COOLDOWN',
          }, status: 409);
        });
        addTearDown(holder.dio.close);

        Object? caught;
        try {
          await holder.api.skip();
        } catch (error) {
          caught = error;
        }
        expect(caught, isA<RadioApiException>());
        final exception = caught! as RadioApiException;
        expect(exception.status, 409);
        expect(exception.code, 'SKIP_COOLDOWN');
        expect(exception.userMessage, '操作太频繁，请稍后再试。');
        expect(exception.detail, 'Skip track is cooling down');
        expect(exception.isKnownCode, isTrue);
      },
    );

    test('unknown server error uses generic user message', () async {
      final holder = makeApi((options) async {
        return jsonBody(<String, dynamic>{
          'type': 'urn:ai-radio:problem:500',
          'title': 'Internal Server Error',
          'status': 500,
          'detail': 'stack trace secret',
        }, status: 500);
      });
      addTearDown(holder.dio.close);

      await expectLater(
        holder.api.getState(),
        throwsA(
          isA<RadioApiException>()
              .having((error) => error.status, 'status', 500)
              .having((error) => error.code, 'code', isNull)
              .having(
                (error) => error.userMessage,
                'userMessage',
                kRadioUnknownErrorMessage,
              ),
        ),
      );
    });

    test('timeouts use the generic message and have no status', () async {
      final holder = makeApi((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
          message: 'timed out',
        );
      });
      addTearDown(holder.dio.close);

      await expectLater(
        holder.api.getState(),
        throwsA(
          isA<RadioApiException>()
              .having((error) => error.status, 'status', isNull)
              .having((error) => error.code, 'code', isNull)
              .having(
                (error) => error.userMessage,
                'userMessage',
                kRadioUnknownErrorMessage,
              )
              .having(
                (error) => error.isNetworkFailure,
                'isNetworkFailure',
                isTrue,
              ),
        ),
      );
    });

    test(
      'non-JSON and invalid-shape bodies become RadioApiException, not FormatException',
      () async {
        final invalidJson = makeApi(
          (options) async => textBody('not json at all'),
        );
        addTearDown(invalidJson.dio.close);
        await expectLater(
          invalidJson.api.getState(),
          throwsA(
            isA<RadioApiException>().having(
              (error) => error.userMessage,
              'userMessage',
              kRadioUnknownErrorMessage,
            ),
          ),
        );

        final wrongShape = makeApi(
          (options) async => jsonBody(<String, dynamic>{'unexpected': true}),
        );
        addTearDown(wrongShape.dio.close);
        await expectLater(
          wrongShape.api.getState(),
          throwsA(
            isA<RadioApiException>().having(
              (error) => error.userMessage,
              'userMessage',
              kRadioUnknownErrorMessage,
            ),
          ),
        );
      },
    );
  });

  test('default RadioApi Dio carries connect/send/receive timeouts', () {
    final api = RadioApi(
      controlBaseUri: Uri.parse('http://localhost:3300'),
      sessionId: 'session-abc',
    );
    addTearDown(api.close);
    expect(api.dio.options.connectTimeout, radioConnectTimeout);
    expect(api.dio.options.sendTimeout, radioSendTimeout);
    expect(api.dio.options.receiveTimeout, radioReceiveTimeout);
    expect(radioConnectTimeout, isNotNull);
  });
}
