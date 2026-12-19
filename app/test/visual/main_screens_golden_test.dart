// Visual QA baselines for the five primary screens at a 393×852, DPR 1 phone.
//
// The four tab screens render inside the real RadioShell (shared shell chrome
// and bottom navigation); LivePage is a full-screen route with its own Scaffold.
// Real bundled fonts are loaded with loadRadioFonts, fixtures are local, and
// animations are disabled so the captured bytes are stable.
//
// Regenerate intentionally changed baselines with:
//   flutter test --update-goldens test/visual
//
import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/audio/audio_controller.dart';
import 'package:ai_radio/src/core/mic/mic.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/core/session/session_providers.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/library/library_page.dart';
import 'package:ai_radio/src/features/live/live_page.dart';
import 'package:ai_radio/src/features/on_air/on_air_page.dart';
import 'package:ai_radio/src/features/shell/radio_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../core/fixtures.dart';
import 'support/visual_screen_support.dart';

const String _visualSession = 'visual-session';

List<Override> _shellOverrides({
  required RoomState room,
  required RadioApi api,
  AudioState audio = AudioState.initial,
}) {
  return <Override>[
    roomControllerProvider.overrideWith(() => VisualRoomController(room)),
    audioControllerProvider.overrideWith(() => VisualAudioController(audio)),
    radioApiProvider.overrideWith((Ref ref) async => api),
    clientSessionIdProvider.overrideWithValue(
      AsyncData<String>(_visualSession),
    ),
  ];
}

Map<String, dynamic> _queueTrack({
  required String id,
  required int trackNo,
  required String title,
  required String caption,
  int durationSec = 120,
}) {
  final Map<String, dynamic> json = trackJson(
    id: id,
    trackNo: trackNo,
    title: title,
    durationSec: durationSec,
  );
  json['caption'] = caption;
  return json;
}

Future<void> _expectGolden(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull);
  expect(tester.getSize(find.byKey(visualGoldenBoundaryKey)), visualViewport);
  await expectLater(
    find.byKey(visualGoldenBoundaryKey),
    matchesGoldenFile('goldens/$name'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  testWidgets('01 直播 · playing snapshot + local listening', (
    WidgetTester tester,
  ) async {
    final RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(
      snapshotJson(
        version: 3,
        elapsedSeconds: 10,
        listenerCount: 1284,
        playbackState: 'playing',
        currentTrack: trackJson(trackNo: 104, title: '雨夜末班车'),
        nextTrack: trackJson(
          id: 'track-next',
          trackNo: 105,
          title: '夜行列车',
          durationSec: 95,
        ),
      ),
    );
    final RoomState room = RoomState(
      snapshot: snapshot,
      connection: ConnectionPhase.connected,
      djState: DjState.speaking,
      djTranscript: '今晚陪你听雨。',
      selectedTab: 0,
    );

    await pumpVisualScreen(
      tester,
      home: const RadioShell(),
      overrides: _shellOverrides(
        room: room,
        api: VisualLibraryApi(),
        audio: const AudioState(phase: AudioPhase.listening),
      ),
    );

    expect(find.byType(OnAirPage), findsOneWidget);
    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.text('暂停收听'), findsOneWidget);
    await _expectGolden(tester, '01_on_air_playing.png');
  });

  testWidgets('02 点歌 · empty prompt on the paper surface', (
    WidgetTester tester,
  ) async {
    final RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(
      snapshotJson(version: 4, generationQueue: const <Map<String, dynamic>>[]),
    );
    final RoomState room = RoomState(
      snapshot: snapshot,
      connection: ConnectionPhase.connected,
      selectedTab: 1,
    );

    await pumpVisualScreen(
      tester,
      home: const RadioShell(),
      overrides: _shellOverrides(room: room, api: VisualLibraryApi()),
    );

    expect(find.text('把此刻，\n说成一首歌。'), findsOneWidget);
    expect(find.text('从这些声音开始'), findsOneWidget);
    expect(find.text('请她唱这一首'), findsOneWidget);
    expect(
      find.text('AI 主播暖暖会据此生成歌曲；\n点歌内容会显示在公开歌单中，请勿填写敏感信息。'),
      findsOneWidget,
    );
    await _expectGolden(tester, '02_request_empty.png');
  });

  testWidgets('03 连麦 · onMic while the DJ is listening', (
    WidgetTester tester,
  ) async {
    final RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(
      snapshotJson(version: 2),
    );
    final RoomState room = RoomState(
      snapshot: snapshot,
      connection: ConnectionPhase.connected,
      djState: DjState.listening,
      djTranscript: '窗外的雨好像小了。',
    );
    const MicState mic = MicState(
      status: MicStatus.onMic,
      gain: 0.8,
      remaining: Duration(seconds: 90),
      djState: DjState.listening,
      transcript: '窗外的雨好像小了。',
    );

    await pumpVisualScreen(
      tester,
      home: const LivePage(),
      overrides: <Override>[
        roomControllerProvider.overrideWith(() => VisualRoomController(room)),
        micControllerProvider.overrideWith(() => VisualMicController(mic)),
        clientSessionIdProvider.overrideWithValue(
          AsyncData<String>(_visualSession),
        ),
      ],
    );

    expect(find.text('正在听你说'), findsOneWidget);
    expect(find.text('窗外的雨好像小了。'), findsOneWidget);
    expect(find.text('结束连麦 · 01:30'), findsOneWidget);
    expect(find.text('话筒 80%'), findsOneWidget);
    await _expectGolden(tester, '03_live_listening.png');
  });

  testWidgets('04 歌单 · populated play queue + own queued request', (
    WidgetTester tester,
  ) async {
    final RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(
      snapshotJson(
        version: 5,
        playQueue: <Map<String, dynamic>>[
          queueItemJson(
            id: 'play-1',
            track: _queueTrack(
              id: 'track-1',
              trackNo: 104,
              title: '雨夜末班车',
              caption: '城市民谣',
            ),
            itemType: 'replay',
            position: 10,
          ),
          queueItemJson(
            id: 'play-2',
            track: _queueTrack(
              id: 'track-2',
              trackNo: 106,
              title: '凌晨三点的便利店',
              caption: 'Lo-Fi',
              durationSec: 65,
            ),
            itemType: 'autofill',
            position: 20,
          ),
        ],
        generationQueue: <Map<String, dynamic>>[
          requestJson(
            id: 'req-own',
            status: 'queued',
            requesterSessionId: _visualSession,
            queuePosition: 1,
            etaSeconds: 42,
            prompt: '雨夜里的一首城市民谣',
            waitPolicy: 'wait',
          ),
          requestJson(
            id: 'req-other',
            status: 'queued',
            requesterSessionId: 'other-session',
            queuePosition: 2,
            etaSeconds: 130,
            prompt: '给还没熄灯的人，一段温柔的钢琴',
          ),
          requestJson(
            id: 'req-generating',
            status: 'generating',
            requesterSessionId: _visualSession,
            queuePosition: 3,
            etaSeconds: 240,
            prompt: '一首正在成形的歌',
          ),
        ],
      ),
    );
    final RoomState room = RoomState(
      snapshot: snapshot,
      connection: ConnectionPhase.connected,
      selectedTab: 2,
    );

    await pumpVisualScreen(
      tester,
      home: const RadioShell(),
      overrides: _shellOverrides(room: room, api: VisualLibraryApi()),
    );

    expect(find.text('将响起 2 首 · 正在成形 3 首'), findsOneWidget);
    expect(find.text('雨夜里的一首城市民谣'), findsOneWidget);
    expect(find.text('一首正在成形的歌'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('queue-policy-wait-req-own')),
      findsOneWidget,
    );
    await _expectGolden(tester, '04_queue_has_items.png');
  });

  testWidgets('05 曲库 · first page has data', (WidgetTester tester) async {
    final VisualLibraryApi api = VisualLibraryApi(
      items: <TrackDto>[
        visualTrack(
          id: 'lib-rain',
          trackNo: 104,
          title: '雨夜末班车',
          caption: '城市民谣',
          durationSec: 120,
          playCount: 3,
        ),
        visualTrack(
          id: 'lib-store',
          trackNo: 106,
          title: '凌晨三点的便利店',
          caption: 'Lo-Fi',
          durationSec: 96,
          playCount: 7,
        ),
        visualTrack(
          id: 'lib-harbor',
          trackNo: 110,
          title: '港口的最后一盏灯',
          caption: '温柔木吉他',
          durationSec: 145,
          playCount: 5,
          isPinned: true,
        ),
        visualTrack(
          id: 'lib-tape',
          trackNo: 7,
          title: '旧磁带',
          caption: '',
          durationSec: 75,
          audioStatus: TrackAudioStatus.evicted,
        ),
      ],
      total: 24,
    );
    final RoomState room = RoomState(
      snapshot: RoomSnapshotDto.fromJson(
        snapshotJson(
          version: 6,
          generationQueue: const <Map<String, dynamic>>[],
        ),
      ),
      connection: ConnectionPhase.connected,
      selectedTab: 3,
    );

    await pumpVisualScreen(
      tester,
      home: const RadioShell(),
      overrides: _shellOverrides(room: room, api: api),
    );

    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(LibraryPage)),
    );
    for (int i = 0; i < 40; i++) {
      if (container.read(libraryControllerProvider).tracks.isNotEmpty) break;
      await tester.pump();
    }
    expect(container.read(libraryControllerProvider).tracks, hasLength(4));
    await tester.pumpAndSettle();

    expect(api.listRequests, 1);
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(
      find.byKey(const ValueKey('library-track-lib-rain')),
      findsOneWidget,
    );
    expect(find.text('#104 · 城市民谣 · 02:00\n播过 3 次 · 随时可播'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('library-total'))).data,
      '24',
    );
    await _expectGolden(tester, '05_library_default.png');
  });
}
