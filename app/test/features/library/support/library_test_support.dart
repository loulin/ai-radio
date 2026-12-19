import 'dart:async';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:dio/dio.dart';

/// One recorded GET /tracks call.
class LibraryListRequest {
  const LibraryListRequest({
    required this.query,
    required this.audioStatus,
    required this.pinned,
    required this.limit,
    required this.offset,
  });

  final String? query;
  final TrackAudioStatus? audioStatus;
  final bool? pinned;
  final int limit;
  final int offset;
}

typedef ListTracksHandler =
    Future<TrackListResponse> Function(LibraryListRequest request);

TrackDto libraryTrack({
  String id = 'track-1',
  int trackNo = 104,
  String title = '雨夜末班车',
  String caption = '城市民谣',
  TrackAudioStatus audioStatus = TrackAudioStatus.available,
  bool isPinned = false,
  int durationSec = 120,
  int playCount = 3,
}) {
  return TrackDto.fromJson(<String, dynamic>{
    'id': id,
    'track_no': trackNo,
    'station_id': 'station-1',
    'title': title,
    'caption': caption,
    'lyrics': null,
    'vocal_style': '轻柔女声',
    'language': 'zh',
    'tags': <String>['雨夜'],
    'duration_sec': durationSec,
    'bpm': 82,
    'musical_key': 'C major',
    'audio_status': audioStatus.wire,
    'storage_key': 'tracks/$id.mp3',
    'is_pinned': isPinned,
    'play_count': playCount,
    'last_played_at': '2026-12-15T10:00:00.000Z',
    'created_at': '2026-12-15T09:00:00.000Z',
  });
}

CreateSongRequestResponse regenerateTicket({
  CreateSongRequestOutcome outcome = CreateSongRequestOutcome.queued,
  int? queuePosition = 2,
  int? etaSeconds = 130,
}) {
  final SongRequestDto? request = outcome == CreateSongRequestOutcome.queued
      ? SongRequestDto.fromJson(<String, dynamic>{
          'id': 'req-regenerate',
          'room_id': 'room-1',
          'requester_session_id': 'test-session-id',
          'source_type': 'regenerate',
          'prompt': '城市民谣',
          'lyrics': null,
          'vocal_style': null,
          'language': 'zh',
          'target_duration_sec': 120,
          'wait_policy': 'wait',
          'status': 'queued',
          'priority': 90,
          'queue_position': queuePosition,
          'eta_seconds': etaSeconds,
          'result_track_id': null,
          'created_at': '2026-12-15T10:01:00.000Z',
        })
      : null;
  return CreateSongRequestResponse(
    outcome: outcome,
    request: request,
    reusedTrack: null,
    similarTracks: const <TrackDto>[],
    radioStateBrief: null,
  );
}

/// Scriptable in-memory RadioApi for library tests. No network is used.
class FakeLibraryApi extends RadioApi {
  FakeLibraryApi({this.listHandler})
    : super(
        controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
        sessionId: 'test-session-id',
        roomSlug: 'main',
        dio: Dio(),
      );

  ListTracksHandler? listHandler;

  final List<LibraryListRequest> listRequests = <LibraryListRequest>[];
  final Map<String, TrackDto> catalog = <String, TrackDto>{};

  int playCalls = 0;
  final List<String> playTrackIds = <String>[];
  Object? playError;

  int pinCalls = 0;
  final List<(String, bool)> pinRequests = <(String, bool)>[];
  Object? pinError;

  int regenerateCalls = 0;
  final List<String> regenerateTrackIds = <String>[];
  Object? regenerateError;
  CreateSongRequestResponse? regenerateResponse;

  @override
  Future<TrackListResponse> listTracks({
    String? query,
    TrackAudioStatus? audioStatus,
    bool? pinned,
    int limit = 30,
    int offset = 0,
  }) {
    final LibraryListRequest request = LibraryListRequest(
      query: query,
      audioStatus: audioStatus,
      pinned: pinned,
      limit: limit,
      offset: offset,
    );
    listRequests.add(request);
    final ListTracksHandler? handler = listHandler;
    if (handler != null) return handler(request);
    return Future<TrackListResponse>.value(
      TrackListResponse(items: const <TrackDto>[], total: 0),
    );
  }

  @override
  Future<PlayCachedResponse> playCached(String trackId) async {
    playCalls++;
    playTrackIds.add(trackId);
    final Object? error = playError;
    if (error != null) throw error;
    final TrackDto track = catalog[trackId] ?? libraryTrack(id: trackId);
    return PlayCachedResponse(
      track: track,
      insertedAs: PlayCachedInsertedAs.playing,
    );
  }

  @override
  Future<TrackDto> setTrackPinned(String trackId, bool isPinned) async {
    pinCalls++;
    pinRequests.add((trackId, isPinned));
    final Object? error = pinError;
    if (error != null) throw error;
    final TrackDto current = catalog[trackId] ?? libraryTrack(id: trackId);
    final TrackDto updated = current.copyWith(isPinned: isPinned);
    catalog[trackId] = updated;
    return updated;
  }

  @override
  Future<CreateSongRequestResponse> regenerateTrack(String trackId) async {
    regenerateCalls++;
    regenerateTrackIds.add(trackId);
    final Object? error = regenerateError;
    if (error != null) throw error;
    return regenerateResponse ?? regenerateTicket();
  }
}

/// Room controller double that never opens a socket or timer and routes the
/// three room actions to [api].
class FakeLibraryRoomController extends RoomController {
  FakeLibraryRoomController(this.api);

  final FakeLibraryApi api;
  int? selectedTabIndex;

  @override
  RoomState build() => const RoomState();

  @override
  Future<PlayCachedResponse> playCached(String trackId) =>
      api.playCached(trackId);

  @override
  Future<TrackDto> pin(String trackId, bool isPinned) =>
      api.setTrackPinned(trackId, isPinned);

  @override
  Future<CreateSongRequestResponse> regenerate(String trackId) =>
      api.regenerateTrack(trackId);

  @override
  void selectTab(int index) {
    selectedTabIndex = index;
  }
}
