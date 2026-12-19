import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/realtime/realtime.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

RoomState stateWithSnapshot({int version = 1, Map<String, dynamic>? json}) {
  return RoomState(
    snapshot: RoomSnapshotDto.fromJson(json ?? snapshotJson(version: version)),
  );
}

RoomSnapshotEvent snapshotEvent(Map<String, dynamic> json) {
  return RoomSnapshotEvent(
    roomId: 'room-1',
    version: json['version'] as int,
    timestamp: DateTime.utc(2026, 12, 16),
    snapshot: RoomSnapshotDto.fromJson(json),
  );
}

TrackDto trackFrom(Map<String, dynamic> json) => TrackDto.fromJson(json);

void main() {
  group('snapshot merging', () {
    test('accepts first and newer snapshots, ignores older versions', () {
      final empty = RoomState.initial;
      final first = reduceRoomEvent(
        empty,
        snapshotEvent(snapshotJson(version: 2)),
      );
      expect(first.state.snapshot!.version, 2);

      final newer = snapshotEvent(snapshotJson(version: 5, listenerCount: 99));
      final second = reduceRoomEvent(first.state, newer);
      expect(second.state.snapshot!.version, 5);
      expect(second.state.snapshot!.listenerCount, 99);

      final stale = snapshotEvent(snapshotJson(version: 4, listenerCount: 1));
      final third = reduceRoomEvent(second.state, stale);
      expect(identical(third.state, second.state), isTrue);
      expect(third.state.snapshot!.version, 5);
      expect(third.state.snapshot!.listenerCount, 99);
    });

    test(
      'equal snapshot version is accepted as an authoritative replacement',
      () {
        final state = stateWithSnapshot(
          version: 5,
          json: snapshotJson(version: 5, listenerCount: 1),
        );
        final replacement = snapshotEvent(
          snapshotJson(version: 5, listenerCount: 2),
        );
        expect(
          reduceRoomEvent(state, replacement).state.snapshot!.listenerCount,
          2,
        );
      },
    );
  });

  group('playback.changed', () {
    test(
      'room.state replaces the snapshot so voice-changed settings reach the UI',
      () {
        final state = stateWithSnapshot(version: 2);
        final json = snapshotJson(version: 3);
        json['mode'] = 'private';
        json['settings'] = <String, dynamic>{
          'music_volume': 0.25,
          'dj_volume': 1.0,
          'ducking_db': -14.0,
          'ambient_sound': 'rain',
          'ambient_volume': 0.3,
          'dj_voice': null,
          'persona_preset': 'late_night_companion',
          'sleep_timer_ends_at': null,
        };
        final event = RoomStateEvent(
          roomId: 'room-1',
          version: 3,
          timestamp: DateTime.utc(2026, 12, 16),
          snapshot: RoomSnapshotDto.fromJson(json),
        );
        final next = reduceRoomEvent(state, event).state.snapshot!;
        expect(next.version, 3);
        expect(next.settings!.musicVolume, 0.25);
        expect(next.settings!.ambientSound.wireValue, 'rain');
      },
    );

    test('replaces playback fields, resets elapsed and applies version', () {
      final state = stateWithSnapshot(
        json: snapshotJson(
          version: 2,
          elapsedSeconds: 40,
          nextTrack: trackJson(id: 'old-next'),
        ),
      );
      final newTrack = trackFrom(trackJson(id: 'track-new', trackNo: 300));
      final reduction = reduceRoomEvent(
        state,
        PlaybackChangedEvent(
          roomId: 'room-1',
          version: 3,
          timestamp: DateTime.utc(2026, 12, 16),
          playbackState: PlaybackState.playing,
          currentTrack: newTrack,
          playbackStartedAt: DateTime.utc(2026, 12, 16, 0, 0, 1),
          nextTrack: null,
        ),
      );
      final snapshot = reduction.state.snapshot!;
      expect(snapshot.version, 3);
      expect(snapshot.elapsedSeconds, 0);
      expect(snapshot.currentTrack!.id, 'track-new');
      expect(snapshot.playbackStartedAt, DateTime.utc(2026, 12, 16, 0, 0, 1));
      expect(snapshot.nextTrack, isNull);
      expect(snapshot.playQueue, hasLength(1));
      expect(snapshot.generationQueue, hasLength(1));
    });

    test('ignores a playback.changed with an older version', () {
      final state = stateWithSnapshot(version: 5);
      final reduction = reduceRoomEvent(
        state,
        PlaybackChangedEvent(
          roomId: 'room-1',
          version: 4,
          timestamp: DateTime.utc(2026, 12, 16),
          playbackState: PlaybackState.paused,
          currentTrack: null,
          playbackStartedAt: null,
          nextTrack: null,
        ),
      );
      expect(identical(reduction.state, state), isTrue);
    });

    test('queue.updated replaces both queues but keeps the current track', () {
      final state = stateWithSnapshot(version: 3);
      final oldCurrent = state.snapshot!.currentTrack;
      final reduction = reduceRoomEvent(
        state,
        QueueUpdatedEvent(
          roomId: 'room-1',
          version: 4,
          timestamp: DateTime.utc(2026, 12, 16),
          playQueue: <PlayQueueItemDto>[
            PlayQueueItemDto.fromJson(
              queueItemJson(id: 'queue-new', position: 1),
            ),
          ],
          generationQueue: <SongRequestDto>[
            SongRequestDto.fromJson(requestJson(id: 'req-new', etaSeconds: 20)),
          ],
        ),
      );
      final snapshot = reduction.state.snapshot!;
      expect(snapshot.version, 4);
      expect(snapshot.playQueue.single.id, 'queue-new');
      expect(snapshot.generationQueue.single.id, 'req-new');
      expect(identical(snapshot.currentTrack, oldCurrent), isTrue);
      expect(snapshot.currentTrack!.id, oldCurrent!.id);
    });
  });

  group('dj.status_changed and mic events', () {
    test(
      'updates dj state and does not overwrite transcript with an empty value',
      () {
        var state = stateWithSnapshot(version: 5);
        state = reduceRoomEvent(
          state,
          DjStatusChangedEvent(
            roomId: 'room-1',
            version: 5,
            timestamp: DateTime.utc(2026, 12, 16),
            djState: DjState.speaking,
            transcript: '给还没熄灯的窗，一首歌的时间。',
          ),
        ).state;
        expect(state.djState, DjState.speaking);
        expect(state.djTranscript, '给还没熄灯的窗，一首歌的时间。');

        state = reduceRoomEvent(
          state,
          DjStatusChangedEvent(
            roomId: 'room-1',
            version: 5,
            timestamp: DateTime.utc(2026, 12, 16),
            djState: DjState.listening,
            transcript: '',
          ),
        ).state;
        expect(state.djState, DjState.listening);
        expect(state.djTranscript, '给还没熄灯的窗，一首歌的时间。');

        final stale = reduceRoomEvent(
          state,
          DjStatusChangedEvent(
            roomId: 'room-1',
            version: 4,
            timestamp: DateTime.utc(2026, 12, 16),
            djState: DjState.thinking,
            transcript: 'stale',
          ),
        );
        expect(identical(stale.state, state), isTrue);
        // DJ events do not carry the full snapshot and never advance its version.
        expect(state.snapshot!.version, 5);
      },
    );

    test('room.mic_changed replaces the mic lease fields', () {
      final state = stateWithSnapshot(version: 2);
      final reduction = reduceRoomEvent(
        state,
        RoomMicChangedEvent(
          roomId: 'room-1',
          version: 3,
          timestamp: DateTime.utc(2026, 12, 16),
          holderSessionId: 'session-2',
          expiresAt: DateTime.utc(2026, 12, 16, 0, 1, 30),
        ),
      );
      final snapshot = reduction.state.snapshot!;
      expect(snapshot.version, 3);
      expect(snapshot.mic.holderSessionId, 'session-2');
      expect(snapshot.mic.expiresAt, DateTime.utc(2026, 12, 16, 0, 1, 30));

      final released = reduceRoomEvent(
        reduction.state,
        RoomMicChangedEvent(
          roomId: 'room-1',
          version: 4,
          timestamp: DateTime.utc(2026, 12, 16),
          holderSessionId: null,
          expiresAt: null,
        ),
      );
      expect(released.state.snapshot!.mic.holderSessionId, isNull);
      expect(released.state.snapshot!.mic.expiresAt, isNull);
    });
  });

  group('request.status_changed', () {
    RequestStatusChangedEvent statusEvent({
      int version = 2,
      String requestId = 'req-1',
      SongRequestStatus status = SongRequestStatus.generating,
      int? etaSeconds,
      bool hasEta = true,
      String? resultTrackId,
      TrackDto? resultTrack,
    }) {
      return RequestStatusChangedEvent(
        roomId: 'room-1',
        version: version,
        timestamp: DateTime.utc(2026, 12, 16),
        requestId: requestId,
        status: status,
        etaSeconds: etaSeconds,
        hasEtaSeconds: hasEta,
        resultTrackId: resultTrackId,
        resultTrack: resultTrack,
      );
    }

    test('updates a matching request and respects absent eta', () {
      final state = stateWithSnapshot(version: 1);
      var stateNext = reduceRoomEvent(
        state,
        statusEvent(etaSeconds: 30, resultTrackId: 'track-result'),
      ).state;
      var request = stateNext.snapshot!.generationQueue.single;
      expect(request.status, SongRequestStatus.generating);
      expect(request.etaSeconds, 30);
      expect(request.resultTrackId, 'track-result');
      expect(stateNext.snapshot!.version, 2);

      stateNext = reduceRoomEvent(
        stateNext,
        statusEvent(version: 3, hasEta: false),
      ).state;
      request = stateNext.snapshot!.generationQueue.single;
      expect(request.status, SongRequestStatus.generating);
      expect(request.etaSeconds, 30);
      expect(request.resultTrackId, 'track-result');
    });

    test('hasEta with null explicitly clears eta', () {
      final state = stateWithSnapshot(version: 1);
      final next = reduceRoomEvent(state, statusEvent(etaSeconds: null)).state;
      expect(next.snapshot!.generationQueue.single.etaSeconds, isNull);
    });

    test('missing request marks needsRefresh and keeps the old state', () {
      final state = stateWithSnapshot(version: 1);
      final reduction = reduceRoomEvent(
        state,
        statusEvent(requestId: 'missing'),
      );
      expect(reduction.needsRefresh, isTrue);
      expect(identical(reduction.state, state), isTrue);
    });

    test('partial event before the first snapshot marks needsRefresh', () {
      final reduction = reduceRoomEvent(RoomState.initial, statusEvent());
      expect(reduction.needsRefresh, isTrue);
      expect(reduction.state.snapshot, isNull);
    });

    test('stale request event is ignored entirely', () {
      final state = stateWithSnapshot(version: 5);
      final reduction = reduceRoomEvent(state, statusEvent(version: 4));
      expect(reduction.needsRefresh, isFalse);
      expect(identical(reduction.state, state), isTrue);
    });
  });

  group('advanceRoomClock', () {
    test('advances elapsed while playing and caps at track duration', () {
      var state = stateWithSnapshot(
        json: snapshotJson(
          version: 7,
          elapsedSeconds: 118,
          currentTrack: trackJson(durationSec: 120),
        ),
      );
      state = advanceRoomClock(state, 1);
      expect(state.snapshot!.elapsedSeconds, 119);
      expect(state.snapshot!.version, 7);

      state = advanceRoomClock(state, 5);
      expect(state.snapshot!.elapsedSeconds, 120);

      state = advanceRoomClock(state, 50);
      expect(state.snapshot!.elapsedSeconds, 120);
    });

    test('does not advance elapsed while paused, dj_holding or idle', () {
      for (final playback in <String>['paused', 'dj_holding', 'idle']) {
        final state = stateWithSnapshot(
          json: snapshotJson(playbackState: playback, elapsedSeconds: 40),
        );
        final next = advanceRoomClock(state, 3);
        expect(next.snapshot!.elapsedSeconds, 40, reason: playback);
      }
    });

    test('decreases generation ETA every tick and never below zero', () {
      final snapshot = snapshotJson(
        generationQueue: <Map<String, dynamic>>[
          requestJson(id: 'req-1', etaSeconds: 42),
          requestJson(id: 'req-2', etaSeconds: 1),
          requestJson(id: 'req-3', etaSeconds: null),
          requestJson(id: 'req-4', etaSeconds: 0),
        ],
      );
      final state = stateWithSnapshot(json: snapshot);
      final next = advanceRoomClock(state, 3);
      final queue = next.snapshot!.generationQueue;
      expect(queue[0].etaSeconds, 39);
      expect(queue[1].etaSeconds, 0);
      expect(queue[2].etaSeconds, isNull);
      expect(queue[3].etaSeconds, 0);

      final again = advanceRoomClock(next, 500);
      expect(again.snapshot!.generationQueue[0].etaSeconds, 0);
      expect(again.snapshot!.generationQueue[1].etaSeconds, 0);
    });

    test('non-positive delta and missing snapshot are no-ops', () {
      final state = stateWithSnapshot(json: snapshotJson(elapsedSeconds: 5));
      expect(identical(advanceRoomClock(state, 0), state), isTrue);
      expect(identical(advanceRoomClock(state, -2), state), isTrue);
      expect(
        identical(advanceRoomClock(RoomState.initial, 5), RoomState.initial),
        isTrue,
      );
    });

    test('state copyWith clearError and request selectors', () {
      final state = stateWithSnapshot(version: 3).copyWith(error: 'boom');
      expect(state.error, 'boom');
      expect(state.copyWith(clearError: true).error, isNull);
      expect(state.copyWith(selectedTab: 2).selectedTab, 2);
      expect(state.playbackState, PlaybackState.playing);
      expect(state.connectionStatus, ConnectionPhase.connecting);
    });
  });
}
