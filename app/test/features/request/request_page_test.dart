import 'dart:async';

import 'package:ai_radio/src/core/api/api.dart';
import 'package:ai_radio/src/core/models/models.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/core/session/session.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/request/request_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/fixtures.dart';

const ValueKey<String> _promptKey = ValueKey<String>('request-prompt');
const ValueKey<String> _vocalKey = ValueKey<String>('request-vocal-style');
const ValueKey<String> _lyricsKey = ValueKey<String>('request-lyrics');
const ValueKey<String> _durationKey = ValueKey<String>('request-duration');
const ValueKey<String> _languageKey = ValueKey<String>('request-language');
const ValueKey<String> _toggleKey = ValueKey<String>('request-advanced-toggle');
const ValueKey<String> _submitKey = ValueKey<String>('request-submit');

class _AddCall {
  const _AddCall({
    required this.prompt,
    required this.lyrics,
    required this.vocalStyle,
    required this.language,
    required this.targetDurationSec,
    required this.waitPolicy,
  });

  final String prompt;
  final String? lyrics;
  final String? vocalStyle;
  final String language;
  final int targetDurationSec;
  final WaitPolicy waitPolicy;
}

/// RoomController stands in for the real notifier so widget tests never touch
/// the network or a WebSocket.
class _FakeRoomController extends RoomController {
  _FakeRoomController(this._initial);

  final RoomState _initial;

  final List<_AddCall> addCalls = <_AddCall>[];
  final List<({String requestId, WaitPolicy policy})> waitPolicyCalls =
      <({String requestId, WaitPolicy policy})>[];
  final List<int> selectedTabs = <int>[];

  Future<CreateSongRequestResponse> Function(_AddCall call)? onAdd;

  Future<SetWaitPolicyResponse> Function(String requestId, WaitPolicy policy)?
  onSetWaitPolicy;

  @override
  RoomState build() => _initial;

  RoomState get currentRoom => state;

  void emit(RoomState next) {
    state = next;
  }

  void emitSnapshot(RoomSnapshotDto snapshot) {
    state = state.copyWith(snapshot: snapshot);
  }

  @override
  Future<CreateSongRequestResponse> add({
    required String prompt,
    String? lyrics,
    String? vocalStyle,
    String? language,
    int? targetDurationSec,
    WaitPolicy? waitPolicy,
    String? idempotencyKey,
  }) async {
    final _AddCall call = _AddCall(
      prompt: prompt,
      lyrics: lyrics,
      vocalStyle: vocalStyle,
      language: language ?? '',
      targetDurationSec: targetDurationSec ?? 0,
      waitPolicy: waitPolicy ?? WaitPolicy.wait,
    );
    addCalls.add(call);
    final Future<CreateSongRequestResponse> Function(_AddCall)? handler = onAdd;
    if (handler == null) throw StateError('onAdd is not configured');
    return handler(call);
  }

  @override
  Future<SetWaitPolicyResponse> setWaitPolicy(
    String requestId,
    WaitPolicy waitPolicy, {
    String? fallbackTrackId,
  }) async {
    waitPolicyCalls.add((requestId: requestId, policy: waitPolicy));
    final Future<SetWaitPolicyResponse> Function(String, WaitPolicy)? handler =
        onSetWaitPolicy;
    if (handler == null) throw StateError('onSetWaitPolicy is not configured');
    return handler(requestId, waitPolicy);
  }

  @override
  void selectTab(int index) {
    selectedTabs.add(index);
    state = state.copyWith(selectedTab: index);
  }
}

RoomState _roomState(RoomSnapshotDto snapshot, {int selectedTab = 0}) {
  return RoomState(
    snapshot: snapshot,
    connection: ConnectionPhase.connected,
    selectedTab: selectedTab,
  );
}

RoomSnapshotDto _snapshot(
  List<Map<String, dynamic>> generationQueue, {
  int version = 1,
}) {
  return RoomSnapshotDto.fromJson(
    snapshotJson(version: version, generationQueue: generationQueue),
  );
}

CreateSongRequestResponse _queuedResponse({
  String id = 'req-1',
  int? queuePosition = 1,
  int? etaSeconds = 42,
  String waitPolicy = 'wait',
}) {
  return CreateSongRequestResponse(
    outcome: CreateSongRequestOutcome.queued,
    request: SongRequestDto.fromJson(
      requestJson(
        id: id,
        queuePosition: queuePosition,
        etaSeconds: etaSeconds,
        waitPolicy: waitPolicy,
        requesterSessionId: 'session-1',
      ),
    ),
    reusedTrack: null,
    similarTracks: const <TrackDto>[],
    radioStateBrief: null,
  );
}

CreateSongRequestResponse _cacheHitResponse() {
  return CreateSongRequestResponse(
    outcome: CreateSongRequestOutcome.cacheHit,
    request: null,
    reusedTrack: TrackDto.fromJson(
      trackJson(id: 'track-cached', title: '雨夜末班车'),
    ),
    similarTracks: const <TrackDto>[],
    radioStateBrief: null,
  );
}

Future<_FakeRoomController> _pumpRequestPage(
  WidgetTester tester, {
  required RoomState initialState,
  String sessionId = 'session-1',
  Size size = const Size(393, 852),
  EdgeInsets viewInsets = EdgeInsets.zero,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final _FakeRoomController fake = _FakeRoomController(initialState);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        roomControllerProvider.overrideWith(() => fake),
        clientSessionIdProvider.overrideWith((Ref ref) async => sessionId),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (BuildContext context, Widget? child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              viewInsets: viewInsets,
              padding: const EdgeInsets.only(top: 44, bottom: 34),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: const Scaffold(body: RequestPage()),
      ),
    ),
  );
  // Let the async clientSessionIdProvider resolve.
  await tester.pump();
  await tester.pump();
  return fake;
}

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

String _fieldText(WidgetTester tester, Key key) {
  return tester.widget<TextField>(find.byKey(key)).controller!.text;
}

Color _waitOptionBorder(WidgetTester tester, String wire) {
  final Finder container = find.descendant(
    of: find.byKey(ValueKey<String>('request-wait-policy-$wire')),
    matching: find.byType(Container),
  );
  final BoxDecoration decoration =
      tester.widget<Container>(container.first).decoration! as BoxDecoration;
  final Border border = decoration.border! as Border;
  return border.bottom.color;
}

void main() {
  group('RequestPage', () {
    testWidgets(
      'renders the warm-paper layout with no own Scaffold and no bottom nav',
      (WidgetTester tester) async {
        await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );

        expect(find.text('把此刻，\n说成一首歌。'), findsOneWidget);
        expect(find.text('写下一个场景、一种声音，\n或一句心事…'), findsOneWidget);
        expect(find.text('更多定制'), findsOneWidget);
        expect(find.text('人声 · 语言 · 时长 · 歌词'), findsOneWidget);
        expect(find.text('从这些声音开始'), findsOneWidget);
        expect(find.text('雨夜城市民谣'), findsOneWidget);
        expect(find.text('深夜 Lo-Fi'), findsOneWidget);
        expect(find.text('80 年代合成器流行'), findsOneWidget);
        expect(find.text('温柔木吉他'), findsOneWidget);
        expect(find.text('请她唱这一首'), findsOneWidget);
        expect(find.text('成形之前，可等新歌，也可先听旧曲'), findsOneWidget);
        expect(
          find.text('AI 主播暖暖会据此生成歌曲；\n点歌内容会显示在公开歌单中，请勿填写敏感信息。'),
          findsOneWidget,
        );

        final Finder scope = find.descendant(
          of: find.byType(RequestPage),
          matching: find.byType(RadioSurfaceScope),
        );
        expect(scope, findsOneWidget);
        expect(
          tester.widget<RadioSurfaceScope>(scope.first).surface,
          RadioSurface.paper,
        );
        expect(
          find.descendant(
            of: find.byType(RequestPage),
            matching: find.byType(AtmosphereBackdrop),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(RequestPage),
            matching: find.byType(Scaffold),
          ),
          findsNothing,
        );
        expect(find.byType(TextBottomNav), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty, whitespace and overlong prompts never submit and explain inline',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );

        expect(
          tester.widget<PrimaryPillButton>(find.byKey(_submitKey)).onPressed,
          isNull,
        );
        await tester.tap(find.byKey(_submitKey));
        await tester.pump();
        expect(find.text('写一句想听的吧。'), findsOneWidget);
        expect(fake.addCalls, isEmpty);

        await tester.enterText(find.byKey(_promptKey), '   \n  ');
        await tester.pump();
        expect(
          tester.widget<PrimaryPillButton>(find.byKey(_submitKey)).onPressed,
          isNull,
        );
        await tester.tap(find.byKey(_submitKey));
        await tester.pump();
        expect(find.text('写一句想听的吧。'), findsOneWidget);
        expect(fake.addCalls, isEmpty);

        await tester.enterText(find.byKey(_promptKey), '字' * 301);
        await tester.pump();
        expect(
          tester.widget<PrimaryPillButton>(find.byKey(_submitKey)).onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(_submitKey));
        await tester.pump();
        expect(find.text('点歌描述最多 300 字，请精简后重试。'), findsOneWidget);
        expect(fake.addCalls, isEmpty);
      },
    );

    testWidgets(
      'inspiration fills the prompt and advanced fields are submitted',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );
        fake.onAdd = (_AddCall call) async {
          fake.emit(
            _roomState(
              _snapshot(<Map<String, dynamic>>[
                requestJson(
                  id: 'req-77',
                  queuePosition: 2,
                  etaSeconds: 130,
                  requesterSessionId: 'session-1',
                  prompt: call.prompt,
                ),
              ], version: 2),
            ),
          );
          return _queuedResponse(
            id: 'req-77',
            queuePosition: 2,
            etaSeconds: 130,
          );
        };

        await tester.tap(find.text('雨夜城市民谣'));
        await tester.pump();
        expect(_fieldText(tester, _promptKey), '雨夜城市民谣');

        await tester.enterText(find.byKey(_promptKey), '  雨夜里的城市民谣  ');
        await tester.pump();

        await tester.tap(find.byKey(_toggleKey));
        await tester.pump();
        expect(find.text('人声风格'), findsOneWidget);
        expect(find.text('语言'), findsOneWidget);
        expect(find.text('时长'), findsOneWidget);
        expect(find.text('歌词'), findsOneWidget);
        final Slider initialDuration = tester.widget<Slider>(
          find.byKey(_durationKey),
        );
        expect(initialDuration.value, 210);
        expect(initialDuration.max, 300);

        await tester.ensureVisible(find.byKey(_vocalKey));
        await tester.pump();
        await tester.enterText(find.byKey(_vocalKey), ' 轻柔女声 ');

        await tester.ensureVisible(find.byKey(_languageKey));
        await tester.pump();
        await tester.tap(find.byKey(_languageKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final Finder english = find.text('英文').hitTestable();
        expect(english, findsOneWidget);
        await tester.tap(english);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.widget<DropdownButton<String>>(find.byKey(_languageKey)).value,
          'en',
        );

        await tester.ensureVisible(find.byKey(_durationKey));
        await tester.pump();
        tester.widget<Slider>(find.byKey(_durationKey)).onChanged!(75);
        await tester.pump();
        expect(find.text('75 秒'), findsOneWidget);

        await tester.ensureVisible(find.byKey(_lyricsKey));
        await tester.pump();
        await tester.enterText(find.byKey(_lyricsKey), ' 沿着路灯走回家 ');

        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);

        expect(fake.addCalls, hasLength(1));
        final _AddCall call = fake.addCalls.single;
        expect(call.prompt, '雨夜里的城市民谣');
        expect(call.vocalStyle, '轻柔女声');
        expect(call.lyrics, '沿着路灯走回家');
        expect(call.language, 'en');
        expect(call.targetDurationSec, 75);
        expect(call.waitPolicy, WaitPolicy.wait);

        expect(find.text('已排第 2 位 · 约 2:10'), findsOneWidget);
        expect(find.text('等新歌'), findsOneWidget);
        expect(find.text('先听旧曲'), findsOneWidget);
        expect(find.text('你已有一首正在生成。'), findsOneWidget);
        expect(
          tester.widget<PrimaryPillButton>(find.byKey(_submitKey)).label,
          '去歌单查看进度',
        );
        // Success clears the draft and collapses the advanced fields.
        expect(_fieldText(tester, _promptKey), isEmpty);
        expect(find.text('人声风格'), findsNothing);
        expect(_waitOptionBorder(tester, 'wait'), RadioTokens.signal);

        fake.onSetWaitPolicy = (String requestId, WaitPolicy policy) async {
          final SongRequestDto updated = SongRequestDto.fromJson(
            requestJson(
              id: requestId,
              waitPolicy: policy.wire,
              queuePosition: 2,
              etaSeconds: 130,
              requesterSessionId: 'session-1',
            ),
          );
          return SetWaitPolicyResponse(
            request: updated,
            fallbackTrack: policy == WaitPolicy.oldFirst
                ? TrackDto.fromJson(trackJson(id: 'track-old', title: '旧曲'))
                : null,
          );
        };

        await tester.tap(find.text('先听旧曲'));
        await _flush(tester);
        expect(fake.waitPolicyCalls, hasLength(1));
        expect(fake.waitPolicyCalls.single.requestId, 'req-77');
        expect(fake.waitPolicyCalls.single.policy, WaitPolicy.oldFirst);
        expect(find.text('《旧曲》先陪你等。'), findsOneWidget);
        expect(_waitOptionBorder(tester, 'old_first'), RadioTokens.signal);
        expect(_waitOptionBorder(tester, 'wait'), Colors.transparent);

        await tester.tap(find.text('等新歌'));
        await _flush(tester);
        expect(fake.waitPolicyCalls, hasLength(2));
        expect(fake.waitPolicyCalls.last.policy, WaitPolicy.wait);
        expect(find.text('新歌成形前，暖暖会陪着你。'), findsOneWidget);
        expect(_waitOptionBorder(tester, 'wait'), RadioTokens.signal);
      },
    );

    testWidgets('submitting keeps the draft and blocks duplicate taps', (
      WidgetTester tester,
    ) async {
      final _FakeRoomController fake = await _pumpRequestPage(
        tester,
        initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
      );
      final Completer<CreateSongRequestResponse> completer =
          Completer<CreateSongRequestResponse>();
      fake.onAdd = (_AddCall call) => completer.future;

      await tester.enterText(find.byKey(_promptKey), '写一首雨夜歌');
      await tester.pump();
      await tester.tap(find.byKey(_submitKey));
      await tester.pump();

      expect(fake.addCalls, hasLength(1));
      expect(find.text('正在交给暖暖…'), findsOneWidget);
      final PrimaryPillButton submitting = tester.widget<PrimaryPillButton>(
        find.byKey(_submitKey),
      );
      expect(submitting.isLoading, isTrue);
      expect(submitting.onPressed, isNull);
      expect(find.byKey(_submitKey), findsOneWidget);
      expect(_fieldText(tester, _promptKey), '写一首雨夜歌');

      await tester.tap(find.byKey(_submitKey));
      await tester.pump();
      expect(fake.addCalls, hasLength(1));

      fake.emit(
        _roomState(
          _snapshot(<Map<String, dynamic>>[
            requestJson(
              id: 'req-5',
              queuePosition: 1,
              etaSeconds: 42,
              requesterSessionId: 'session-1',
            ),
          ], version: 2),
        ),
      );
      completer.complete(_queuedResponse(id: 'req-5'));
      await _flush(tester);

      expect(find.text('已排第 1 位 · 约 0:42'), findsOneWidget);
      expect(find.text('正在交给暖暖…'), findsNothing);
      expect(_fieldText(tester, _promptKey), isEmpty);
    });

    testWidgets('cache hit shows the calm confirmation', (
      WidgetTester tester,
    ) async {
      final _FakeRoomController fake = await _pumpRequestPage(
        tester,
        initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
      );
      fake.onAdd = (_AddCall call) async => _cacheHitResponse();

      await tester.enterText(find.byKey(_promptKey), '雨夜的末班车');
      await tester.pump();
      await tester.tap(find.byKey(_submitKey));
      await _flush(tester);

      expect(fake.addCalls, hasLength(1));
      expect(find.text('曲库里已有这一首，已为你排入'), findsOneWidget);
      expect(find.text('等新歌'), findsNothing);
      expect(_fieldText(tester, _promptKey), isEmpty);
    });

    testWidgets(
      'own active request shows the limit hint and opens the queue tab',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(
            _snapshot(<Map<String, dynamic>>[
              requestJson(
                id: 'req-active',
                status: 'generating',
                requesterSessionId: 'session-1',
                queuePosition: 1,
                etaSeconds: 30,
              ),
            ]),
          ),
        );

        expect(find.text('你已有一首正在生成。'), findsOneWidget);
        final PrimaryPillButton button = tester.widget<PrimaryPillButton>(
          find.byKey(_submitKey),
        );
        expect(button.label, '去歌单查看进度');
        expect(button.onPressed, isNotNull);

        await tester.enterText(find.byKey(_promptKey), '不要重复提交');
        await tester.pump();
        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);

        expect(fake.addCalls, isEmpty);
        expect(fake.selectedTabs, <int>[TextBottomNav.queueIndex]);
      },
    );

    testWidgets(
      'another session\'s active request does not block this listener',
      (WidgetTester tester) async {
        await _pumpRequestPage(
          tester,
          initialState: _roomState(
            _snapshot(<Map<String, dynamic>>[
              requestJson(
                id: 'req-other',
                requesterSessionId: 'session-other',
                queuePosition: 1,
                etaSeconds: 30,
              ),
            ]),
          ),
        );

        expect(find.text('你已有一首正在生成。'), findsNothing);
        final PrimaryPillButton button = tester.widget<PrimaryPillButton>(
          find.byKey(_submitKey),
        );
        expect(button.label, '请她唱这一首');
        expect(button.onPressed, isNull);
      },
    );

    testWidgets(
      'API errors stay inline and keep the draft; limit errors link to queue',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );
        fake.onAdd = (_AddCall call) async {
          throw RadioApiException(code: 'STORAGE_HARD_CAP_REACHED');
        };

        await tester.enterText(find.byKey(_promptKey), '留住的草稿');
        await tester.pump();
        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);

        expect(find.text('曲库暂满，先听一会儿已有的歌。'), findsOneWidget);
        expect(_fieldText(tester, _promptKey), '留住的草稿');
        expect(find.text('去歌单查看进度'), findsNothing);

        fake.onAdd = (_AddCall call) async {
          throw RadioApiException(code: 'SESSION_ACTIVE_REQUEST_LIMIT');
        };
        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);

        expect(fake.addCalls, hasLength(2));
        expect(find.text('你已有一首正在生成。'), findsAtLeastNWidgets(1));
        expect(find.text('去歌单查看进度'), findsOneWidget);
        await tester.tap(find.text('去歌单查看进度'));
        await tester.pump();
        expect(fake.selectedTabs, <int>[TextBottomNav.queueIndex]);
        expect(_fieldText(tester, _promptKey), '留住的草稿');
      },
    );

    testWidgets(
      'wait-policy failure rolls the selection back and shows the message',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );
        fake.onAdd = (_AddCall call) async {
          fake.emit(
            _roomState(
              _snapshot(<Map<String, dynamic>>[
                requestJson(
                  id: 'req-9',
                  requesterSessionId: 'session-1',
                  queuePosition: 1,
                  etaSeconds: 30,
                ),
              ], version: 2),
            ),
          );
          return _queuedResponse(id: 'req-9', queuePosition: 1, etaSeconds: 30);
        };
        fake.onSetWaitPolicy = (String requestId, WaitPolicy policy) async {
          throw RadioApiException(code: 'REQUEST_NOT_FOUND');
        };

        await tester.enterText(find.byKey(_promptKey), '切换失败的等待');
        await tester.pump();
        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);
        expect(_waitOptionBorder(tester, 'wait'), RadioTokens.signal);

        await tester.tap(find.text('先听旧曲'));
        await _flush(tester);

        expect(fake.waitPolicyCalls, hasLength(1));
        expect(fake.waitPolicyCalls.single.policy, WaitPolicy.oldFirst);
        expect(find.text('这首歌的请求已经不在了。'), findsOneWidget);
        expect(_waitOptionBorder(tester, 'wait'), RadioTokens.signal);
        expect(_waitOptionBorder(tester, 'old_first'), Colors.transparent);
        expect(find.text('《旧曲》先陪你等。'), findsNothing);
      },
    );

    testWidgets('queued confirmation clears when the request turns terminal', (
      WidgetTester tester,
    ) async {
      final _FakeRoomController fake = await _pumpRequestPage(
        tester,
        initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
      );
      fake.onAdd = (_AddCall call) async {
        fake.emit(
          _roomState(
            _snapshot(<Map<String, dynamic>>[
              requestJson(
                id: 'req-3',
                requesterSessionId: 'session-1',
                queuePosition: 1,
                etaSeconds: 20,
              ),
            ], version: 2),
          ),
        );
        return _queuedResponse(id: 'req-3', queuePosition: 1, etaSeconds: 20);
      };

      await tester.enterText(find.byKey(_promptKey), '终态清理');
      await tester.pump();
      await tester.tap(find.byKey(_submitKey));
      await _flush(tester);
      expect(find.text('已排第 1 位 · 约 0:20'), findsOneWidget);

      fake.emitSnapshot(
        _snapshot(<Map<String, dynamic>>[
          requestJson(
            id: 'req-3',
            status: 'failed',
            requesterSessionId: 'session-1',
            queuePosition: 1,
            etaSeconds: 20,
          ),
        ], version: 3),
      );
      await tester.pump();

      expect(find.text('已排第 1 位 · 约 0:20'), findsNothing);
      expect(find.text('等新歌'), findsNothing);
      expect(find.text('先听旧曲'), findsNothing);
      expect(find.text('你已有一首正在生成。'), findsNothing);
    });

    testWidgets(
      'queued confirmation clears when the request disappears from the snapshot',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
        );
        fake.onAdd = (_AddCall call) async {
          fake.emit(
            _roomState(
              _snapshot(<Map<String, dynamic>>[
                requestJson(
                  id: 'req-4',
                  requesterSessionId: 'session-1',
                  queuePosition: 1,
                  etaSeconds: 20,
                ),
              ], version: 2),
            ),
          );
          return _queuedResponse(id: 'req-4', queuePosition: 1, etaSeconds: 20);
        };

        await tester.enterText(find.byKey(_promptKey), '消失清理');
        await tester.pump();
        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);
        expect(find.text('已排第 1 位 · 约 0:20'), findsOneWidget);

        fake.emit(
          _roomState(_snapshot(const <Map<String, dynamic>>[], version: 3)),
        );
        await tester.pump();

        expect(find.text('已排第 1 位 · 约 0:20'), findsNothing);
        expect(find.text('等新歌'), findsNothing);
      },
    );

    testWidgets(
      '393x852 with keyboard insets, expanded fields and queued result never overflows',
      (WidgetTester tester) async {
        final _FakeRoomController fake = await _pumpRequestPage(
          tester,
          initialState: _roomState(_snapshot(const <Map<String, dynamic>>[])),
          viewInsets: const EdgeInsets.only(bottom: 300),
        );
        fake.onAdd = (_AddCall call) async {
          fake.emit(
            _roomState(
              _snapshot(<Map<String, dynamic>>[
                requestJson(
                  id: 'req-6',
                  requesterSessionId: 'session-1',
                  queuePosition: 2,
                  etaSeconds: 70,
                ),
              ], version: 2),
            ),
          );
          return _queuedResponse(id: 'req-6', queuePosition: 2, etaSeconds: 70);
        };

        await tester.enterText(find.byKey(_promptKey), '键盘里的点歌');
        await tester.pump();
        await tester.tap(find.byKey(_toggleKey));
        await tester.pump();

        // The primary action remains above the keyboard.
        final Rect buttonRect = tester.getRect(find.byKey(_submitKey));
        expect(buttonRect.bottom, lessThanOrEqualTo(852 - 300 + 0.01));
        expect(buttonRect.top, greaterThanOrEqualTo(44.0));

        await tester.ensureVisible(find.byKey(_vocalKey));
        await tester.pump();
        await tester.enterText(find.byKey(_vocalKey), '轻柔女声');
        await tester.ensureVisible(find.byKey(_lyricsKey));
        await tester.pump();
        await tester.enterText(find.byKey(_lyricsKey), '一盏路灯，一场雨');

        await tester.tap(find.byKey(_submitKey));
        await _flush(tester);

        expect(find.text('已排第 2 位 · 约 1:10'), findsOneWidget);
        expect(find.text('等新歌'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
