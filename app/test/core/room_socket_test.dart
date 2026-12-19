import 'dart:async';
import 'dart:convert';

import 'package:ai_radio/src/core/realtime/realtime.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'support/fake_room_socket.dart';

Future<void> _flush() => Future<void>.delayed(Duration.zero);

RoomSocket _socketFor(
  FakeRoomSocketChannel channel, {
  void Function(String)? onDiagnostic,
}) {
  return RoomSocket(
    uri: Uri.parse('ws://control.test:3300/ws/rooms/main'),
    connector: (_) => channel,
    onDiagnostic: onDiagnostic,
  );
}

void main() {
  test(
    'connects, decodes frames and ignores unknown / malformed events',
    () async {
      final channel = FakeRoomSocketChannel();
      final diagnostics = <String>[];
      final socket = _socketFor(channel, onDiagnostic: diagnostics.add);
      final events = <RoomEvent>[];
      final eventSub = socket.events.listen(events.add);

      await socket.connect();
      expect(socket.isConnected, isTrue);

      channel.emitFrame(
        jsonEncode(
          envelopeJson('room.snapshot', snapshotJson(version: 2), version: 2),
        ),
      );
      channel.emitFrame(
        jsonEncode(
          envelopeJson('queue.updated', <String, dynamic>{
            'play_queue': <Object>[],
            'generation_queue': <Object>[],
          }, version: 3),
        ),
      );
      await _flush();
      expect(events, hasLength(2));
      expect(events[0], isA<RoomSnapshotEvent>());
      expect((events[0] as RoomSnapshotEvent).snapshot.version, 2);
      expect(events[1], isA<QueueUpdatedEvent>());

      channel.emitFrame(
        jsonEncode(envelopeJson('mystery.event', <String, dynamic>{})),
      );
      channel.emitFrame('{broken json');
      channel.emitFrame(
        jsonEncode(<String, dynamic>{'event': 'room.snapshot'}),
      );
      await _flush();
      expect(events, hasLength(2));
      expect(diagnostics, hasLength(3));
      expect(
        diagnostics.where((line) => line.contains('unknown')),
        hasLength(1),
      );
      expect(
        diagnostics.where((line) => line.contains('malformed')),
        hasLength(2),
      );

      await eventSub.cancel();
      await socket.dispose();
      expect(channel.closed, isTrue);
    },
  );

  test('delivers frames that arrive before the handshake completes', () async {
    final channel = FakeRoomSocketChannel(autoReady: false);
    final socket = _socketFor(channel);
    final events = <RoomEvent>[];
    final sub = socket.events.listen(events.add);

    final connecting = socket.connect();
    channel.emitFrame(
      jsonEncode(
        envelopeJson('room.snapshot', snapshotJson(version: 4), version: 4),
      ),
    );
    channel.completeReady();
    await connecting;
    await _flush();

    expect(events, hasLength(1));
    expect((events.single as RoomSnapshotEvent).snapshot.version, 4);
    expect(socket.isConnected, isTrue);
    await sub.cancel();
    await socket.dispose();
  });

  test('accepts binary UTF-8 frames', () async {
    final channel = FakeRoomSocketChannel();
    final socket = _socketFor(channel);
    final events = <RoomEvent>[];
    final sub = socket.events.listen(events.add);
    await socket.connect();

    channel.emitFrame(
      utf8.encode(
        jsonEncode(
          envelopeJson('room.snapshot', snapshotJson(version: 9), version: 9),
        ),
      ),
    );
    await _flush();
    expect(events, hasLength(1));
    expect((events.single as RoomSnapshotEvent).snapshot.version, 9);

    await sub.cancel();
    await socket.dispose();
  });

  test('reports transport errors on the errors stream', () async {
    final channel = FakeRoomSocketChannel();
    final socket = _socketFor(channel);
    final errors = <Object>[];
    final errorSub = socket.errors.listen(errors.add);
    final eventSub = socket.events.listen((_) {});
    await socket.connect();

    channel.emitError(StateError('transport down'));
    await _flush();
    expect(errors, hasLength(1));
    expect(errors.single, isA<StateError>());
    expect(socket.isConnected, isFalse);

    await errorSub.cancel();
    await eventSub.cancel();
    await socket.dispose();
  });

  test('closes the events stream when the peer closes', () async {
    final channel = FakeRoomSocketChannel();
    final socket = _socketFor(channel);
    final done = Completer<void>();
    final sub = socket.events.listen((_) {}, onDone: done.complete);
    await socket.connect();

    await channel.closeFromServer();
    await done.future;
    expect(socket.isConnected, isFalse);

    await sub.cancel();
    await socket.dispose();
  });

  test('connect failures surface as errors and can be disposed', () async {
    final channel = FakeRoomSocketChannel(autoReady: false);
    final socket = _socketFor(channel);
    final errors = <Object>[];
    final errorSub = socket.errors.listen(errors.add);

    final connecting = socket.connect();
    channel.failReady(StateError('handshake failed'));
    await expectLater(connecting, throwsA(isA<StateError>()));
    await _flush();
    expect(errors, hasLength(1));
    expect(socket.isConnected, isFalse);

    await errorSub.cancel();
    await socket.dispose();
    expect(channel.closed, isTrue);
  });

  test('connect is single-use and dispose is idempotent', () async {
    final channel = FakeRoomSocketChannel();
    final socket = _socketFor(channel);
    final eventSub = socket.events.listen((_) {});
    await socket.connect();
    await expectLater(socket.connect(), throwsStateError);

    await socket.dispose();
    await socket.dispose();
    expect(channel.closeCalls, 1);
    expect(socket.isDisposed, isTrue);
    await expectLater(socket.connect(), throwsStateError);
    await eventSub.cancel();
  });

  test(
    'close() on a connected socket without events stream listener still completes',
    () async {
      final channel = FakeRoomSocketChannel();
      final socket = _socketFor(channel);
      await socket.connect();
      channel.emitFrame(
        jsonEncode(envelopeJson('room.snapshot', snapshotJson())),
      );
      await _flush();
      await channel.closeFromServer();
      await socket.dispose();
      expect(socket.isDisposed, isTrue);
    },
  );
}
