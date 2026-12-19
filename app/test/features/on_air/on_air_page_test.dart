import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/audio/audio.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/on_air/on_air_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/fixtures.dart';

class _FakeAudioPlaybackPort implements AudioPlaybackPort {
  final StreamController<AudioPlaybackStatus> _status =
      StreamController<AudioPlaybackStatus>.broadcast();
  final List<Uri> startedUris = <Uri>[];
  final List<bool> muteCalls = <bool>[];
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  bool? muted;
  Object? startFailure;

  @override
  int bufferedMillis = 0;

  @override
  Stream<AudioPlaybackStatus> get status => _status.stream;

  @override
  Future<void> start(Uri listenUri) async {
    startCalls++;
    startedUris.add(listenUri);
    final Object? failure = startFailure;
    if (failure != null) throw failure;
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

class _FakeAudioFocusPort implements AudioFocusPort {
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

/// Minimal in-memory RoomController: no network, no socket, no ticker.
class _FakeRoomController extends RoomController {
  _FakeRoomController(this._initialState);

  final RoomState _initialState;

  int pinCalls = 0;
  String? lastPinTrackId;
  bool? lastPinTarget;
  Object? pinError;
  Completer<void>? pinGate;
  int skipCalls = 0;
  Object? skipError;
  Completer<void>? skipGate;

  @override
  RoomState build() => _initialState;

  void emitState(RoomState next) {
    state = next;
  }

  @override
  Future<TrackDto> pin(String trackId, bool isPinned) async {
    pinCalls++;
    lastPinTrackId = trackId;
    lastPinTarget = isPinned;
    final Completer<void>? gate = pinGate;
    if (gate != null) await gate.future;
    final Object? error = pinError;
    if (error != null) throw error;
    final RoomSnapshotDto? snapshot = state.snapshot;
    if (snapshot == null) throw StateError('pin needs a snapshot');
    final TrackDto? current = snapshot.currentTrack;
    final TrackDto? next = snapshot.nextTrack;
    TrackDto? track;
    if (current != null && current.id == trackId) track = current;
    if (track == null && next != null && next.id == trackId) track = next;
    if (track == null) throw StateError('unknown track: $trackId');
    final TrackDto updated = track.copyWith(isPinned: isPinned);
    state = state.copyWith(snapshot: snapshot.replaceTrack(updated));
    return updated;
  }

  @override
  Future<RoomSnapshotDto> skip() async {
    skipCalls++;
    final Completer<void>? gate = skipGate;
    if (gate != null) await gate.future;
    final Object? error = skipError;
    if (error != null) throw error;
    final RoomSnapshotDto? snapshot = state.snapshot;
    if (snapshot == null) throw StateError('skip needs a snapshot');
    final RoomSnapshotDto updated = snapshot.copyWith(
      version: snapshot.version + 1,
      currentTrack: snapshot.nextTrack,
      nextTrack: null,
      elapsedSeconds: 0,
    );
    if (snapshot.nextTrack != null) {
      state = state.copyWith(snapshot: updated);
    }
    return updated;
  }
}

class _Harness {
  _Harness(RoomState initial) : room = _FakeRoomController(initial);

  final _FakeRoomController room;
  final _FakeAudioPlaybackPort playback = _FakeAudioPlaybackPort();
  final _FakeAudioFocusPort focus = _FakeAudioFocusPort();
}

RoomSnapshotDto _snapshot({
  int version = 3,
  int elapsedSeconds = 10,
  int listenerCount = 1284,
  String title = '雨夜末班车',
  int trackNo = 104,
  bool pinned = false,
  String playbackState = 'playing',
  String? nextTitle = '夜行列车',
  List<Map<String, dynamic>>? generationQueue,
}) {
  final Map<String, dynamic> json = snapshotJson(
    version: version,
    elapsedSeconds: elapsedSeconds,
    listenerCount: listenerCount,
    playbackState: playbackState,
    currentTrack: trackJson(title: title, trackNo: trackNo, isPinned: pinned),
    nextTrack: trackJson(
      id: 'track-next',
      trackNo: 105,
      title: nextTitle ?? '夜行列车',
      durationSec: 95,
    ),
    generationQueue: generationQueue,
  );
  RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(json);
  if (nextTitle == null) snapshot = snapshot.copyWith(nextTrack: null);
  return snapshot;
}

RoomState _connected(
  RoomSnapshotDto snapshot, {
  DjState djState = DjState.speaking,
  String djTranscript = '',
  ConnectionPhase connection = ConnectionPhase.connected,
  String? error,
}) {
  return RoomState(
    snapshot: snapshot,
    connection: connection,
    djState: djState,
    djTranscript: djTranscript,
    error: error,
  );
}

Future<void> _pumpOnAir(
  WidgetTester tester,
  _Harness harness, {
  VoidCallback? onOpenLive,
  bool disableAnimations = true,
  double textScale = 1.0,
  Size size = const Size(393, 852),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      key: ObjectKey(harness),
      overrides: [
        roomControllerProvider.overrideWith(() => harness.room),
        audioPlaybackPortProvider.overrideWithValue(harness.playback),
        audioFocusPortProvider.overrideWithValue(harness.focus),
        audioListenUriProvider.overrideWithValue(
          Uri.parse('ws://127.0.0.1:4040/listen'),
        ),
        audioRetryPolicyProvider.overrideWithValue(
          const AudioRetryPolicy(
            initialDelay: Duration(milliseconds: 2),
            maxDelay: Duration(milliseconds: 8),
          ),
        ),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildRadioTheme(RadioSurface.night),
        builder: (BuildContext context, Widget? child) {
          final MediaQueryData data = MediaQuery.of(context);
          return MediaQuery(
            data: data.copyWith(
              disableAnimations: disableAnimations,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: Scaffold(
          backgroundColor: RadioPalette.night.base,
          body: OnAirPage(onOpenLive: onOpenLive),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _flush(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Finder _iconButton(RadioGlyph glyph) => find.byWidgetPredicate(
  (Widget widget) => widget is LineIconButton && widget.icon == glyph,
);

Finder _inPage(Finder matching) =>
    find.descendant(of: find.byType(OnAirPage), matching: matching);

void main() {
  testWidgets('有快照正常态：顶栏、曲目、声波、控制、暖暖区和 UP NEXT', (WidgetTester tester) async {
    final _Harness harness = _Harness(
      _connected(_snapshot(), djTranscript: '今晚陪你听雨。'),
    );
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('MIDNIGHT FM'), findsOneWidget);
    expect(find.text('ON AIR'), findsOneWidget);
    expect(find.text('1,284 人在听'), findsOneWidget);
    expect(find.text('此刻在播'), findsOneWidget);
    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.textContaining('#104'), findsOneWidget);
    expect(find.textContaining('城市民谣'), findsOneWidget);
    expect(find.textContaining('轻柔女声'), findsOneWidget);
    expect(find.text('00:10'), findsOneWidget);
    expect(find.text('02:00'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('开始收听'), findsOneWidget);
    expect(find.text('下一首'), findsOneWidget);
    expect(find.text('AI 主播 · 暖暖'), findsOneWidget);
    expect(find.text('正在播报'), findsOneWidget);
    expect(find.text('今晚陪你听雨。'), findsOneWidget);
    expect(find.text('连麦'), findsOneWidget);
    expect(find.text('UP NEXT'), findsOneWidget);
    expect(find.text('夜行列车'), findsOneWidget);
    expect(find.text('01:35'), findsOneWidget);
    expect(find.text('正在成形 1 首 · 约 0:42'), findsOneWidget);

    final SignalWave wave = tester.widget(find.byType(SignalWave));
    expect(wave.progress, closeTo(10 / 120, 0.0001));
    expect(wave.showProgressDot, isTrue);

    final AtmosphereBackdrop backdrop = tester.widget(
      find.byType(AtmosphereBackdrop),
    );
    expect(backdrop.surface, RadioSurface.night);
    expect(backdrop.motif, AtmosphereMotif.cityNight);
    expect(_inPage(find.byType(RadioSurfaceScope)), findsOneWidget);
    expect(_inPage(find.byType(Scaffold)), findsNothing);
    expect(_inPage(find.byType(TextBottomNav)), findsNothing);
    final SafeArea safeArea = tester.widget(
      _inPage(find.byType(SafeArea)).first,
    );
    expect(safeArea.top, isTrue);
    expect(safeArea.bottom, isFalse);
  });

  testWidgets('无障碍语义：收藏曲目/开始收听/下一首/连麦，回调缺失时连麦禁用', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness, onOpenLive: () {});
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
      expect(find.bySemanticsLabel('收藏曲目'), findsOneWidget);
      expect(find.bySemanticsLabel('开始收听'), findsOneWidget);
      expect(find.bySemanticsLabel('下一首'), findsOneWidget);
      expect(find.bySemanticsLabel('连麦'), findsOneWidget);

      await _pumpOnAir(tester, harness);
      final SemanticsNode node = tester.getSemantics(
        find.bySemanticsLabel('连麦'),
      );
      expect(node.flagsCollection.isEnabled, Tristate.isFalse);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('loading：显示调频占位、禁用主按钮且不阻塞滚动', (WidgetTester tester) async {
    final _Harness harness = _Harness(RoomState.initial);
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('MIDNIGHT FM'), findsOneWidget);
    expect(find.text('电波正在调频'), findsOneWidget);
    expect(find.text('正在接入'), findsOneWidget);
    expect(find.text('此刻无歌'), findsNothing);
    expect(find.text('--:--'), findsNWidgets(2));
    expect(find.text('正在接入电波'), findsOneWidget);
    expect(find.text('电波接通后显示'), findsOneWidget);
    expect(find.text('AI 主播 · 暖暖'), findsOneWidget);
    expect(find.text('给还没熄灯的窗，一首歌的时间。'), findsOneWidget);
    expect(find.text('UP NEXT'), findsOneWidget);

    final SignalWave wave = tester.widget(find.byType(SignalWave));
    expect(wave.showProgressDot, isFalse);
    expect(wave.animate, isFalse);
    final PlayPauseButton button = tester.widget(find.byType(PlayPauseButton));
    expect(button.onPressed, isNull);
    expect(button.isPlaying, isFalse);
    expect(button.isLoading, isFalse);
    expect(harness.playback.startCalls, 0);
  });

  testWidgets('无 current_track：显示此刻无歌、保留暖暖区并禁用收藏', (WidgetTester tester) async {
    final RoomSnapshotDto snapshot = _snapshot(
      playbackState: 'idle',
      nextTitle: null,
      generationQueue: <Map<String, dynamic>>[],
    ).copyWith(currentTrack: null);
    final _Harness harness = _Harness(_connected(snapshot));
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('此刻无歌'), findsOneWidget);
    expect(find.text('电波正在调频'), findsOneWidget);
    expect(find.byType(SignalWave), findsNothing);
    expect(find.text('--:--'), findsNWidgets(2));
    expect(find.text('AI 主播 · 暖暖'), findsOneWidget);
    expect(find.text('给还没熄灯的窗，一首歌的时间。'), findsOneWidget);
    expect(find.text('UP NEXT'), findsOneWidget);
    expect(find.text('下一首还没定'), findsOneWidget);
    expect(find.textContaining('正在成形'), findsNothing);
    expect(_iconButton(RadioGlyph.heart).evaluate().length, 1);
    final LineIconButton heart = tester.widget(_iconButton(RadioGlyph.heart));
    expect(heart.onPressed, isNull);
    final PlayPauseButton play = tester.widget(find.byType(PlayPauseButton));
    expect(play.onPressed, isNotNull);
  });

  testWidgets('站台暂停显示电台小憩中，仍保留曲目并允许本机开始收听', (WidgetTester tester) async {
    final _Harness harness = _Harness(
      _connected(_snapshot(playbackState: 'paused')),
    );
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('电台小憩中'), findsOneWidget);
    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.text('开始收听'), findsOneWidget);
    expect(find.text('00:10'), findsOneWidget);
    final PlayPauseButton play = tester.widget(find.byType(PlayPauseButton));
    expect(play.onPressed, isNotNull);
    expect(play.isPlaying, isFalse);
  });

  testWidgets('dj_holding 且字幕存在：显示暖暖正在守麦与字幕，无歌曲时不出空标题', (
    WidgetTester tester,
  ) async {
    final RoomSnapshotDto snapshot = _snapshot(
      playbackState: 'dj_holding',
    ).copyWith(currentTrack: null);
    final _Harness harness = _Harness(
      _connected(snapshot, djTranscript: '先陪你聊聊今晚的雨。'),
    );
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('暖暖正在守麦'), findsOneWidget);
    expect(find.text('先陪你聊聊今晚的雨。'), findsOneWidget);
    expect(find.text('给还没熄灯的窗，一首歌的时间。'), findsNothing);
    expect(find.text('此刻无歌'), findsNothing);
    expect(find.text('AI 主播 · 暖暖'), findsOneWidget);
    expect(find.text('连麦'), findsOneWidget);
  });

  testWidgets('重连保留旧曲目并提示正在接回电波，离线错误显示在页面顶部', (WidgetTester tester) async {
    final _Harness harness = _Harness(
      RoomState(
        snapshot: _snapshot(),
        connection: ConnectionPhase.reconnecting,
        djState: DjState.speaking,
      ),
    );
    await _pumpOnAir(tester, harness);

    expect(tester.takeException(), isNull);
    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.textContaining('正在接回电波'), findsOneWidget);
    expect(find.text('此刻在播'), findsOneWidget);

    harness.room.emitState(
      RoomState(
        snapshot: _snapshot(),
        connection: ConnectionPhase.reconnecting,
        djState: DjState.speaking,
        error: '电波暂时走远了，稍后再试。',
      ),
    );
    await tester.pump();
    expect(find.text('雨夜末班车'), findsOneWidget);
    expect(find.textContaining('电波暂时离线'), findsOneWidget);
    expect(find.textContaining('电波暂时走远了，稍后再试。'), findsOneWidget);
  });

  testWidgets('本机未收听：开始收听 → starting 加载禁用 → listening 暂停图标', (
    WidgetTester tester,
  ) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness);

    PlayPauseButton button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isFalse);
    expect(button.isLoading, isFalse);
    expect(button.onPressed, isNotNull);
    expect(button.semanticLabel, '开始收听');
    expect(find.text('开始收听'), findsOneWidget);

    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    expect(harness.playback.startCalls, 1);
    expect(
      harness.playback.startedUris.single.toString(),
      'ws://127.0.0.1:4040/listen',
    );
    expect(harness.focus.activateCalls, 1);
    button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isLoading, isTrue);
    expect(button.onPressed, isNull);
    expect(button.semanticLabel, '正在开始收听');
    expect(find.text('正在开始收听…'), findsOneWidget);

    harness.playback.emit(AudioPlaybackStatus.playing);
    await _flush(tester);
    button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isTrue);
    expect(button.isLoading, isFalse);
    expect(button.onPressed, isNotNull);
    expect(button.semanticLabel, '暂停本机收听');
    expect(find.text('暂停收听'), findsOneWidget);
  });

  testWidgets('点击主按钮暂停与恢复的是本机收听，不改站台状态', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness);

    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    harness.playback.emit(AudioPlaybackStatus.playing);
    await _flush(tester);
    expect(find.text('暂停收听'), findsOneWidget);
    expect(
      tester
          .widget<PlayPauseButton>(find.byType(PlayPauseButton))
          .semanticLabel,
      '暂停本机收听',
    );

    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    expect(harness.playback.muteCalls, <bool>[true]);
    expect(harness.playback.muted, isTrue);
    expect(harness.playback.stopCalls, 0);
    expect(harness.playback.startCalls, 1);
    PlayPauseButton button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isFalse);
    expect(button.isLoading, isFalse);
    expect(button.semanticLabel, '继续收听');
    expect(find.text('继续收听'), findsOneWidget);
    // The station snapshot is untouched: still playing, never API-paused.
    expect(harness.room.state.snapshot!.playbackState, PlaybackState.playing);
    expect(harness.room.pinCalls, 0);
    expect(harness.room.skipCalls, 0);

    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    expect(harness.playback.muteCalls, <bool>[true, false]);
    expect(harness.playback.muted, isFalse);
    button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isTrue);
    expect(button.semanticLabel, '暂停本机收听');
    expect(find.text('暂停收听'), findsOneWidget);
  });

  testWidgets('音频开始失败进入 error，主按钮回到开始收听并可重试', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    harness.playback.startFailure = StateError('platform sink unavailable');
    await _pumpOnAir(tester, harness);

    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    expect(harness.playback.startCalls, 1);
    expect(find.text('开始收听'), findsOneWidget);
    PlayPauseButton button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isFalse);
    expect(button.isLoading, isFalse);
    expect(button.onPressed, isNotNull);
    expect(tester.takeException(), isNull);

    harness.playback.startFailure = null;
    await tester.tap(find.byType(PlayPauseButton));
    await _flush(tester);
    expect(harness.playback.startCalls, 2);
    harness.playback.emit(AudioPlaybackStatus.playing);
    await _flush(tester);
    button = tester.widget(find.byType(PlayPauseButton));
    expect(button.isPlaying, isTrue);
  });

  testWidgets('收藏先禁用再做目标切换：已收藏、已取消收藏，并自动清除提示', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness);

    expect(
      tester.widget<LineIconButton>(_iconButton(RadioGlyph.heart)).active,
      isFalse,
    );
    harness.room.pinGate = Completer<void>();
    await tester.tap(_iconButton(RadioGlyph.heart));
    await tester.pump();
    expect(harness.room.pinCalls, 1);
    expect(harness.room.lastPinTrackId, 'track-current');
    expect(harness.room.lastPinTarget, isTrue);
    // While in flight the heart is locked and a second tap cannot repeat it.
    expect(
      tester.widget<LineIconButton>(_iconButton(RadioGlyph.heart)).onPressed,
      isNull,
    );
    await tester.tap(_iconButton(RadioGlyph.heart), warnIfMissed: false);
    await tester.pump();
    expect(harness.room.pinCalls, 1);

    harness.room.pinGate!.complete();
    await _flush(tester);
    expect(find.text('已收藏，不会被自动清理。'), findsOneWidget);
    expect(
      tester.widget<LineIconButton>(_iconButton(RadioGlyph.heart)).active,
      isTrue,
    );
    expect(harness.room.state.snapshot!.currentTrack!.isPinned, isTrue);

    await tester.pump(const Duration(milliseconds: 2600));
    expect(find.text('已收藏，不会被自动清理。'), findsNothing);

    await tester.tap(_iconButton(RadioGlyph.heart));
    await _flush(tester);
    expect(harness.room.pinCalls, 2);
    expect(harness.room.lastPinTarget, isFalse);
    expect(find.text('已取消收藏。'), findsOneWidget);
    expect(
      tester.widget<LineIconButton>(_iconButton(RadioGlyph.heart)).active,
      isFalse,
    );
    expect(harness.room.state.snapshot!.currentTrack!.isPinned, isFalse);
  });

  testWidgets('下一首调用 skip 并用新快照刷新曲目', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness);

    await tester.tap(_iconButton(RadioGlyph.next));
    await _flush(tester);
    expect(harness.room.skipCalls, 1);
    expect(find.text('雨夜末班车'), findsNothing);
    expect(find.text('夜行列车'), findsOneWidget);
    expect(find.text('下一首还没定'), findsOneWidget);
    expect(find.textContaining('#105'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏与下一首的 RadioApiException 用 userMessage 在页面内提示并自动清除', (
    WidgetTester tester,
  ) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    harness.room.pinError = RadioApiException(
      status: 404,
      code: 'TRACK_NOT_FOUND',
    );
    await _pumpOnAir(tester, harness);

    await tester.tap(_iconButton(RadioGlyph.heart));
    await _flush(tester);
    expect(harness.room.pinCalls, 1);
    expect(find.text('这首歌已经不在曲库里了。'), findsOneWidget);
    expect(
      tester.widget<LineIconButton>(_iconButton(RadioGlyph.heart)).active,
      isFalse,
    );
    await tester.pump(const Duration(milliseconds: 3000));
    expect(find.text('这首歌已经不在曲库里了。'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1700));
    expect(find.text('这首歌已经不在曲库里了。'), findsNothing);

    harness.room.skipError = RadioApiException(
      status: 429,
      code: 'SKIP_COOLDOWN',
    );
    await tester.tap(_iconButton(RadioGlyph.next));
    await _flush(tester);
    expect(harness.room.skipCalls, 1);
    expect(find.text('操作太频繁，请稍后再试。'), findsOneWidget);
    expect(find.text('雨夜末班车'), findsOneWidget);

    // Repeating the same failing action does not stack or reset the notice.
    await tester.pump(const Duration(milliseconds: 2000));
    await tester.tap(_iconButton(RadioGlyph.next));
    await _flush(tester);
    expect(harness.room.skipCalls, 2);
    expect(find.text('操作太频繁，请稍后再试。'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2600));
    expect(find.text('操作太频繁，请稍后再试。'), findsNothing);

    // The next successful action clears a lingering error notice.
    harness.room.skipError = null;
    await tester.tap(_iconButton(RadioGlyph.next));
    await _flush(tester);
    expect(harness.room.skipCalls, 3);
    expect(find.text('夜行列车'), findsOneWidget);
    expect(find.text('操作太频繁，请稍后再试。'), findsNothing);
  });

  testWidgets('非 RadioApiException 失败使用未知错误文案，不泄露原始异常', (
    WidgetTester tester,
  ) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    harness.room.pinError = StateError('raw internal detail');
    await _pumpOnAir(tester, harness);

    await tester.tap(_iconButton(RadioGlyph.heart));
    await _flush(tester);
    expect(find.text(kRadioUnknownErrorMessage), findsOneWidget);
    expect(find.textContaining('raw internal detail'), findsNothing);
  });

  testWidgets('连麦胶囊调用 onOpenLive；未提供回调时禁用', (WidgetTester tester) async {
    int opened = 0;
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness, onOpenLive: () => opened++);

    await tester.tap(find.text('连麦'));
    await tester.pump();
    expect(opened, 1);

    await _pumpOnAir(tester, harness);
    final InkWell pillTap = tester.widget<InkWell>(
      find.ancestor(of: find.text('连麦'), matching: find.byType(InkWell)).first,
    );
    expect(pillTap.onTap, isNull);
    await tester.tap(find.text('连麦'), warnIfMissed: false);
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('减少动画：SignalWave 不漂移、无异常', (WidgetTester tester) async {
    final _Harness harness = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, harness, disableAnimations: true);

    SignalWavePainter painter() {
      final Iterable<CustomPaint> paints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(SignalWave),
          matching: find.byType(CustomPaint),
        ),
      );
      return paints
          .map((CustomPaint paint) => paint.painter)
          .whereType<SignalWavePainter>()
          .single;
    }

    final SignalWavePainter first = painter();
    expect(first.animate, isFalse);
    expect(first.phase, 0);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 2800));
    final SignalWavePainter later = painter();
    expect(later.animate, isFalse);
    expect(later.phase, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('393×852 无 overflow；小屏与大字体时可滚动查看底部内容', (
    WidgetTester tester,
  ) async {
    final _Harness normal = _Harness(_connected(_snapshot()));
    await _pumpOnAir(tester, normal, size: const Size(393, 852));
    expect(tester.takeException(), isNull);
    expect(find.text('UP NEXT'), findsOneWidget);

    final _Harness cramped = _Harness(
      _connected(
        _snapshot(
          title: '雨夜末班车开往没有名字的远方',
          generationQueue: <Map<String, dynamic>>[
            requestJson(id: 'req-1', etaSeconds: 42),
            requestJson(id: 'req-2', etaSeconds: 50, queuePosition: 2),
          ],
        ),
      ),
    );
    await _pumpOnAir(
      tester,
      cramped,
      size: const Size(360, 800),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable),
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    expect(find.text('正在成形 2 首 · 约 0:42'), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}
