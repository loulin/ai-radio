import 'dart:convert';

import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/realtime/realtime.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  group('decodeRoomEvent', () {
    test('decodes a room.snapshot envelope', () {
      final diagnostics = <String>[];
      final event = decodeRoomEvent(
        jsonEncode(
          envelopeJson('room.snapshot', snapshotJson(version: 5), version: 5),
        ),
        onDiagnostic: diagnostics.add,
      );
      expect(diagnostics, isEmpty);
      expect(event, isA<RoomSnapshotEvent>());
      final snapshotEvent = event! as RoomSnapshotEvent;
      expect(snapshotEvent.eventName, 'room.snapshot');
      expect(snapshotEvent.roomId, 'room-1');
      expect(snapshotEvent.version, 5);
      expect(snapshotEvent.timestamp, DateTime.utc(2026, 12, 16));
      expect(snapshotEvent.snapshot.version, 5);
      expect(snapshotEvent.snapshot.currentTrack!.trackNo, 104);
    });

    test('decodes room.state as a full snapshot with settings', () {
      final payload = snapshotJson(version: 6);
      payload['settings'] = <String, dynamic>{
        'music_volume': 0.4,
        'dj_volume': 0.8,
        'ducking_db': -18.0,
        'ambient_sound': 'rain',
        'ambient_volume': 0.3,
        'dj_voice': null,
        'persona_preset': 'focus_buddy',
        'sleep_timer_ends_at': null,
      };
      final event = decodeRoomEvent(
        envelopeJson('room.state', payload, version: 6),
      );
      expect(event, isA<RoomStateEvent>());
      final stateEvent = event! as RoomStateEvent;
      expect(stateEvent.eventName, 'room.state');
      expect(stateEvent.version, 6);
      expect(stateEvent.snapshot.settings!.musicVolume, 0.4);
      expect(
        stateEvent.snapshot.settings!.personaPreset.wireValue,
        'focus_buddy',
      );
    });

    test('accepts UTF-8 bytes and already-decoded map frames', () {
      final bytes = utf8.encode(
        jsonEncode(envelopeJson('room.snapshot', snapshotJson(version: 2))),
      );
      expect(decodeRoomEvent(bytes), isA<RoomSnapshotEvent>());
      expect(
        decodeRoomEvent(
          envelopeJson('room.snapshot', snapshotJson(version: 2)),
        ),
        isA<RoomSnapshotEvent>(),
      );
    });

    test('decodes playback.changed using the actual started_at field', () {
      final event = decodeRoomEvent(
        envelopeJson('playback.changed', <String, dynamic>{
          'playback_state': 'playing',
          'current_track': trackJson(id: 'track-new', trackNo: 200),
          'started_at': '2026-12-16T00:00:01.000Z',
          'next_track': null,
        }, version: 7),
      );
      expect(event, isA<PlaybackChangedEvent>());
      final playback = event! as PlaybackChangedEvent;
      expect(playback.version, 7);
      expect(playback.playbackState, PlaybackState.playing);
      expect(playback.currentTrack!.id, 'track-new');
      expect(playback.currentTrack!.trackNo, 200);
      expect(playback.playbackStartedAt, DateTime.utc(2026, 12, 16, 0, 0, 1));
      expect(playback.nextTrack, isNull);
    });

    test('also accepts the documented playback_started_at spelling', () {
      final event = decodeRoomEvent(
        envelopeJson('playback.changed', <String, dynamic>{
          'playback_state': 'dj_holding',
          'current_track': null,
          'playback_started_at': null,
          'next_track': null,
        }),
      );
      expect(event, isA<PlaybackChangedEvent>());
      expect(
        (event! as PlaybackChangedEvent).playbackState,
        PlaybackState.djHolding,
      );
      expect((event as PlaybackChangedEvent).playbackStartedAt, isNull);
    });

    test(
      'drops a playback.changed missing the start field with a diagnostic',
      () {
        final diagnostics = <String>[];
        final event = decodeRoomEvent(
          envelopeJson('playback.changed', <String, dynamic>{
            'playback_state': 'playing',
            'current_track': null,
            'next_track': null,
          }),
          onDiagnostic: diagnostics.add,
        );
        expect(event, isNull);
        expect(diagnostics.single, contains('started_at'));
      },
    );

    test('decodes queue.updated with both queues', () {
      final event = decodeRoomEvent(
        envelopeJson('queue.updated', <String, dynamic>{
          'play_queue': <Object>[queueItemJson(id: 'queue-2', position: 1)],
          'generation_queue': <Object>[
            requestJson(id: 'req-2', etaSeconds: 20),
          ],
        }, version: 4),
      );
      expect(event, isA<QueueUpdatedEvent>());
      final queue = event! as QueueUpdatedEvent;
      expect(queue.playQueue.single.id, 'queue-2');
      expect(queue.generationQueue.single.id, 'req-2');
      expect(queue.generationQueue.single.etaSeconds, 20);
      expect(queue.version, 4);
    });

    test(
      'decodes request.status_changed with eta, result_track object and id',
      () {
        final event = decodeRoomEvent(
          envelopeJson('request.status_changed', <String, dynamic>{
            'request_id': 'req-1',
            'status': 'ready',
            'eta_seconds': null,
            'result_track': trackJson(id: 'result-track'),
          }, version: 6),
        );
        expect(event, isA<RequestStatusChangedEvent>());
        final changed = event! as RequestStatusChangedEvent;
        expect(changed.requestId, 'req-1');
        expect(changed.status, SongRequestStatus.ready);
        expect(changed.hasEtaSeconds, isTrue);
        expect(changed.etaSeconds, isNull);
        expect(changed.resultTrack!.id, 'result-track');
        expect(changed.resultTrackId, 'result-track');

        final sparse =
            decodeRoomEvent(
                  envelopeJson('request.status_changed', <String, dynamic>{
                    'request_id': 'req-1',
                    'status': 'generating',
                    'result_track_id': 'result-id',
                  }),
                )!
                as RequestStatusChangedEvent;
        expect(sparse.hasEtaSeconds, isFalse);
        expect(sparse.etaSeconds, isNull);
        expect(sparse.resultTrackId, 'result-id');
        expect(sparse.resultTrack, isNull);
      },
    );

    test('decodes mic_changed and dj.status_changed', () {
      final mic =
          decodeRoomEvent(
                envelopeJson('room.mic_changed', <String, dynamic>{
                  'mic_holder_session_id': 'session-9',
                  'expires_at': '2026-12-16T00:01:30.000Z',
                }, version: 8),
              )!
              as RoomMicChangedEvent;
      expect(mic.holderSessionId, 'session-9');
      expect(mic.expiresAt, DateTime.utc(2026, 12, 16, 0, 1, 30));
      expect(mic.version, 8);

      final dj =
          decodeRoomEvent(
                envelopeJson('dj.status_changed', <String, dynamic>{
                  'dj_state': 'thinking',
                  'transcript': '正在想下一句。',
                }, version: 2),
              )!
              as DjStatusChangedEvent;
      expect(dj.djState, DjState.thinking);
      expect(dj.transcript, '正在想下一句。');
    });

    test('ignores unknown events and malformed frames without throwing', () {
      var diagnostics = <String>[];
      expect(
        decodeRoomEvent(
          envelopeJson('room.unknown', <String, dynamic>{'x': 1}),
          onDiagnostic: diagnostics.add,
        ),
        isNull,
      );
      expect(diagnostics.single, contains('unknown'));

      diagnostics = <String>[];
      expect(
        decodeRoomEvent('{not json', onDiagnostic: diagnostics.add),
        isNull,
      );
      expect(diagnostics.single, contains('malformed'));

      diagnostics = <String>[];
      expect(
        decodeRoomEvent(
          envelopeJson('room.snapshot', <String, dynamic>{}),
          onDiagnostic: diagnostics.add,
        ),
        isNull,
      );
      expect(diagnostics.single, contains('malformed'));

      diagnostics = <String>[];
      expect(
        decodeRoomEvent(
          envelopeJson('playback.changed', <String, dynamic>{
            'playback_state': 'sleeping',
            'current_track': null,
            'started_at': null,
            'next_track': null,
          }),
          onDiagnostic: diagnostics.add,
        ),
        isNull,
      );
      expect(diagnostics.single, contains('playback_state'));

      expect(decodeRoomEvent(null), isNull);
    });

    test('ignores extra envelope and payload keys', () {
      final envelope = envelopeJson(
        'room.snapshot',
        snapshotJson(version: 2),
        version: 2,
      );
      envelope['extra'] = 'ignored';
      (envelope['payload'] as Map<String, dynamic>)['future_field'] = 42;
      expect(decodeRoomEvent(envelope), isA<RoomSnapshotEvent>());
    });
  });
}
