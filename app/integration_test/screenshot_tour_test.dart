import 'package:ai_radio/src/app/launch_radio_app.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Drives the real app through its minimal screens and prints [SHOT] markers
/// so a host-side script can capture adb/simctl screenshots during real holds.
/// Not an assertion suite: pair it with launch_e2e_test.dart for checks.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('screenshot tour markers', (WidgetTester tester) async {
    final ProviderContainer container = ProviderContainer();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const LaunchRadioApp(),
      ),
    );

    await _waitFor(
      tester,
      () =>
          find.byKey(LaunchKeys.welcomeGate).evaluate().isNotEmpty ||
          find.byKey(LaunchKeys.splash).evaluate().isNotEmpty,
      label: 'welcome or splash',
    );
    await _waitFor(
      tester,
      () =>
          find.byKey(LaunchKeys.welcomeGate).evaluate().isNotEmpty ||
          find.byKey(LaunchKeys.onAirTrackTitle).evaluate().isNotEmpty,
      label: 'welcome or shell',
    );
    if (find.byKey(LaunchKeys.welcomeGate).evaluate().isNotEmpty) {
      await _hold(tester, const Duration(milliseconds: 1400));
      debugPrint('[SHOT] welcome');
      await _hold(tester, const Duration(seconds: 4));
      await _tap(tester, LaunchKeys.welcomeStartButton);
    }
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.onAirTrackTitle).evaluate().isNotEmpty,
      label: 'on air track',
      timeout: const Duration(seconds: 35),
    );
    await _hold(tester, const Duration(milliseconds: 2200));
    debugPrint('[SHOT] onair');
    await _hold(tester, const Duration(seconds: 4));

    await _tap(tester, LaunchKeys.tabRequest);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.requestPromptInput).evaluate().isNotEmpty,
      label: 'request form',
    );
    await _hold(tester, const Duration(milliseconds: 700));
    debugPrint('[SHOT] request');
    await _hold(tester, const Duration(seconds: 4));
    await tester.enterText(
      find.byKey(LaunchKeys.requestPromptInput),
      'Morning sunlight acoustic indie folk',
    );
    await _hold(tester, const Duration(milliseconds: 350));
    await _tap(tester, LaunchKeys.requestSubmitButton);
    await _waitFor(
      tester,
      () =>
          find.byKey(LaunchKeys.requestResultCard).evaluate().isNotEmpty ||
          find.byKey(LaunchKeys.requestError).evaluate().isNotEmpty,
      label: 'request result',
      timeout: const Duration(seconds: 25),
    );
    try {
      await tester.ensureVisible(find.byKey(LaunchKeys.requestResultCard));
      await tester.pump();
    } catch (_) {}
    await _hold(tester, const Duration(milliseconds: 800));
    debugPrint('[SHOT] request_result');
    await _hold(tester, const Duration(seconds: 4));

    await _tap(tester, LaunchKeys.tabLibrary);
    await _waitFor(
      tester,
      () =>
          find.byKey(LaunchKeys.libraryCount).evaluate().isNotEmpty &&
          !_textOf(
            tester,
            LaunchKeys.libraryCount,
          ).toLowerCase().contains('loading'),
      label: 'library',
      timeout: const Duration(seconds: 20),
    );
    await _hold(tester, const Duration(milliseconds: 1500));
    debugPrint('[SHOT] library');
    await _hold(tester, const Duration(seconds: 4));

    await _tap(tester, LaunchKeys.tabOnAir);
    await _hold(tester, const Duration(milliseconds: 600));
    await _tap(tester, LaunchKeys.onAirMoreButton);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.onAirMoreSheet).evaluate().isNotEmpty,
      label: 'on air more sheet',
    );
    await _hold(tester, const Duration(milliseconds: 250));
    await _tap(tester, LaunchKeys.onAirReportButton);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.reportSheet).evaluate().isNotEmpty,
      label: 'report sheet',
    );
    await _hold(tester, const Duration(milliseconds: 700));
    debugPrint('[SHOT] report');
    await _hold(tester, const Duration(seconds: 4));
    await _tap(tester, LaunchKeys.reportCloseButton);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.reportSheet).evaluate().isEmpty,
      label: 'report closed',
    );
    await _hold(tester, const Duration(milliseconds: 400));
    await _tap(tester, LaunchKeys.settingsButton);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.settingsSheet).evaluate().isNotEmpty,
      label: 'settings sheet',
    );
    await _hold(tester, const Duration(milliseconds: 700));
    debugPrint('[SHOT] settings');
    await _hold(tester, const Duration(seconds: 4));
    await _tap(tester, LaunchKeys.settingsPrivacyLink);
    await _waitFor(
      tester,
      () => find.byKey(LaunchKeys.legalPageTitle).evaluate().isNotEmpty,
      label: 'legal page',
    );
    await _hold(tester, const Duration(milliseconds: 700));
    debugPrint('[SHOT] legal');
    await _hold(tester, const Duration(seconds: 4));

    try {
      await container.read(timelineControllerProvider.notifier).pause();
    } catch (_) {}
    await _hold(tester, const Duration(milliseconds: 200));
    await tester.pumpWidget(const SizedBox.shrink());
    await _hold(tester, const Duration(milliseconds: 200));
    try {
      container.dispose();
    } catch (_) {}
    await _hold(tester, const Duration(milliseconds: 300));
    debugPrint('[SHOT] done');
  });
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  required String label,
  Duration timeout = const Duration(seconds: 25),
}) async {
  final Stopwatch watch = Stopwatch()..start();
  while (watch.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 100));
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('Timed out waiting for $label');
}

Future<void> _hold(WidgetTester tester, Duration duration) async {
  final Stopwatch watch = Stopwatch()..start();
  while (watch.elapsed < duration) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final Finder finder = find.byKey(key);
  await _waitFor(
    tester,
    () => finder.evaluate().isNotEmpty,
    label: 'widget $key',
    timeout: const Duration(seconds: 12),
  );
  try {
    await tester.ensureVisible(finder);
    await tester.pump();
  } catch (_) {}
  await tester.tap(finder);
  await tester.pump();
  await _hold(tester, const Duration(milliseconds: 200));
}

String _textOf(WidgetTester tester, Key key) {
  final Finder finder = find.byKey(key);
  if (finder.evaluate().isEmpty) return '';
  final Widget widget = tester.widget(finder);
  if (widget is Text) {
    return widget.data ?? widget.textSpan?.toPlainText() ?? '';
  }
  final Finder text = find.descendant(of: finder, matching: find.byType(Text));
  if (text.evaluate().isNotEmpty) {
    final Text t = tester.widget(text.first);
    return t.data ?? t.textSpan?.toPlainText() ?? '';
  }
  return '';
}
