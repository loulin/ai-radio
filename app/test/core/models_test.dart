import 'package:ai_radio/src/core/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  group('TrackDto', () {
    test('parses track_no, timestamps and nullable fields', () {
      final json = trackJson(trackNo: 104);
      json['unknown_extension'] = 'ignored';
      final track = TrackDto.fromJson(json);

      expect(track.id, 'track-current');
      expect(track.trackNo, 104);
      expect(track.stationId, 'station-1');
      expect(track.title, '雨夜末班车');
      expect(track.caption, '城市民谣');
      expect(track.lyrics, isNull);
      expect(track.vocalStyle, '轻柔女声');
      expect(track.language, 'zh');
      expect(track.tags, ['民谣', '雨夜']);
      expect(track.durationSec, 120);
      expect(track.bpm, 82);
      expect(track.musicalKey, 'C major');
      expect(track.audioStatus, TrackAudioStatus.available);
      expect(track.storageKey, 'tracks/track-current.mp3');
      expect(track.isPinned, isFalse);
      expect(track.playCount, 3);
      expect(track.lastPlayedAt, DateTime.utc(2026, 12, 15, 10));
      expect(track.createdAt, DateTime.utc(2026, 12, 15, 9));
    });

    test('accepts numeric strings and fractional duration_sec', () {
      final json = trackJson()
        ..['track_no'] = '104'
        ..['duration_sec'] = '125.00'
        ..['play_count'] = '3'
        ..['bpm'] = '82';
      expect(TrackDto.fromJson(json).trackNo, 104);
      expect(TrackDto.fromJson(json).durationSec, 125);
      expect(TrackDto.fromJson(json).playCount, 3);
      expect(TrackDto.fromJson(json).bpm, 82);

      final fractional = trackJson()..['duration_sec'] = 125.42;
      expect(TrackDto.fromJson(fractional).durationSec, 125);
    });

    test('all audio status values parse and invalid enum throws', () {
      expect(
        TrackDto.fromJson(trackJson(audioStatus: 'pending')).audioStatus,
        TrackAudioStatus.pending,
      );
      expect(
        TrackDto.fromJson(trackJson(audioStatus: 'evicted')).audioStatus,
        TrackAudioStatus.evicted,
      );
      expect(
        () => TrackDto.fromJson(trackJson(audioStatus: 'missing')),
        throwsFormatException,
      );
    });

    test('missing / wrongly typed fields throw FormatException', () {
      final missingTrackNo = trackJson()..remove('track_no');
      expect(() => TrackDto.fromJson(missingTrackNo), throwsFormatException);

      final nullTags = trackJson()..['tags'] = null;
      expect(() => TrackDto.fromJson(nullTags), throwsFormatException);

      final badPlayCount = trackJson()..['play_count'] = 'many';
      expect(() => TrackDto.fromJson(badPlayCount), throwsFormatException);

      final badDate = trackJson()..['created_at'] = 'not-a-date';
      expect(() => TrackDto.fromJson(badDate), throwsFormatException);

      expect(() => TrackDto.fromJson(null), throwsFormatException);
    });
  });

  group('RoomSnapshotDto', () {
    test('parses the full snapshot and preserves track_no', () {
      final snapshot = RoomSnapshotDto.fromJson(
        snapshotJson(version: 7, listenerCount: 1284),
      );
      expect(snapshot.id, 'room-1');
      expect(snapshot.slug, 'main');
      expect(snapshot.mode, RoomMode.public);
      expect(snapshot.version, 7);
      expect(snapshot.station.name, 'Midnight FM');
      expect(snapshot.playbackState, PlaybackState.playing);
      expect(snapshot.currentTrack!.trackNo, 104);
      expect(snapshot.nextTrack!.id, 'track-next');
      expect(snapshot.currentItemType, PlayQueueItemType.requested);
      expect(snapshot.elapsedSeconds, 10);
      expect(snapshot.playQueue, hasLength(1));
      expect(snapshot.playQueue.first.track.id, 'track-next');
      expect(snapshot.generationQueue, hasLength(1));
      expect(snapshot.generationQueue.first.etaSeconds, 42);
      expect(snapshot.mic.holderSessionId, isNull);
      expect(snapshot.listenerCount, 1284);
    });

    test('allows null current/next and empty arrays', () {
      final json = snapshotJson()
        ..['current_track'] = null
        ..['next_track'] = null
        ..['current_item_type'] = null
        ..['playback_started_at'] = null
        ..['play_queue'] = <Object>[]
        ..['generation_queue'] = <Object>[];
      final snapshot = RoomSnapshotDto.fromJson(json);
      expect(snapshot.currentTrack, isNull);
      expect(snapshot.nextTrack, isNull);
      expect(snapshot.currentItemType, isNull);
      expect(snapshot.playbackStartedAt, isNull);
      expect(snapshot.playQueue, isEmpty);
      expect(snapshot.generationQueue, isEmpty);
    });

    test('rejects missing fields, null arrays and invalid enums', () {
      final missingVersion = snapshotJson()..remove('version');
      expect(
        () => RoomSnapshotDto.fromJson(missingVersion),
        throwsFormatException,
      );

      final nullQueue = snapshotJson()..['play_queue'] = null;
      expect(() => RoomSnapshotDto.fromJson(nullQueue), throwsFormatException);

      final badState = snapshotJson()..['playback_state'] = 'singing';
      expect(() => RoomSnapshotDto.fromJson(badState), throwsFormatException);

      final badMode = snapshotJson()..['mode'] = 'secret';
      expect(() => RoomSnapshotDto.fromJson(badMode), throwsFormatException);

      final badMic = snapshotJson()..['mic'] = null;
      expect(() => RoomSnapshotDto.fromJson(badMic), throwsFormatException);
    });

    test('accepts numeric strings for integer fields', () {
      final json = snapshotJson()
        ..['version'] = '7'
        ..['elapsed_seconds'] = '10'
        ..['listener_count'] = '1284'
        ..['unknown'] = true;
      final snapshot = RoomSnapshotDto.fromJson(json);
      expect(snapshot.version, 7);
      expect(snapshot.elapsedSeconds, 10);
      expect(snapshot.listenerCount, 1284);
    });

    test(
      'copyWith can clear nullable fields and replaceTrack rewrites copies',
      () {
        final snapshot = RoomSnapshotDto.fromJson(snapshotJson());
        final cleared = snapshot.copyWith(
          currentTrack: null,
          nextTrack: null,
          playbackStartedAt: null,
          version: 9,
        );
        expect(cleared.currentTrack, isNull);
        expect(cleared.nextTrack, isNull);
        expect(cleared.playbackStartedAt, isNull);
        expect(cleared.version, 9);
        expect(cleared.playQueue, snapshot.playQueue);

        final updated = snapshot.currentTrack!.copyWith(isPinned: true);
        final replaced = snapshot.replaceTrack(updated);
        expect(replaced.currentTrack!.isPinned, isTrue);
        expect(replaced.nextTrack!.isPinned, isFalse);
        expect(replaced.playQueue.first.track.isPinned, isFalse);
      },
    );

    test('mic state reports active leases only before expiry', () {
      final mic = MicStateDto.fromJson({
        'holder_session_id': 'session-1',
        'expires_at': '2026-12-16T00:01:30.000Z',
      });
      expect(mic.isOccupiedAt(DateTime.utc(2026, 12, 16, 0, 1)), isTrue);
      expect(mic.isOccupiedAt(DateTime.utc(2026, 12, 16, 0, 2)), isFalse);
      expect(
        mic.isHeldBy('session-1', DateTime.utc(2026, 12, 16, 0, 1)),
        isTrue,
      );
      expect(mic.isHeldBy('other', DateTime.utc(2026, 12, 16, 0, 1)), isFalse);
      expect(() => MicStateDto.fromJson({}), throwsFormatException);
    });
  });

  group('request and queue DTOs', () {
    test(
      'SongRequestDto parses all fields and copyWith clears nullable fields',
      () {
        final request = SongRequestDto.fromJson(
          requestJson(resultTrackId: 'track-1'),
        );
        expect(request.id, 'req-1');
        expect(request.roomId, 'room-1');
        expect(request.requesterSessionId, 'session-1');
        expect(request.sourceType, RequestSourceType.text);
        expect(request.waitPolicy, WaitPolicy.wait);
        expect(request.status, SongRequestStatus.queued);
        expect(request.queuePosition, 1);
        expect(request.etaSeconds, 42);
        expect(request.resultTrackId, 'track-1');
        expect(request.isActive, isTrue);
        expect(request.isOwnedBy('session-1'), isTrue);

        final updated = request.copyWith(status: SongRequestStatus.generating);
        expect(updated.status, SongRequestStatus.generating);
        expect(updated.etaSeconds, 42);

        final cleared = updated.copyWith(etaSeconds: null, resultTrackId: null);
        expect(cleared.etaSeconds, isNull);
        expect(cleared.resultTrackId, isNull);

        final invalid = requestJson()..['wait_policy'] = 'later';
        expect(() => SongRequestDto.fromJson(invalid), throwsFormatException);

        final invalidSource = requestJson()..['source_type'] = 'telepathy';
        expect(
          () => SongRequestDto.fromJson(invalidSource),
          throwsFormatException,
        );
      },
    );

    test('PlayQueueItemDto parses and exposes server position', () {
      final item = PlayQueueItemDto.fromJson(
        queueItemJson(position: 2, itemType: 'cached_fallback'),
      );
      expect(item.track.trackNo, 105);
      expect(item.position, 2);
      expect(item.itemType, PlayQueueItemType.cachedFallback);
      expect(item.status, PlayQueueItemStatus.queued);
      expect(item.songRequestId, 'req-1');
      expect(
        item
            .copyWith(track: item.track.copyWith(isPinned: true))
            .track
            .isPinned,
        isTrue,
      );
    });

    test('enum wire values round-trip', () {
      for (final value in PlaybackState.values) {
        expect(PlaybackState.parse(value.wire, 'x'), value);
      }
      for (final value in SongRequestStatus.values) {
        expect(SongRequestStatus.parse(value.wire, 'x'), value);
      }
      for (final value in DjState.values) {
        expect(DjState.parse(value.wire, 'x'), value);
      }
      for (final value in WaitPolicy.values) {
        expect(WaitPolicy.parse(value.wire, 'x'), value);
      }
      expect(() => PlaybackState.parse('nope', 'x'), throwsFormatException);
      expect(() => WaitPolicy.parse(null, 'x'), throwsFormatException);
    });
  });

  group('REST response DTOs', () {
    test('CreateSongRequestResponse parses queued and cache_hit shapes', () {
      final queued = CreateSongRequestResponse.fromJson(
        createQueuedResponseJson(),
      );
      expect(queued.outcome, CreateSongRequestOutcome.queued);
      expect(queued.request!.id, 'req-1');
      expect(queued.reusedTrack, isNull);
      expect(queued.similarTracks, hasLength(1));
      expect(queued.similarTracks.first.trackNo, 106);
      expect(queued.radioStateBrief!.generationQueueLength, 1);
      expect(queued.radioStateBrief!.nextEtaSeconds, 42);

      final cacheHit = CreateSongRequestResponse.fromJson(
        createCacheHitResponseJson(),
      );
      expect(cacheHit.outcome, CreateSongRequestOutcome.cacheHit);
      expect(cacheHit.request, isNull);
      expect(cacheHit.reusedTrack!.trackNo, 99);
      expect(cacheHit.similarTracks, isEmpty);
      expect(cacheHit.radioStateBrief, isNull);

      final invalid = createQueuedResponseJson()..['outcome'] = 'free';
      expect(
        () => CreateSongRequestResponse.fromJson(invalid),
        throwsFormatException,
      );

      final missingSimilar = createQueuedResponseJson()
        ..remove('similar_tracks');
      expect(
        () => CreateSongRequestResponse.fromJson(missingSimilar),
        throwsFormatException,
      );
    });

    test('SetWaitPolicyResponse accepts optional request and fallback', () {
      final response = SetWaitPolicyResponse.fromJson({
        'request': requestJson(waitPolicy: 'old_first'),
        'fallback_track': trackJson(id: 'fallback'),
      });
      expect(response.request!.waitPolicy, WaitPolicy.oldFirst);
      expect(response.fallbackTrack!.id, 'fallback');

      final docsShape = SetWaitPolicyResponse.fromJson({
        'fallback_track': null,
      });
      expect(docsShape.request, isNull);
      expect(docsShape.fallbackTrack, isNull);

      expect(
        () => SetWaitPolicyResponse.fromJson({'fallback_track': 'oops'}),
        throwsFormatException,
      );
    });

    test('TrackListResponse, PlayCachedResponse, MicLease and OkResponse', () {
      final list = TrackListResponse.fromJson({
        'items': [trackJson(trackNo: 104), trackJson(trackNo: 105)],
        'total': 2,
        'extra': 'ignored',
      });
      expect(list.items, hasLength(2));
      expect(list.total, 2);

      final cached = PlayCachedResponse.fromJson({
        'track': trackJson(),
        'inserted_as': 'playing',
      });
      expect(cached.insertedAs, PlayCachedInsertedAs.playing);
      expect(
        () => PlayCachedResponse.fromJson({
          'track': trackJson(),
          'inserted_as': 'later',
        }),
        throwsFormatException,
      );

      final lease = MicLeaseDto.fromJson({
        'mic_lease_token': 'token-1',
        'expires_at': '2026-12-16T00:01:30.000Z',
        'room_id': 'room-1',
      });
      expect(lease.micLeaseToken, 'token-1');
      expect(lease.roomId, 'room-1');
      expect(lease.expiresAt, DateTime.utc(2026, 12, 16, 0, 1, 30));

      expect(OkResponse.fromJson({'ok': true}).ok, isTrue);
      expect(() => OkResponse.fromJson({'ok': 'yes'}), throwsFormatException);
      expect(
        () => MicLeaseDto.fromJson({'mic_lease_token': 'x'}),
        throwsFormatException,
      );
    });
  });
}
