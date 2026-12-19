import 'dart:async';

import 'package:ai_radio/src/app/app_config.dart';
import 'package:ai_radio/src/app/radio_app.dart';
import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/audio/audio.dart';
import 'package:ai_radio/src/core/mic/mic.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/core/session/session_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../core/fixtures.dart';

/// Phone-sized viewport used by the shell integration tests.
const Size shellViewport = Size(393, 852);

/// Anonymous session used by these tests. It differs from the fixture request
/// owner (`session-1`) so shell pages treat fixture content as someone else's.
const String shellSessionId = 'session-shell-qa';

final AppConfig shellAppConfig = AppConfig(
  controlBaseUri: Uri.parse('http://127.0.0.1:3300'),
  mediaBaseUri: Uri.parse('http://127.0.0.1:3310'),
  roomSlug: 'main',
);

final DateTime shellClock = DateTime.utc(2026, 12, 16, 12);

/// A connected, playing room with empty queues so every tab has a calm state.
RoomSnapshotDto shellSnapshot() => RoomSnapshotDto.fromJson(
  snapshotJson(
    version: 5,
    elapsedSeconds: 10,
    listenerCount: 1284,
    playQueue: const <Map<String, dynamic>>[],
    generationQueue: const <Map<String, dynamic>>[],
  ),
);

RoomState shellRoomState({int selectedTab = 0}) => RoomState(
  snapshot: shellSnapshot(),
  connection: ConnectionPhase.connected,
  djState: DjState.speaking,
  djTranscript: '今晚陪你听雨。',
  selectedTab: selectedTab,
);

class ShellAudioPlaybackPort implements AudioPlaybackPort {
  final StreamController<AudioPlaybackStatus> _status =
      StreamController<AudioPlaybackStatus>.broadcast();
  final List<Uri> startedUris = <Uri>[];
  final List<bool> muteCalls = <bool>[];
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  bool? muted;

  @override
  int bufferedMillis = 0;

  @override
  Stream<AudioPlaybackStatus> get status => _status.stream;

  @override
  Future<void> start(Uri listenUri) async {
    startCalls++;
    startedUris.add(listenUri);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> setMuted(bool muted) async {
    muteCalls.add(muted);
    this.muted = muted;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (!_status.isClosed) await _status.close();
  }

  void emit(AudioPlaybackStatus status) {
    if (!_status.isClosed) _status.add(status);
  }
}

class ShellAudioFocusPort implements AudioFocusPort {
  final StreamController<void> _pauseRequests =
      StreamController<void>.broadcast();
  int activateCalls = 0;
  int deactivateCalls = 0;
  int disposeCalls = 0;

  @override
  Stream<void> get pauseRequests => _pauseRequests.stream;

  @override
  Future<void> activate() async {
    activateCalls++;
  }

  @override
  Future<void> deactivate() async {
    deactivateCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (!_pauseRequests.isClosed) await _pauseRequests.close();
  }
}

/// Minimal live RoomController: no initial GET, no socket, no ticker.
class ShellRoomController extends RoomController {
  ShellRoomController(this._initial);

  final RoomState _initial;
  int refreshCalls = 0;
  final List<int> selectTabCalls = <int>[];

  @override
  RoomState build() => _initial;

  @override
  Future<void> refresh() async {
    refreshCalls++;
  }

  @override
  void selectTab(int index) {
    selectTabCalls.add(index);
    state = state.copyWith(selectedTab: index);
  }
}

/// RadioApi double for the LibraryController that LibraryPage creates eagerly.
class ShellRadioApi extends RadioApi {
  ShellRadioApi()
    : super(
        controlBaseUri: shellAppConfig.controlBaseUri,
        sessionId: shellSessionId,
        roomSlug: shellAppConfig.roomSlug,
      );

  int listTracksCalls = 0;

  @override
  Future<TrackListResponse> listTracks({
    String? query,
    TrackAudioStatus? audioStatus,
    bool? pinned,
    int limit = 30,
    int offset = 0,
  }) async {
    listTracksCalls++;
    return TrackListResponse(items: const <TrackDto>[], total: 0);
  }
}

class ShellMicCapture implements MicCapturePort {
  int permissionRequests = 0;
  int stopCalls = 0;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return false;
  }

  @override
  Stream<List<int>> startPcm16kMono() => const Stream<List<int>>.empty();

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}
}

Future<MicUplinkConnection> _unusedMicUplink(Uri uri) {
  throw StateError('shell tests never acquire a microphone uplink');
}

/// Everything a shell test needs: fakes, overrides and the RadioApp pump.
class ShellHarness {
  ShellHarness({RoomState? initial})
    : room = ShellRoomController(initial ?? shellRoomState());

  final ShellRoomController room;
  final ShellAudioPlaybackPort playback = ShellAudioPlaybackPort();
  final ShellAudioFocusPort focus = ShellAudioFocusPort();
  final ShellRadioApi api = ShellRadioApi();
  final ShellMicCapture capture = ShellMicCapture();

  List<Override> get overrides => <Override>[
    roomControllerProvider.overrideWith(() => room),
    audioPlaybackPortProvider.overrideWithValue(playback),
    audioFocusPortProvider.overrideWithValue(focus),
    audioListenUriProvider.overrideWithValue(
      Uri.parse('ws://127.0.0.1:4040/listen'),
    ),
    audioRetryPolicyProvider.overrideWithValue(
      const AudioRetryPolicy(
        initialDelay: Duration(milliseconds: 2),
        maxDelay: Duration(milliseconds: 8),
      ),
    ),
    radioApiProvider.overrideWith((Ref ref) async => api),
    appConfigProvider.overrideWithValue(shellAppConfig),
    micCaptureProvider.overrideWithValue(capture),
    micUplinkConnectorProvider.overrideWithValue(_unusedMicUplink),
    micNowProvider.overrideWithValue(() => shellClock),
    clientSessionIdProvider.overrideWithValue(
      AsyncData<String>(shellSessionId),
    ),
  ];

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(shellViewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        key: ObjectKey(this),
        overrides: overrides,
        child: const RadioApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(RadioApp)));
}
