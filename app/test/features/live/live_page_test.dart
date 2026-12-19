import 'dart:async';
import 'dart:typed_data';

import 'package:ai_radio/src/app/app_config.dart';
import 'package:ai_radio/src/core/api/radio_api.dart';
import 'package:ai_radio/src/core/api/radio_api_exception.dart';
import 'package:ai_radio/src/core/api/radio_api_providers.dart';
import 'package:ai_radio/src/core/mic/mic.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/core/session/session_providers.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/live/live_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/fixtures.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 16, 12);

final Uri _controlUri = Uri.parse('http://127.0.0.1:3300');
final Uri _mediaUri = Uri.parse('http://127.0.0.1:3310');

final AppConfig _testConfig = AppConfig(
  controlBaseUri: _controlUri,
  mediaBaseUri: _mediaUri,
  roomSlug: 'main',
);

const Key _primaryKey = Key('live-primary-button');
const Key _closeKey = Key('live-close-button');
const Key _gainKey = Key('live-gain-control');
const Key _sliderKey = Key('live-gain-slider');

MicLeaseDto _lease(DateTime expiresAt, {String token = 'lease-token-1'}) {
  return MicLeaseDto(
    micLeaseToken: token,
    expiresAt: expiresAt,
    roomId: 'room-1',
  );
}

class _FakeMicCapture implements MicCapturePort {
  bool permissionResult = true;
  int permissionRequests = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;

  StreamController<List<int>>? _stream;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return permissionResult;
  }

  @override
  Stream<List<int>> startPcm16kMono() {
    startCalls++;
    final StreamController<List<int>> stream = StreamController<List<int>>();
    _stream = stream;
    return stream.stream;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final StreamController<List<int>>? stream = _stream;
    _stream = null;
    if (stream != null && !stream.isClosed) {
      unawaited(stream.close());
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    final StreamController<List<int>>? stream = _stream;
    _stream = null;
    if (stream != null && !stream.isClosed) {
      unawaited(stream.close());
    }
  }
}

class _FakeUplinkConnection implements MicUplinkConnection {
  final StreamController<Object?> _events =
      StreamController<Object?>.broadcast();
  bool closed = false;
  int closeCalls = 0;

  @override
  Stream<Object?> get events => _events.stream;

  @override
  void send(Uint8List frame) {
    if (closed) throw StateError('uplink is closed');
  }

  @override
  Future<void> close() async {
    closeCalls++;
    closed = true;
    if (!_events.isClosed) unawaited(_events.close());
  }

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;
}

class _FakeUplinkHub {
  final List<Uri> uris = <Uri>[];
  final List<_FakeUplinkConnection> connections = <_FakeUplinkConnection>[];

  Future<MicUplinkConnection> connect(Uri uri) async {
    uris.add(uri);
    final connection = _FakeUplinkConnection();
    connections.add(connection);
    return connection;
  }
}

class _FakeMicApi extends RadioApi {
  _FakeMicApi()
    : super(
        controlBaseUri: _controlUri,
        sessionId: 'my-session',
        roomSlug: 'main',
      );

  final List<MicLeaseDto> leases = <MicLeaseDto>[];
  int acquireCalls = 0;
  int releaseCalls = 0;
  Completer<MicLeaseDto>? pendingAcquire;
  RadioApiException? acquireError;

  @override
  Future<MicLeaseDto> acquireMic() async {
    acquireCalls++;
    final Completer<MicLeaseDto>? pending = pendingAcquire;
    if (pending != null) return pending.future;
    final RadioApiException? error = acquireError;
    if (error != null) throw error;
    if (leases.isEmpty) {
      throw StateError('no lease queued for this test');
    }
    return leases.removeAt(0);
  }

  @override
  Future<OkResponse> releaseMic() async {
    releaseCalls++;
    return const OkResponse(ok: true);
  }
}

class _TestRoomController extends RoomController {
  _TestRoomController(this._initial);

  final RoomState _initial;

  @override
  RoomState build() => _initial;

  void update(RoomState next) => state = next;
}

class _World {
  _World({RoomState? room}) : room = room ?? _roomState() {
    roomController = _TestRoomController(this.room);
  }

  final _FakeMicCapture capture = _FakeMicCapture();
  final _FakeMicApi api = _FakeMicApi();
  final _FakeUplinkHub hub = _FakeUplinkHub();
  DateTime now = _t0;
  RoomState room;
  late final _TestRoomController roomController;

  void queueLease(Duration duration, {String token = 'lease-token-1'}) {
    api.leases.add(_lease(now.add(duration), token: token));
  }
}

RoomState _roomState({
  String? holderSessionId,
  DateTime? expiresAt,
  DjState djState = DjState.idle,
  String transcript = '',
}) {
  final RoomSnapshotDto snapshot = RoomSnapshotDto.fromJson(
    snapshotJson(
      mic: <String, dynamic>{
        'holder_session_id': holderSessionId,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
      },
    ),
  );
  return RoomState(
    snapshot: snapshot,
    connection: ConnectionPhase.connected,
    djState: djState,
    djTranscript: transcript,
  );
}

Widget _app(_World world, Widget home) {
  return ProviderScope(
    overrides: [
      appConfigProvider.overrideWithValue(_testConfig),
      radioApiProvider.overrideWith((Ref ref) async => world.api),
      micCaptureProvider.overrideWithValue(world.capture),
      micUplinkConnectorProvider.overrideWithValue(world.hub.connect),
      micNowProvider.overrideWithValue(() => world.now),
      roomControllerProvider.overrideWith(() => world.roomController),
      clientSessionIdProvider.overrideWith((Ref ref) async => 'my-session'),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildRadioTheme(RadioSurface.night),
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(disableAnimations: true),
          child: child!,
        );
      },
      home: home,
    ),
  );
}

class _HostPage extends StatelessWidget {
  const _HostPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: RadioTokens.nightBase,
      body: Center(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              Navigator.of(context).push<void>(
                radioFadeRoute<void>(
                  fullscreenDialog: true,
                  builder: (BuildContext context) => const LivePage(),
                ),
              );
            },
            child: const SizedBox(
              width: 160,
              height: 56,
              child: Center(
                child: Text('打开连麦', style: TextStyle(color: Colors.white)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  const Duration step = Duration(milliseconds: 100);
  Duration elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

Future<void> _flush(WidgetTester tester) =>
    _pumpFor(tester, const Duration(milliseconds: 200));

Future<void> _pumpLive(WidgetTester tester, _World world) async {
  await tester.binding.setSurfaceSize(const Size(393, 852));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(world, const LivePage()));
  await _flush(tester);
}

Future<void> _openHostedLive(WidgetTester tester, _World world) async {
  await tester.binding.setSurfaceSize(const Size(393, 852));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(world, const _HostPage()));
  await tester.pump();
  await tester.tap(find.text('打开连麦'));
  await tester.pump();
  await _pumpFor(tester, const Duration(milliseconds: 500));
  expect(find.byType(LivePage), findsOneWidget);
}

Semantics _primarySemantics(WidgetTester tester) {
  return tester.widget<Semantics>(find.byKey(_primaryKey));
}

Future<void> _startMic(WidgetTester tester, _World world) async {
  world.queueLease(const Duration(seconds: 90));
  await tester.tap(find.byKey(_primaryKey));
  await _flush(tester);
  expect(world.capture.permissionRequests, 1);
  expect(world.api.acquireCalls, 1);
  expect(world.capture.startCalls, 1);
  expect(find.text('我在听'), findsOneWidget);
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _pumpFor(tester, const Duration(milliseconds: 200));
}

void main() {
  testWidgets(
    'idle renders the night live surface and start acquires the mic',
    (WidgetTester tester) async {
      final world = _World();
      await _pumpLive(tester, world);

      expect(
        tester
            .widget<RadioSurfaceScope>(find.byType(RadioSurfaceScope))
            .surface,
        RadioSurface.night,
      );
      expect(find.byType(AtmosphereBackdrop), findsOneWidget);
      expect(find.byType(TextBottomNav), findsNothing);
      expect(find.byType(Scaffold), findsOneWidget);
      expect(find.text('AI 主播 暖暖'), findsNWidgets(2));
      expect(find.text('点击下方按钮，与 AI 主播暖暖语音对话'), findsOneWidget);
      expect(find.text('连麦语音仅用于本次对话，请勿提供敏感信息。'), findsOneWidget);
      expect(find.text('夜色还长，你慢慢说。'), findsOneWidget);
      expect(find.text('话筒 80%'), findsOneWidget);
      expect(find.text('开始连麦'), findsOneWidget);
      expect(_primarySemantics(tester).properties.label, '开始连麦');
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      await _startMic(tester, world);

      expect(find.text('我在听'), findsOneWidget);
      expect(find.text('与暖暖同频 · 01:30'), findsOneWidget);
      expect(find.text('结束连麦 · 01:30'), findsOneWidget);
      expect(_primarySemantics(tester).properties.label, '结束连麦');
      expect(_primarySemantics(tester).properties.enabled, isTrue);
      expect(world.hub.uris, hasLength(1));

      await _unmount(tester);
    },
  );

  testWidgets(
    'acquiring shows 正在接通… and disables the primary action until the lease arrives',
    (WidgetTester tester) async {
      final world = _World();
      world.api.pendingAcquire = Completer<MicLeaseDto>();
      await _pumpLive(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(find.text('正在接通…'), findsOneWidget);
      expect(world.capture.permissionRequests, 1);
      expect(world.api.acquireCalls, 1);
      expect(world.capture.startCalls, 0);
      expect(_primarySemantics(tester).properties.label, '开始连麦');
      expect(_primarySemantics(tester).properties.enabled, isFalse);

      world.api.pendingAcquire!.complete(
        _lease(world.now.add(const Duration(seconds: 90))),
      );
      world.api.pendingAcquire = null;
      await _flush(tester);

      expect(find.text('我在听'), findsOneWidget);
      expect(find.text('正在接通…'), findsNothing);
      expect(world.capture.startCalls, 1);
      expect(_primarySemantics(tester).properties.label, '结束连麦');
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      await _unmount(tester);
    },
  );

  testWidgets(
    'permissionDenied explains, hints at settings and retries into on-mic',
    (WidgetTester tester) async {
      final world = _World();
      world.capture.permissionResult = false;
      await _pumpLive(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(find.text(MicMessages.permissionDenied), findsOneWidget);
      expect(find.text('若系统不再弹出授权，请到系统设置中开启麦克风权限。'), findsOneWidget);
      expect(world.capture.permissionRequests, 1);
      expect(world.api.acquireCalls, 0);
      expect(world.capture.startCalls, 0);
      expect(find.text('再次尝试'), findsOneWidget);
      expect(_primarySemantics(tester).properties.label, '再次尝试');
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      world.capture.permissionResult = true;
      world.queueLease(const Duration(seconds: 90));
      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(world.capture.permissionRequests, 2);
      expect(world.api.acquireCalls, 1);
      expect(find.text('我在听'), findsOneWidget);
      expect(find.text(MicMessages.permissionDenied), findsNothing);

      await _unmount(tester);
    },
  );

  testWidgets('occupied snapshot from another session disables starting', (
    WidgetTester tester,
  ) async {
    final world = _World(
      room: _roomState(
        holderSessionId: 'other-session',
        expiresAt: _t0.add(const Duration(seconds: 30)),
      ),
    );
    await _pumpLive(tester, world);
    await _flush(tester);

    expect(find.text('另一个听众正在连麦'), findsOneWidget);
    expect(_primarySemantics(tester).properties.label, '开始连麦');
    expect(_primarySemantics(tester).properties.enabled, isFalse);

    await tester.tap(find.byKey(_primaryKey));
    await _flush(tester);
    expect(world.capture.permissionRequests, 0);
    expect(world.api.acquireCalls, 0);

    await _unmount(tester);
  });

  testWidgets(
    'a live snapshot lease held by this session does not count as occupied',
    (WidgetTester tester) async {
      final world = _World(
        room: _roomState(
          holderSessionId: 'my-session',
          expiresAt: _t0.add(const Duration(seconds: 30)),
        ),
      );
      await _pumpLive(tester, world);
      await _flush(tester);

      expect(find.text('另一个听众正在连麦'), findsNothing);
      expect(find.text('点击下方按钮，与 AI 主播暖暖语音对话'), findsOneWidget);
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      await _unmount(tester);
    },
  );

  testWidgets(
    'MIC_OCCUPIED from acquire shows occupied and disables starting',
    (WidgetTester tester) async {
      final world = _World();
      world.api.acquireError = RadioApiException(code: 'MIC_OCCUPIED');
      await _pumpLive(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(find.text('另一个听众正在连麦'), findsOneWidget);
      expect(find.text('再次尝试'), findsNothing);
      expect(_primarySemantics(tester).properties.label, '开始连麦');
      expect(_primarySemantics(tester).properties.enabled, isFalse);
      expect(world.capture.startCalls, 0);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);
      expect(world.api.acquireCalls, 1);

      await _unmount(tester);
    },
  );

  testWidgets(
    'ACQUIRE error shows the controller message and retry acquires again',
    (WidgetTester tester) async {
      final world = _World();
      world.api.acquireError = RadioApiException();
      await _pumpLive(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(find.text('电波暂时走远了，稍后再试。'), findsOneWidget);
      expect(find.text('再次尝试'), findsOneWidget);
      expect(_primarySemantics(tester).properties.label, '再次尝试');
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      world.api.acquireError = null;
      world.queueLease(const Duration(seconds: 90));
      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);

      expect(world.api.acquireCalls, 2);
      expect(find.text('我在听'), findsOneWidget);

      await _unmount(tester);
    },
  );

  testWidgets('on-mic status and subtitle follow djState and transcript', (
    WidgetTester tester,
  ) async {
    final world = _World();
    await _pumpLive(tester, world);
    await _startMic(tester, world);

    expect(find.text('我在听'), findsOneWidget);
    expect(find.text('正在等待你的声音…'), findsOneWidget);

    final List<(DjState, String)> states = <(DjState, String)>[
      (DjState.listening, '正在听你说'),
      (DjState.thinking, '正在想下一句'),
      (DjState.speaking, '正在说话'),
      (DjState.idle, '我在听'),
    ];
    for (final (DjState state, String label) in states) {
      world.roomController.update(world.room.copyWith(djState: state));
      await _flush(tester);
      expect(find.text(label), findsOneWidget, reason: state.name);
    }

    world.roomController.update(
      world.room.copyWith(
        djState: DjState.speaking,
        djTranscript: '给还没熄灯的窗，一首歌的时间。',
      ),
    );
    await _flush(tester);
    expect(find.text('正在说话'), findsOneWidget);
    expect(find.text('给还没熄灯的窗，一首歌的时间。'), findsOneWidget);
    expect(find.text('夜色还长，你慢慢说。'), findsNothing);
    expect(find.text('正在等待你的声音…'), findsNothing);

    world.roomController.update(
      world.room.copyWith(djState: DjState.listening, djTranscript: ''),
    );
    await _flush(tester);
    expect(find.text('正在听你说'), findsOneWidget);
    expect(find.text('正在等待你的声音…'), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets('countdown follows remainingSeconds from the lease', (
    WidgetTester tester,
  ) async {
    final world = _World();
    world.queueLease(const Duration(seconds: 84));
    await _pumpLive(tester, world);

    await tester.tap(find.byKey(_primaryKey));
    await _flush(tester);

    expect(find.text('我在听'), findsOneWidget);
    expect(find.text('与暖暖同频 · 01:24'), findsOneWidget);
    expect(find.text('结束连麦 · 01:24'), findsOneWidget);

    world.now = world.now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await _flush(tester);

    expect(find.text('与暖暖同频 · 01:19'), findsOneWidget);
    expect(find.text('结束连麦 · 01:19'), findsOneWidget);

    await _unmount(tester);
  });

  testWidgets(
    'expiry releases the mic, shows expired copy and retry starts again',
    (WidgetTester tester) async {
      final world = _World();
      world.queueLease(const Duration(seconds: 3));
      await _pumpLive(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);
      expect(find.text('我在听'), findsOneWidget);
      expect(find.text('结束连麦 · 00:03'), findsOneWidget);

      world.now = world.now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      await _flush(tester);

      expect(world.api.releaseCalls, 1);
      expect(world.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(find.text('本次连麦已结束。'), findsOneWidget);
      expect(find.text('再次尝试'), findsOneWidget);
      expect(_primarySemantics(tester).properties.label, '再次尝试');
      expect(_primarySemantics(tester).properties.enabled, isTrue);

      world.queueLease(const Duration(seconds: 90));
      await tester.tap(find.byKey(_primaryKey));
      await _flush(tester);
      expect(world.api.acquireCalls, 2);
      expect(find.text('我在听'), findsOneWidget);
      expect(world.api.releaseCalls, 1);

      await _unmount(tester);
    },
  );

  testWidgets('gain control toggles a 0–200% slider that calls setGain', (
    WidgetTester tester,
  ) async {
    final world = _World();
    await _pumpLive(tester, world);
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(LivePage)),
    );

    expect(find.text('话筒 80%'), findsOneWidget);
    expect(find.byKey(_sliderKey), findsNothing);

    await tester.tap(find.byKey(_gainKey));
    await tester.pump();
    expect(find.byKey(_sliderKey), findsOneWidget);
    final Slider initial = tester.widget<Slider>(find.byKey(_sliderKey));
    expect(initial.min, 0.0);
    expect(initial.max, 2.0);
    expect(initial.value, 0.8);

    tester.widget<Slider>(find.byKey(_sliderKey)).onChanged!(1.5);
    await tester.pump();
    expect(find.text('话筒 150%'), findsOneWidget);
    expect(container.read(micControllerProvider).gain, 1.5);
    expect(tester.widget<Slider>(find.byKey(_sliderKey)).value, 1.5);

    tester.widget<Slider>(find.byKey(_sliderKey)).onChanged!(2.0);
    await tester.pump();
    expect(find.text('话筒 200%'), findsOneWidget);
    expect(container.read(micControllerProvider).gain, 2.0);

    tester.widget<Slider>(find.byKey(_sliderKey)).onChanged!(0.0);
    await tester.pump();
    expect(find.text('话筒 0%'), findsOneWidget);
    expect(container.read(micControllerProvider).gain, 0.0);

    await tester.tap(find.byKey(_gainKey));
    await tester.pump();
    expect(find.byKey(_sliderKey), findsNothing);

    await _unmount(tester);
  });

  testWidgets(
    'ending from the button asks for confirmation, 继续 keeps and 结束 releases before popping',
    (WidgetTester tester) async {
      final world = _World();
      await _openHostedLive(tester, world);
      await _startMic(tester, world);

      await tester.tap(find.byKey(_primaryKey));
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(find.text('结束连麦？'), findsOneWidget);
      expect(find.text('继续'), findsOneWidget);
      expect(find.text('结束'), findsOneWidget);
      expect(world.api.releaseCalls, 0);

      await tester.tap(find.text('继续'));
      await _pumpFor(tester, const Duration(milliseconds: 600));
      expect(find.text('结束连麦？'), findsNothing);
      expect(find.byType(LivePage), findsOneWidget);
      expect(find.text('我在听'), findsOneWidget);
      expect(world.api.releaseCalls, 0);

      await tester.tap(find.byKey(_primaryKey));
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(find.text('结束连麦？'), findsOneWidget);

      await tester.tap(find.text('结束'));
      await _pumpFor(tester, const Duration(milliseconds: 1500));

      expect(world.api.releaseCalls, 1);
      expect(world.capture.stopCalls, greaterThanOrEqualTo(1));
      expect(world.hub.connections.single.closeCalls, greaterThanOrEqualTo(1));
      expect(find.byType(LivePage), findsNothing);
      expect(find.text('打开连麦'), findsOneWidget);

      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(world.api.releaseCalls, 1);
    },
  );

  testWidgets(
    'system back while on mic asks for confirmation, then releases and pops',
    (WidgetTester tester) async {
      final world = _World();
      await _openHostedLive(tester, world);
      await _startMic(tester, world);

      await tester.binding.handlePopRoute();
      await _pumpFor(tester, const Duration(milliseconds: 600));
      expect(find.text('结束连麦？'), findsOneWidget);
      expect(find.byType(LivePage), findsOneWidget);
      expect(world.api.releaseCalls, 0);

      await tester.tap(find.text('结束'));
      await _pumpFor(tester, const Duration(milliseconds: 1500));

      expect(world.api.releaseCalls, 1);
      expect(find.byType(LivePage), findsNothing);
      expect(find.text('打开连麦'), findsOneWidget);
    },
  );

  testWidgets('closing from idle pops without acquiring the mic', (
    WidgetTester tester,
  ) async {
    final world = _World();
    await _openHostedLive(tester, world);

    await tester.tap(find.byKey(_closeKey));
    await _pumpFor(tester, const Duration(milliseconds: 800));

    expect(find.byType(LivePage), findsNothing);
    expect(find.text('打开连麦'), findsOneWidget);
    expect(world.capture.permissionRequests, 0);
    expect(world.api.acquireCalls, 0);
  });

  testWidgets(
    '360×800 keeps layout stable with the gain slider open and the caption tappable',
    (WidgetTester tester) async {
      final world = _World();
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app(world, const LivePage()));
      await _flush(tester);

      await tester.tap(find.byKey(_gainKey));
      await tester.pump();
      expect(find.byKey(_sliderKey), findsOneWidget);
      expect(tester.takeException(), isNull);

      world.queueLease(const Duration(seconds: 90));
      await tester.tap(find.text('开始连麦'));
      await _flush(tester);
      expect(world.api.acquireCalls, 1);
      expect(find.text('我在听'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    },
  );

  testWidgets('app paused for five seconds releases the active mic session', (
    WidgetTester tester,
  ) async {
    final world = _World();
    await _pumpLive(tester, world);
    await _startMic(tester, world);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await _pumpFor(tester, const Duration(seconds: 4));
    expect(world.api.releaseCalls, 0);
    expect(find.text('我在听'), findsOneWidget);

    await _pumpFor(tester, const Duration(milliseconds: 1200));
    expect(world.api.releaseCalls, 1);

    // Frames resume when the app returns to the foreground; the release has
    // already happened while paused and the page settles back to idle.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _flush(tester);
    expect(find.text('点击下方按钮，与 AI 主播暖暖语音对话'), findsOneWidget);
    expect(find.text('我在听'), findsNothing);
    await _unmount(tester);
  });
}
