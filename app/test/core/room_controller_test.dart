import 'dart:async';
import 'dart:convert';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/realtime/realtime.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'support/fake_radio_api.dart';
import 'support/fake_room_socket.dart';

class _TestClock {
  DateTime now = DateTime.utc(2026, 12, 16);
}

class _Harness {
  _Harness({
    required this.container,
    required this.api,
    required this.channels,
    required this.log,
    required this.states,
    required this.clock,
  });

  final ProviderContainer container;
  final FakeRadioApi api;
  final List<FakeRoomSocketChannel> channels;
  final List<String> log;
  final List<RoomState> states;
  final _TestClock clock;
  bool _disposed = false;

  RoomController get controller =>
      container.read(roomControllerProvider.notifier);
  RoomState get state => container.read(roomControllerProvider);

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    container.dispose();
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int maxPumps = 100,
}) async {
  for (var i = 0; i < maxPumps && !condition(); i++) {
    await tester.pump();
  }
  expect(condition(), isTrue, reason: 'condition was not reached');
}

_Harness _harness(
  WidgetTester tester, {
  required Map<String, dynamic> snapshot,
  RoomReconnectBackoff? backoff,
}) {
  final clock = _TestClock();
  final log = <String>[];
  final api = FakeRadioApi(
    snapshot: RoomSnapshotDto.fromJson(snapshot),
    log: log,
  );
  final channels = <FakeRoomSocketChannel>[];
  final states = <RoomState>[];
  final container = ProviderContainer(
    overrides: [
      radioApiProvider.overrideWith((Ref ref) async => api),
      roomClockProvider.overrideWithValue(() => clock.now),
      roomSocketFactoryProvider.overrideWithValue(() {
        log.add('connect');
        final channel = FakeRoomSocketChannel();
        channels.add(channel);
        return RoomSocket(
          uri: Uri.parse('ws://control.test:3300/ws/rooms/main'),
          connector: (_) => channel,
        );
      }),
      roomReconnectBackoffProvider.overrideWithValue(
        backoff ?? RoomReconnectBackoff(),
      ),
    ],
  );
  container.listen(roomControllerProvider, (_, next) {
    states.add(next);
  });
  final harness = _Harness(
    container: container,
    api: api,
    channels: channels,
    log: log,
    states: states,
    clock: clock,
  );
  addTearDown(harness.dispose);
  container.read(roomControllerProvider);
  return harness;
}

Future<void> _awaitConnected(
  WidgetTester tester,
  _Harness harness, {
  int channels = 1,
}) {
  return _pumpUntil(
    tester,
    () =>
        harness.api.getStateCalls >= channels &&
        harness.channels.length == channels &&
        harness.state.connection == ConnectionPhase.connected,
  );
}

void main() {
  test('reconnect backoff is 1s -> 1.5x -> capped at 10s and resets', () {
    final backoff = RoomReconnectBackoff();
    expect(backoff.next(), const Duration(seconds: 1));
    expect(backoff.next(), const Duration(milliseconds: 1500));
    expect(backoff.next(), const Duration(milliseconds: 2250));
    expect(backoff.next(), const Duration(milliseconds: 3375));
    expect(
      backoff.next(),
      const Duration(milliseconds: 5062, microseconds: 500),
    );
    expect(
      backoff.next(),
      const Duration(milliseconds: 7593, microseconds: 750),
    );
    expect(backoff.next(), const Duration(seconds: 10));
    expect(backoff.next(), const Duration(seconds: 10));
    backoff.reset();
    expect(backoff.next(), const Duration(seconds: 1));
  });

  testWidgets(
    'start fetches state first, connects, and merges WS events by version',
    (tester) async {
      final harness = _harness(tester, snapshot: snapshotJson(version: 2));
      await _awaitConnected(tester, harness);

      expect(harness.log, <String>['getState', 'connect']);
      expect(harness.state.snapshot!.version, 2);
      expect(harness.state.connection, ConnectionPhase.connected);
      expect(harness.state.error, isNull);

      final channel = harness.channels.single;

      // queue.updated v3 replaces both queues and leaves the current track.
      channel.emitFrame(
        jsonEncode(
          envelopeJson('queue.updated', <String, dynamic>{
            'play_queue': <Object>[],
            'generation_queue': <Object>[
              requestJson(id: 'req-9', etaSeconds: 30),
            ],
          }, version: 3),
        ),
      );
      await tester.pump();
      expect(harness.state.snapshot!.version, 3);
      expect(harness.state.snapshot!.playQueue, isEmpty);
      expect(harness.state.snapshot!.generationQueue.single.id, 'req-9');
      expect(harness.state.snapshot!.currentTrack!.id, 'track-current');

      // Stale same-event version is ignored.
      channel.emitFrame(
        jsonEncode(
          envelopeJson('queue.updated', <String, dynamic>{
            'play_queue': <Object>[],
            'generation_queue': <Object>[],
          }, version: 2),
        ),
      );
      await tester.pump();
      expect(harness.state.snapshot!.version, 3);
      expect(harness.state.snapshot!.generationQueue, hasLength(1));

      // playback.changed v4 resets elapsed and swaps tracks.
      channel.emitFrame(
        jsonEncode(
          envelopeJson('playback.changed', <String, dynamic>{
            'playback_state': 'paused',
            'current_track': trackJson(id: 'track-new', trackNo: 500),
            'started_at': null,
            'next_track': null,
          }, version: 4),
        ),
      );
      await tester.pump();
      expect(harness.state.snapshot!.version, 4);
      expect(harness.state.snapshot!.currentTrack!.id, 'track-new');
      expect(harness.state.snapshot!.currentTrack!.trackNo, 500);
      expect(harness.state.snapshot!.elapsedSeconds, 0);
      expect(harness.state.snapshot!.nextTrack, isNull);
      expect(harness.state.snapshot!.playbackState, PlaybackState.paused);

      // dj status updates even with the snapshot version and keeps transcript
      // when the next event carries an empty transcript.
      channel.emitFrame(
        jsonEncode(
          envelopeJson('dj.status_changed', <String, dynamic>{
            'dj_state': 'speaking',
            'transcript': '给还没熄灯的窗，一首歌的时间。',
          }, version: 4),
        ),
      );
      await tester.pump();
      expect(harness.state.djState, DjState.speaking);
      expect(harness.state.djTranscript, '给还没熄灯的窗，一首歌的时间。');
      channel.emitFrame(
        jsonEncode(
          envelopeJson('dj.status_changed', <String, dynamic>{
            'dj_state': 'listening',
            'transcript': '',
          }, version: 4),
        ),
      );
      await tester.pump();
      expect(harness.state.djState, DjState.listening);
      expect(harness.state.djTranscript, '给还没熄灯的窗，一首歌的时间。');

      // room.mic_changed updates the mic section.
      channel.emitFrame(
        jsonEncode(
          envelopeJson('room.mic_changed', <String, dynamic>{
            'mic_holder_session_id': 'session-7',
            'expires_at': '2026-12-16T00:01:30.000Z',
          }, version: 5),
        ),
      );
      await tester.pump();
      expect(harness.state.snapshot!.version, 5);
      expect(harness.state.snapshot!.mic.holderSessionId, 'session-7');

      // Unknown and malformed events leave the state untouched.
      channel.emitFrame(
        jsonEncode(envelopeJson('mystery.event', <String, dynamic>{})),
      );
      channel.emitFrame('{broken');
      await tester.pump();
      expect(harness.state.snapshot!.version, 5);
      harness.dispose();
    },
  );

  testWidgets('reconnect does GET state before opening the new socket', (
    tester,
  ) async {
    final harness = _harness(tester, snapshot: snapshotJson(version: 1));
    await _awaitConnected(tester, harness);

    harness.api.snapshot = RoomSnapshotDto.fromJson(
      snapshotJson(version: 2, listenerCount: 5, elapsedSeconds: 0),
    );
    harness.log.clear();

    await harness.channels.single.closeFromServer();
    await tester.pump();
    expect(harness.state.connection, ConnectionPhase.reconnecting);
    expect(harness.log, isEmpty);
    expect(harness.api.getStateCalls, 1);

    await tester.pump(const Duration(milliseconds: 999));
    expect(harness.log, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    await _pumpUntil(
      tester,
      () =>
          harness.api.getStateCalls == 2 &&
          harness.channels.length == 2 &&
          harness.state.connection == ConnectionPhase.connected,
    );
    expect(harness.log, <String>['getState', 'connect']);
    expect(harness.state.snapshot!.version, 2);
    expect(harness.state.snapshot!.listenerCount, 5);
    expect(harness.channels.length, 2);
    for (var i = 0; i < 20 && !harness.channels.first.closed; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(harness.channels.first.closed, isTrue);
    harness.dispose();
  });

  testWidgets(
    'initial REST failure keeps loading with an error and retry works',
    (tester) async {
      final harness = _harness(tester, snapshot: snapshotJson(version: 1));
      harness.api.getStateError = RadioApiException(status: 500);

      await _pumpUntil(tester, () => harness.api.getStateCalls == 1);
      await tester.pump();
      expect(harness.state.snapshot, isNull);
      expect(harness.state.error, kRadioUnknownErrorMessage);
      expect(harness.channels, isEmpty);

      harness.api.getStateError = null;
      await harness.controller.refresh();
      await _pumpUntil(
        tester,
        () =>
            harness.channels.length == 1 &&
            harness.state.connection == ConnectionPhase.connected,
      );
      expect(harness.state.snapshot, isNotNull);
      expect(harness.state.error, isNull);
      expect(harness.api.getStateCalls, 2);
      harness.dispose();
    },
  );

  testWidgets(
    'elapsed/ETA tick locally with a cap; paused does not advance elapsed',
    (tester) async {
      final harness = _harness(tester, snapshot: snapshotJson(version: 1));
      await _awaitConnected(tester, harness);
      expect(harness.state.snapshot!.elapsedSeconds, 10);
      expect(harness.state.snapshot!.generationQueue.single.etaSeconds, 42);

      harness.clock.now = harness.clock.now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(harness.state.snapshot!.elapsedSeconds, 11);
      expect(harness.state.snapshot!.generationQueue.single.etaSeconds, 41);

      // Wall-clock delta is used, not one second per timer tick.
      harness.clock.now = harness.clock.now.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(harness.state.snapshot!.elapsedSeconds, 16);
      expect(harness.state.snapshot!.generationQueue.single.etaSeconds, 36);

      // playback.changed resets elapsed and paused stops the elapsed clock.
      harness.channels.single.emitFrame(
        jsonEncode(
          envelopeJson('playback.changed', <String, dynamic>{
            'playback_state': 'paused',
            'current_track': trackJson(durationSec: 120),
            'started_at': null,
            'next_track': null,
          }, version: 2),
        ),
      );
      await tester.pump();
      expect(harness.state.snapshot!.elapsedSeconds, 0);

      harness.clock.now = harness.clock.now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(harness.state.snapshot!.elapsedSeconds, 0);
      expect(harness.state.snapshot!.generationQueue.single.etaSeconds, 34);
      harness.dispose();
    },
  );

  testWidgets('missing request.status_changed triggers one repair GET state', (
    tester,
  ) async {
    final harness = _harness(tester, snapshot: snapshotJson(version: 1));
    await _awaitConnected(tester, harness);
    expect(harness.api.getStateCalls, 1);

    harness.channels.single.emitFrame(
      jsonEncode(
        envelopeJson('request.status_changed', <String, dynamic>{
          'request_id': 'not-in-queue',
          'status': 'generating',
        }, version: 2),
      ),
    );
    await tester.pump();
    await _pumpUntil(tester, () => harness.api.getStateCalls == 2);
    expect(harness.state.snapshot!.version, 1);
    harness.dispose();
  });

  testWidgets(
    'pin, wait policy and cancel update state from server responses',
    (tester) async {
      final harness = _harness(tester, snapshot: snapshotJson(version: 1));
      await _awaitConnected(tester, harness);

      harness.api.pinResponse = TrackDto.fromJson(
        trackJson(id: 'track-current', isPinned: true),
      );
      final pinned = await harness.controller.pin('track-current', true);
      expect(pinned.isPinned, isTrue);
      expect(harness.state.snapshot!.currentTrack!.isPinned, isTrue);
      expect(harness.api.pinCalls, 1);

      harness.api.waitPolicyResponse =
          SetWaitPolicyResponse.fromJson(<String, dynamic>{
            'request': requestJson(waitPolicy: 'old_first', etaSeconds: 20),
            'fallback_track': trackJson(id: 'fallback-track'),
          });
      final response = await harness.controller.setWaitPolicy(
        'req-1',
        WaitPolicy.oldFirst,
      );
      expect(response.fallbackTrack!.id, 'fallback-track');
      expect(
        harness.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.oldFirst,
      );
      expect(harness.state.snapshot!.generationQueue.single.etaSeconds, 20);
      expect(harness.api.waitPolicyCalls, 1);

      await harness.controller.cancel('req-1');
      expect(harness.state.snapshot!.generationQueue, isEmpty);
      expect(harness.api.cancelCalls, 1);

      harness.api.skipResponse = RoomSnapshotDto.fromJson(
        snapshotJson(version: 5, elapsedSeconds: 0, playbackState: 'paused'),
      );
      final skipped = await harness.controller.skip();
      expect(skipped.version, 5);
      expect(harness.state.snapshot!.version, 5);
      expect(harness.state.snapshot!.playbackState, PlaybackState.paused);
      expect(harness.api.skipCalls, 1);
      harness.dispose();
    },
  );

  testWidgets(
    'concurrent add calls share one submit future and Idempotency-Key',
    (tester) async {
      final harness = _harness(tester, snapshot: snapshotJson(version: 1));
      await _awaitConnected(tester, harness);
      final response = CreateSongRequestResponse.fromJson(
        createQueuedResponseJson(),
      );
      harness.api.submitResponse = response;
      final gate = Completer<CreateSongRequestResponse>();
      harness.api.submitCompleter = gate;

      final first = harness.controller.add(
        prompt: '雨夜城市民谣',
        idempotencyKey: 'intent-1',
      );
      final second = harness.controller.add(
        prompt: '雨夜城市民谣',
        idempotencyKey: 'intent-1',
      );
      expect(identical(first, second), isTrue);

      await _pumpUntil(tester, () => harness.api.submitCalls == 1);
      expect(harness.api.submitCalls, 1);
      gate.complete(response);
      harness.api.submitCompleter = null;
      final results = await Future.wait([first, second]);
      expect(results[0].request!.id, 'req-1');
      expect(results[1].request!.id, 'req-1');
      expect(harness.api.submitCalls, 1);
      expect(harness.api.lastSubmitIdempotencyKey, 'intent-1');
      harness.dispose();
    },
  );

  testWidgets('dispose closes the socket and stops future state broadcasts', (
    tester,
  ) async {
    final harness = _harness(tester, snapshot: snapshotJson(version: 1));
    await _awaitConnected(tester, harness);
    final channel = harness.channels.single;
    final stateCount = harness.states.length;

    harness.dispose();
    for (var i = 0; i < 20 && !channel.closed; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(channel.closed, isTrue);

    harness.clock.now = harness.clock.now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(harness.states.length, stateCount);
    expect(harness.channels.length, 1);
  });
}
