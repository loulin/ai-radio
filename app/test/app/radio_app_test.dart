import 'package:ai_radio/src/core/audio/audio.dart';
import 'package:ai_radio/src/core/room/room.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/library/library_page.dart';
import 'package:ai_radio/src/features/live/live_page.dart';
import 'package:ai_radio/src/features/on_air/on_air_page.dart';
import 'package:ai_radio/src/features/queue/queue_page.dart';
import 'package:ai_radio/src/features/request/request_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shell_support.dart';

const ValueKey<String> _promptKey = ValueKey<String>('request-prompt');
const Key _liveCloseKey = Key('live-close-button');

/// Tab order mirrors RadioShell: 直播 / 点歌 / 歌单 / 曲库.
const List<Type> _tabPages = <Type>[
  OnAirPage,
  RequestPage,
  QueuePage,
  LibraryPage,
];

/// Night for 直播 and 曲库, paper for 点歌 and 歌单.
const List<RadioSurface> _navSurfaces = <RadioSurface>[
  RadioSurface.night,
  RadioSurface.paper,
  RadioSurface.paper,
  RadioSurface.night,
];

Finder _navLabel(int index) => find.descendant(
  of: find.byType(TextBottomNav),
  matching: find.text(TextBottomNav.labels[index]),
);

RadioSurfaceScope _navScope(WidgetTester tester) {
  final Finder scope = find.ancestor(
    of: find.byType(TextBottomNav),
    matching: find.byType(RadioSurfaceScope),
  );
  expect(scope, findsOneWidget);
  return tester.widget<RadioSurfaceScope>(scope);
}

Future<void> _flush(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

/// Never pumpAndSettle here: the live SignalWave animates forever.
Future<void> _tapNavTab(WidgetTester tester, int index) async {
  await tester.tap(_navLabel(index));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

/// The framework's AppLifecycleListener asserts the ordered transition:
/// resumed -> inactive -> hidden -> paused. Always walk it, never jump.
void _background(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

/// paused -> hidden -> inactive -> resumed.
void _foreground(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void _expectTabSelected(WidgetTester tester, int index) {
  expect(
    tester.widget<TextBottomNav>(find.byType(TextBottomNav)).currentIndex,
    index,
    reason: 'TextBottomNav.currentIndex mirrors RoomState.selectedTab',
  );
  expect(
    tester.widget<IndexedStack>(find.byType(IndexedStack)).index,
    index,
    reason: 'IndexedStack.index mirrors RoomState.selectedTab',
  );
  for (int page = 0; page < _tabPages.length; page++) {
    expect(
      find.byType(_tabPages[page]),
      page == index ? findsOneWidget : findsNothing,
      reason: 'only tab $index should be on stage',
    );
    expect(
      find.byType(_tabPages[page], skipOffstage: false),
      findsOneWidget,
      reason: 'tab $page must stay alive in the IndexedStack',
    );
  }

  final RadioSurface expected = _navSurfaces[index];
  expect(_navScope(tester).surface, expected);
  for (int label = 0; label < TextBottomNav.labels.length; label++) {
    final Text text = tester.widget<Text>(
      find.descendant(
        of: find.byType(TextBottomNav),
        matching: find.text(TextBottomNav.labels[label]),
      ),
    );
    expect(
      text.style?.color,
      label == index ? expected.palette.text : expected.palette.muted,
      reason: 'nav label $label paints with the $expected palette',
    );
  }
}

void main() {
  group('RadioApp shell', () {
    testWidgets('初始 tab=直播：四文字标签与四页 IndexedStack 已装配', (
      WidgetTester tester,
    ) async {
      final ShellHarness harness = ShellHarness();
      await harness.pumpApp(tester);

      final ProviderContainer container = harness.containerOf(tester);
      expect(container.read(roomControllerProvider).selectedTab, 0);
      expect(harness.room.refreshCalls, 0);
      _expectTabSelected(tester, 0);

      expect(find.text('MIDNIGHT FM'), findsOneWidget);
      expect(find.text('此刻在播'), findsOneWidget);
      expect(
        tester.widget<OnAirPage>(find.byType(OnAirPage)).onOpenLive,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('点四个文字标签切换 selectedTab / 可见页 / nav surface；草稿跨 tab 保留', (
      WidgetTester tester,
    ) async {
      final ShellHarness harness = ShellHarness();
      await harness.pumpApp(tester);
      final ProviderContainer container = harness.containerOf(tester);
      final Element requestElement = tester.element(
        find.byType(RequestPage, skipOffstage: false),
      );

      await _tapNavTab(tester, TextBottomNav.requestIndex);
      expect(container.read(roomControllerProvider).selectedTab, 1);
      expect(harness.room.selectTabCalls, <int>[1]);
      _expectTabSelected(tester, TextBottomNav.requestIndex);

      await tester.enterText(find.byKey(_promptKey), '雨夜里，留住的草稿');
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byKey(_promptKey)).controller!.text,
        '雨夜里，留住的草稿',
      );

      for (final int index in <int>[
        TextBottomNav.queueIndex,
        TextBottomNav.libraryIndex,
        TextBottomNav.liveIndex,
        TextBottomNav.requestIndex,
      ]) {
        await _tapNavTab(tester, index);
        expect(container.read(roomControllerProvider).selectedTab, index);
        _expectTabSelected(tester, index);
      }

      expect(harness.room.selectTabCalls, <int>[1, 2, 3, 0, 1]);
      expect(
        tester.widget<TextField>(find.byKey(_promptKey)).controller!.text,
        '雨夜里，留住的草稿',
      );
      expect(
        identical(
          tester.element(find.byType(RequestPage, skipOffstage: false)),
          requestElement,
        ),
        isTrue,
        reason: 'RequestPage state was kept instead of rebuilt per tab',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('切换 tab 不打断本机收听：AudioController 保持 listening 且端口未 stop', (
      WidgetTester tester,
    ) async {
      final ShellHarness harness = ShellHarness();
      await harness.pumpApp(tester);
      final ProviderContainer container = harness.containerOf(tester);
      expect(
        container.read(audioControllerProvider).phase,
        AudioPhase.notStarted,
      );

      await tester.tap(find.byType(PlayPauseButton));
      await _flush(tester);
      expect(harness.playback.startCalls, 1);
      expect(
        harness.playback.startedUris.single.toString(),
        'ws://127.0.0.1:4040/listen',
      );
      expect(harness.focus.activateCalls, 1);
      harness.playback.emit(AudioPlaybackStatus.playing);
      await _flush(tester);
      expect(
        container.read(audioControllerProvider).phase,
        AudioPhase.listening,
      );

      for (final int index in <int>[
        TextBottomNav.requestIndex,
        TextBottomNav.queueIndex,
        TextBottomNav.libraryIndex,
        TextBottomNav.liveIndex,
      ]) {
        await _tapNavTab(tester, index);
        expect(
          container.read(audioControllerProvider).phase,
          AudioPhase.listening,
        );
        expect(harness.playback.stopCalls, 0);
        expect(harness.playback.startCalls, 1);
      }
      expect(harness.playback.muteCalls, isEmpty);
      expect(
        tester.widget<PlayPauseButton>(find.byType(PlayPauseButton)).isPlaying,
        isTrue,
      );
      expect(find.text('暂停收听'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('直播页点「连麦」经 onOpenLive 进入 LivePage，路由可返回', (
      WidgetTester tester,
    ) async {
      final ShellHarness harness = ShellHarness();
      await harness.pumpApp(tester);

      expect(
        tester.widget<OnAirPage>(find.byType(OnAirPage)).onOpenLive,
        isNotNull,
      );
      final Finder liveButton = find.descendant(
        of: find.byType(OnAirPage),
        matching: find.text('连麦'),
      );
      expect(liveButton, findsOneWidget);
      await tester.ensureVisible(liveButton);
      await tester.pump();
      await tester.tap(liveButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump();

      expect(find.byType(LivePage), findsOneWidget);
      final ModalRoute<dynamic>? route = ModalRoute.of(
        tester.element(find.byType(LivePage)),
      );
      expect(route, isNotNull);
      expect(route!.isFirst, isFalse);

      await tester.tap(find.byKey(_liveCloseKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump();

      expect(find.byType(LivePage), findsNothing);
      expect(find.byType(OnAirPage), findsOneWidget);
      _expectTabSelected(tester, 0);
      expect(
        harness.containerOf(tester).read(roomControllerProvider).selectedTab,
        0,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'AppLifecycleState.resumed 触发 roomController.refresh()，卸载后不再响应',
      (WidgetTester tester) async {
        final ShellHarness harness = ShellHarness();
        await harness.pumpApp(tester);
        expect(harness.room.refreshCalls, 0);

        // inactive is part of the foreground transition, not a resume.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(harness.room.refreshCalls, 0);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(harness.room.refreshCalls, 1);

        _background(tester);
        expect(
          harness.room.refreshCalls,
          1,
          reason: 'hidden / paused are not a foreground resume',
        );
        _foreground(tester);
        await tester.pump();
        expect(harness.room.refreshCalls, 2);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        _background(tester);
        _foreground(tester);
        expect(
          harness.room.refreshCalls,
          2,
          reason: 'RadioApp.dispose removed its lifecycle observer',
        );
      },
    );

    testWidgets('selectedTab 越界时壳层回退直播且仍可正常切换 tab', (
      WidgetTester tester,
    ) async {
      final ShellHarness harness = ShellHarness(
        initial: shellRoomState(selectedTab: 99),
      );
      await harness.pumpApp(tester);

      expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
      expect(
        tester.widget<TextBottomNav>(find.byType(TextBottomNav)).currentIndex,
        0,
      );
      expect(find.byType(OnAirPage), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tapNavTab(tester, TextBottomNav.requestIndex);
      _expectTabSelected(tester, TextBottomNav.requestIndex);
    });
  });
}
