import 'dart:async';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/core/session/session_providers.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/queue/queue_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/fixtures.dart';

const String _mySession = 'session-me';
const String _otherSession = 'session-other';
const String _longOwnPrompt =
    '雨夜里的城市民谣，轻柔女声，两分钟左右，想要一首像窗边路灯那样慢慢亮起来的歌，陪我把今晚的最后一盏灯写完';
const String _ownPrompt = '雨夜里的一首城市民谣';

class _RecordedWaitPolicy {
  const _RecordedWaitPolicy(this.requestId, this.policy);

  final String requestId;
  final WaitPolicy policy;
}

/// Test double for the live [RoomController]: it never starts timers or opens
/// a socket, records the two queue mutations and updates the snapshot only on
/// success (exactly the real controller's contract).
class _QueueTestController extends RoomController {
  _QueueTestController(this._initial);

  final RoomState _initial;
  final List<_RecordedWaitPolicy> waitPolicyCalls = <_RecordedWaitPolicy>[];
  final List<String> cancelCalls = <String>[];

  Object? waitPolicyError;
  Object? cancelError;
  TrackDto? fallbackTrack;
  Completer<void>? waitPolicyGate;
  Completer<void>? cancelGate;

  @override
  RoomState build() => _initial;

  @override
  Future<SetWaitPolicyResponse> setWaitPolicy(
    String requestId,
    WaitPolicy waitPolicy, {
    String? fallbackTrackId,
  }) async {
    waitPolicyCalls.add(_RecordedWaitPolicy(requestId, waitPolicy));
    final Completer<void>? gate = waitPolicyGate;
    if (gate != null) await gate.future;
    final Object? error = waitPolicyError;
    if (error != null) throw error;

    final RoomSnapshotDto? snapshot = state.snapshot;
    SongRequestDto? updated;
    if (snapshot != null) {
      final List<SongRequestDto> queue = snapshot.generationQueue
          .map((SongRequestDto request) {
            if (request.id != requestId) return request;
            updated = request.copyWith(waitPolicy: waitPolicy);
            return updated!;
          })
          .toList(growable: false);
      state = state.copyWith(
        snapshot: snapshot.copyWith(generationQueue: queue),
      );
    }
    return SetWaitPolicyResponse(
      request: updated,
      fallbackTrack: fallbackTrack,
    );
  }

  @override
  Future<void> cancel(String requestId) async {
    cancelCalls.add(requestId);
    final Completer<void>? gate = cancelGate;
    if (gate != null) await gate.future;
    final Object? error = cancelError;
    if (error != null) throw error;

    final RoomSnapshotDto? snapshot = state.snapshot;
    if (snapshot == null) return;
    state = state.copyWith(
      snapshot: snapshot.copyWith(
        generationQueue: snapshot.generationQueue
            .where((SongRequestDto request) => request.id != requestId)
            .toList(growable: false),
      ),
    );
  }
}

Map<String, dynamic> _trackMap({
  required String id,
  required int trackNo,
  required String title,
  String caption = '城市民谣',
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

RoomSnapshotDto _snapshot({
  required List<Map<String, dynamic>> playQueue,
  required List<Map<String, dynamic>> generationQueue,
}) {
  return RoomSnapshotDto.fromJson(
    snapshotJson(playQueue: playQueue, generationQueue: generationQueue),
  );
}

RoomSnapshotDto _populatedSnapshot() => _snapshot(
  playQueue: <Map<String, dynamic>>[
    queueItemJson(
      id: 'play-1',
      track: _trackMap(id: 'track-1', trackNo: 104, title: '雨夜末班车'),
      itemType: 'replay',
      position: 10,
    ),
    queueItemJson(
      id: 'play-2',
      track: _trackMap(
        id: 'track-2',
        trackNo: 106,
        title: '凌晨三点的便利店',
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
      requesterSessionId: _mySession,
      queuePosition: 1,
      etaSeconds: 42,
      prompt: _longOwnPrompt,
    ),
    requestJson(
      id: 'req-other',
      status: 'queued',
      requesterSessionId: _otherSession,
      queuePosition: 2,
      etaSeconds: 130,
      prompt: '给还没熄灯的人，一段温柔的钢琴',
    ),
    requestJson(
      id: 'req-generating',
      status: 'generating',
      requesterSessionId: _mySession,
      queuePosition: 3,
      etaSeconds: 240,
      prompt: '一首正在成形的歌',
    ),
  ],
);

RoomSnapshotDto _ownQueuedSnapshot({
  String waitPolicy = 'wait',
  String prompt = _ownPrompt,
}) => _snapshot(
  playQueue: <Map<String, dynamic>>[
    queueItemJson(
      id: 'play-1',
      track: _trackMap(id: 'track-1', trackNo: 104, title: '雨夜末班车'),
      itemType: 'replay',
      position: 10,
    ),
  ],
  generationQueue: <Map<String, dynamic>>[
    requestJson(
      id: 'req-own',
      status: 'queued',
      requesterSessionId: _mySession,
      queuePosition: 1,
      etaSeconds: 42,
      prompt: prompt,
      waitPolicy: waitPolicy,
    ),
  ],
);

Future<_QueueTestController> _pumpQueue(
  WidgetTester tester, {
  required RoomSnapshotDto snapshot,
  String sessionId = _mySession,
  double textScale = 1,
  Size size = const Size(393, 852),
}) async {
  final _QueueTestController controller = _QueueTestController(
    RoomState(snapshot: snapshot),
  );
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        roomControllerProvider.overrideWith(() => controller),
        clientSessionIdProvider.overrideWithValue(AsyncData<String>(sessionId)),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildRadioTheme(RadioSurface.paper),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            devicePixelRatio: 1,
            disableAnimations: true,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const Scaffold(body: QueuePage()),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

Color? _underlineColor(WidgetTester tester, String actionKey) {
  final Finder underline = find.descendant(
    of: find.byKey(ValueKey<String>(actionKey)),
    matching: find.byType(Container),
  );
  expect(underline, findsOneWidget);
  return tester.widget<Container>(underline).color;
}

Future<void> _settleAction(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets(
    'renders both groups and keeps actions private to own queued requests',
    (WidgetTester tester) async {
      await _pumpQueue(tester, snapshot: _populatedSnapshot());

      expect(find.text('今晚的节目单'), findsOneWidget);
      expect(find.text('歌单'), findsOneWidget);
      expect(find.text('将响起 2 首 · 正在成形 3 首'), findsOneWidget);

      final Text pageTitle = tester.widget<Text>(find.text('歌单'));
      expect(pageTitle.style?.fontFamily, RadioTokens.serifFamily);
      expect(pageTitle.style?.fontSize, 42);

      final RadioSurfaceScope scope = tester.widget<RadioSurfaceScope>(
        find.byType(RadioSurfaceScope),
      );
      expect(scope.surface, RadioSurface.paper);
      final AtmosphereBackdrop backdrop = tester.widget<AtmosphereBackdrop>(
        find.byType(AtmosphereBackdrop),
      );
      expect(backdrop.surface, RadioSurface.paper);
      expect(backdrop.motif, AtmosphereMotif.paperBranches);
      expect(
        find.descendant(
          of: find.byType(QueuePage),
          matching: find.byType(SafeArea),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(QueuePage),
          matching: find.byType(Scaffold),
        ),
        findsNothing,
      );

      expect(find.text('将响起'), findsOneWidget);
      expect(find.text('正在成形'), findsOneWidget);

      // 01 / 02 are list positions, never track_no.
      expect(find.text('01'), findsOneWidget);
      expect(find.text('02'), findsOneWidget);
      expect(find.text('雨夜末班车'), findsOneWidget);
      expect(find.text('凌晨三点的便利店'), findsOneWidget);
      expect(find.text('#104 · 城市民谣 / 经典回放 · 02:00'), findsOneWidget);
      expect(find.text('#106 · 城市民谣 / 电台精选 · 01:05'), findsOneWidget);

      expect(find.text('第 1 位 · 约 0:42'), findsOneWidget);
      expect(find.text('第 2 位 · 约 2:10'), findsOneWidget);
      expect(find.text('第 3 位 · 约 4:00'), findsOneWidget);

      final Finder ownRow = find.byKey(
        const ValueKey<String>('queue-request-req-own'),
      );
      final Finder otherRow = find.byKey(
        const ValueKey<String>('queue-request-req-other'),
      );
      final Finder generatingRow = find.byKey(
        const ValueKey<String>('queue-request-req-generating'),
      );

      expect(
        find.descendant(of: ownRow, matching: find.text('等新歌')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ownRow, matching: find.text('先听旧曲')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ownRow, matching: find.text('取消')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ownRow, matching: find.text('排队中')),
        findsOneWidget,
      );

      expect(
        find.descendant(of: otherRow, matching: find.text('等新歌')),
        findsNothing,
      );
      expect(
        find.descendant(of: otherRow, matching: find.text('先听旧曲')),
        findsNothing,
      );
      expect(
        find.descendant(of: otherRow, matching: find.text('取消')),
        findsNothing,
      );

      // A request already generating (even though it is mine) is read-only.
      expect(
        find.descendant(of: generatingRow, matching: find.text('等新歌')),
        findsNothing,
      );
      expect(
        find.descendant(of: generatingRow, matching: find.text('取消')),
        findsNothing,
      );
      expect(
        find.descendant(of: generatingRow, matching: find.text('生成中')),
        findsOneWidget,
      );
      expect(find.text('等新歌'), findsOneWidget);
      expect(find.text('先听旧曲'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);

      final Text prompt = tester.widget<Text>(find.text(_longOwnPrompt));
      expect(prompt.maxLines, 2);
      expect(prompt.overflow, TextOverflow.ellipsis);

      expect(
        _underlineColor(tester, 'queue-policy-wait-req-own'),
        RadioTokens.signal,
      );
      expect(
        _underlineColor(tester, 'queue-policy-old-first-req-own'),
        Colors.transparent,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows the two minimal empty states without empty cards', (
    WidgetTester tester,
  ) async {
    await _pumpQueue(
      tester,
      snapshot: _snapshot(
        playQueue: const <Map<String, dynamic>>[],
        generationQueue: const <Map<String, dynamic>>[],
      ),
    );

    expect(find.text('将响起 0 首 · 正在成形 0 首'), findsOneWidget);
    expect(find.text(queueEmptyPlayMessage), findsOneWidget);
    expect(find.text(queueEmptyFormingMessage), findsOneWidget);
    expect(find.text('等新歌'), findsNothing);
    expect(find.text('先听旧曲'), findsNothing);
    expect(find.text('取消'), findsNothing);
    expect(find.text('01'), findsNothing);
    expect(find.byType(TrackRow), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty halves are independent', (WidgetTester tester) async {
    await _pumpQueue(
      tester,
      snapshot: _snapshot(
        playQueue: const <Map<String, dynamic>>[],
        generationQueue: <Map<String, dynamic>>[
          requestJson(
            id: 'req-own',
            status: 'queued',
            requesterSessionId: _mySession,
            prompt: _ownPrompt,
          ),
        ],
      ),
    );
    expect(find.text(queueEmptyPlayMessage), findsOneWidget);
    expect(find.text(queueEmptyFormingMessage), findsNothing);
    expect(find.text(_ownPrompt), findsOneWidget);

    await _pumpQueue(
      tester,
      snapshot: _snapshot(
        playQueue: <Map<String, dynamic>>[
          queueItemJson(
            id: 'play-1',
            track: _trackMap(id: 'track-1', trackNo: 104, title: '雨夜末班车'),
            itemType: 'replay',
          ),
        ],
        generationQueue: const <Map<String, dynamic>>[],
      ),
    );
    expect(find.text(queueEmptyPlayMessage), findsNothing);
    expect(find.text(queueEmptyFormingMessage), findsOneWidget);
  });

  testWidgets(
    'switching wait policy calls setWaitPolicy and reflects the snapshot',
    (WidgetTester tester) async {
      final _QueueTestController controller = await _pumpQueue(
        tester,
        snapshot: _ownQueuedSnapshot(),
      );
      controller.fallbackTrack = TrackDto.fromJson(
        _trackMap(
          id: 'fallback-track',
          trackNo: 88,
          title: '桂花巷',
          durationSec: 100,
        ),
      );

      expect(
        _underlineColor(tester, 'queue-policy-wait-req-own'),
        RadioTokens.signal,
      );
      expect(
        _underlineColor(tester, 'queue-policy-old-first-req-own'),
        Colors.transparent,
      );

      await tester.tap(find.text('先听旧曲'));
      await _settleAction(tester);

      expect(controller.waitPolicyCalls, hasLength(1));
      expect(controller.waitPolicyCalls.single.requestId, 'req-own');
      expect(controller.waitPolicyCalls.single.policy, WaitPolicy.oldFirst);
      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.oldFirst,
      );
      expect(
        _underlineColor(tester, 'queue-policy-old-first-req-own'),
        RadioTokens.signal,
      );
      expect(
        _underlineColor(tester, 'queue-policy-wait-req-own'),
        Colors.transparent,
      );
      expect(find.text('《桂花巷》先陪你等。'), findsOneWidget);

      await tester.tap(find.text('等新歌'));
      await _settleAction(tester);

      expect(controller.waitPolicyCalls, hasLength(2));
      expect(controller.waitPolicyCalls.last.policy, WaitPolicy.wait);
      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.wait,
      );
      expect(
        _underlineColor(tester, 'queue-policy-wait-req-own'),
        RadioTokens.signal,
      );
      expect(find.text('新歌成形前，暖暖会陪着你。'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      expect(find.text('新歌成形前，暖暖会陪着你。'), findsNothing);
    },
  );

  testWidgets(
    'cancel calls the controller and removes the row after the snapshot updates',
    (WidgetTester tester) async {
      final _QueueTestController controller = await _pumpQueue(
        tester,
        snapshot: _ownQueuedSnapshot(),
      );
      expect(
        find.byKey(const ValueKey<String>('queue-request-req-own')),
        findsOneWidget,
      );

      await tester.tap(find.text('取消'));
      await _settleAction(tester);

      expect(controller.cancelCalls, <String>['req-own']);
      expect(controller.state.snapshot!.generationQueue, isEmpty);
      expect(
        find.byKey(const ValueKey<String>('queue-request-req-own')),
        findsNothing,
      );
      expect(find.text(_ownPrompt), findsNothing);
      expect(find.text('将响起 1 首 · 正在成形 0 首'), findsOneWidget);
      expect(find.text(queueEmptyFormingMessage), findsOneWidget);
      expect(find.text('等新歌'), findsNothing);
      expect(find.text('取消'), findsNothing);
    },
  );

  testWidgets(
    'wait-policy failure keeps the old selection and shows userMessage inline',
    (WidgetTester tester) async {
      final _QueueTestController controller = await _pumpQueue(
        tester,
        snapshot: _ownQueuedSnapshot(),
      );
      controller.waitPolicyError = RadioApiException(
        status: 409,
        code: 'UNIQUE_CONFLICT',
        detail: 'RAW-DETAIL-MUST-NOT-SHOW',
        userMessage: '你已有一首正在生成。',
      );

      await tester.tap(find.text('先听旧曲'));
      await _settleAction(tester);

      expect(controller.waitPolicyCalls, hasLength(1));
      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.wait,
      );
      expect(
        _underlineColor(tester, 'queue-policy-wait-req-own'),
        RadioTokens.signal,
      );
      expect(
        _underlineColor(tester, 'queue-policy-old-first-req-own'),
        Colors.transparent,
      );
      expect(find.text('你已有一首正在生成。'), findsOneWidget);
      expect(find.text('RAW-DETAIL-MUST-NOT-SHOW'), findsNothing);

      // The in-flight lock is released, so the action can be retried.
      controller.waitPolicyError = null;
      await tester.tap(find.text('先听旧曲'));
      await _settleAction(tester);

      expect(controller.waitPolicyCalls, hasLength(2));
      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.oldFirst,
      );
      expect(find.text('你已有一首正在生成。'), findsNothing);
    },
  );

  testWidgets(
    'cancel failure (REQUEST_NOT_CANCELLABLE) stays on the row with inline copy',
    (WidgetTester tester) async {
      final _QueueTestController controller = await _pumpQueue(
        tester,
        snapshot: _ownQueuedSnapshot(),
      );
      controller.cancelError = RadioApiException(
        status: 409,
        code: 'REQUEST_NOT_CANCELLABLE',
      );

      await tester.tap(find.text('取消'));
      await _settleAction(tester);

      expect(controller.cancelCalls, <String>['req-own']);
      expect(find.text('这首已经开始成形了。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('queue-request-req-own')),
        findsOneWidget,
      );
      expect(find.text(_ownPrompt), findsOneWidget);
      expect(controller.state.snapshot!.generationQueue, hasLength(1));

      controller.cancelError = null;
      await tester.tap(find.text('取消'));
      await _settleAction(tester);

      expect(controller.cancelCalls, <String>['req-own', 'req-own']);
      expect(
        find.byKey(const ValueKey<String>('queue-request-req-own')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'locks wait-policy and cancel while a wait-policy call is in flight',
    (WidgetTester tester) async {
      final _QueueTestController controller = await _pumpQueue(
        tester,
        snapshot: _ownQueuedSnapshot(),
      );
      final Completer<void> gate = Completer<void>();
      controller.waitPolicyGate = gate;

      await tester.tap(find.text('先听旧曲'));
      await tester.pump();
      expect(controller.waitPolicyCalls, hasLength(1));

      // All three controls are disabled while the first PATCH is pending.
      await tester.tap(find.text('等新歌'));
      await tester.tap(find.text('先听旧曲'));
      await tester.tap(find.text('取消'));
      await tester.pump();

      expect(controller.waitPolicyCalls, hasLength(1));
      expect(controller.cancelCalls, isEmpty);
      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.wait,
      );

      gate.complete();
      await _settleAction(tester);

      expect(
        controller.state.snapshot!.generationQueue.single.waitPolicy,
        WaitPolicy.oldFirst,
      );
      expect(
        _underlineColor(tester, 'queue-policy-old-first-req-own'),
        RadioTokens.signal,
      );

      controller.waitPolicyGate = null;
      await tester.tap(find.text('等新歌'));
      await _settleAction(tester);
      expect(controller.waitPolicyCalls, hasLength(2));
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('locks every action while a cancel call is in flight', (
    WidgetTester tester,
  ) async {
    final _QueueTestController controller = await _pumpQueue(
      tester,
      snapshot: _ownQueuedSnapshot(),
    );
    final Completer<void> gate = Completer<void>();
    controller.cancelGate = gate;

    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(controller.cancelCalls, hasLength(1));

    await tester.tap(find.text('取消'));
    await tester.tap(find.text('先听旧曲'));
    await tester.pump();
    expect(controller.cancelCalls, hasLength(1));
    expect(controller.waitPolicyCalls, isEmpty);

    gate.complete();
    await _settleAction(tester);
    expect(
      find.byKey(const ValueKey<String>('queue-request-req-own')),
      findsNothing,
    );
  });

  testWidgets('scrolls a long queue at enlarged text without overflow', (
    WidgetTester tester,
  ) async {
    final List<Map<String, dynamic>> playQueue = <Map<String, dynamic>>[
      for (int i = 0; i < 12; i++)
        queueItemJson(
          id: 'play-$i',
          track: _trackMap(
            id: 'track-$i',
            trackNo: 100 + i,
            title: '第 ${i + 1} 首很长的歌名，要占满一整行也不怕换行',
            durationSec: 120 + i,
          ),
          itemType: i.isEven ? 'requested' : 'autofill',
          position: i,
        ),
    ];
    final List<Map<String, dynamic>> generationQueue = <Map<String, dynamic>>[
      requestJson(
        id: 'req-own',
        status: 'queued',
        requesterSessionId: _mySession,
        queuePosition: 1,
        etaSeconds: 42,
        prompt: _longOwnPrompt,
      ),
      requestJson(
        id: 'req-other',
        status: 'generating',
        requesterSessionId: _otherSession,
        queuePosition: 2,
        etaSeconds: 130,
        prompt: _longOwnPrompt,
      ),
      requestJson(
        id: 'req-own-2',
        status: 'queued',
        requesterSessionId: _mySession,
        queuePosition: 3,
        etaSeconds: 220,
        prompt: _ownPrompt,
      ),
    ];

    await _pumpQueue(
      tester,
      snapshot: _snapshot(
        playQueue: playQueue,
        generationQueue: generationQueue,
      ),
      size: const Size(360, 800),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    final Finder scrollableFinder = find.descendant(
      of: find.byType(QueuePage),
      matching: find.byType(Scrollable),
    );
    expect(scrollableFinder, findsOneWidget);
    final ScrollableState scrollable = tester.state<ScrollableState>(
      scrollableFinder,
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pump();
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);

    // Reach the end of the queue and make sure there is still no overflow.
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -12000),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(_ownPrompt), findsOneWidget);
  });
}
