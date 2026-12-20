import 'package:ai_radio/src/app/launch_radio_app.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:ai_radio/src/i18n/locale_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lean-launch E2E against the real local stack (API :3300, bootstrap :3320).
///
/// Run on Android real device with:
///   adb reverse tcp:3300 tcp:3300 && adb reverse tcp:3320 tcp:3320
///   flutter test integration_test/launch_e2e_test.dart -d `<device-id>`
/// On the iOS simulator 127.0.0.1 reaches the host directly.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'lean launch E2E: live playback, request, library, report, minimal settings',
    (WidgetTester tester) async {
      // This flow asserts the English source copy. Pin the persisted locale so
      // a non-English device or a previous manual run cannot change the UI out
      // from under those assertions.
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(launchLocalePreferenceKey, 'en');
      final ProviderContainer container = ProviderContainer();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const LaunchRadioApp(),
        ),
      );
      await _pumpFrames(tester, 4);

      // ------------------------------------------------------------------
      // 1. Bootstrap / gates / welcome
      // ------------------------------------------------------------------
      await _pumpUntil(
        tester,
        () =>
            find.byKey(LaunchKeys.splash).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.welcomeGate).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.onAirTrackTitle).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.maintenanceGate).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.updateGate).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 25),
        label: 'initial launch screen',
      );

      if (find.byKey(LaunchKeys.maintenanceGate).evaluate().isNotEmpty) {
        final String message = _textOf(tester, LaunchKeys.maintenanceMessage);
        fail('Station reported maintenance during E2E: $message');
      }
      if (find.byKey(LaunchKeys.updateGate).evaluate().isNotEmpty) {
        fail(
          'Update gate blocked E2E: bootstrap min_supported_version is newer than 1.0.0',
        );
      }

      if (find.byKey(LaunchKeys.welcomeGate).evaluate().isNotEmpty) {
        expect(find.text('AI-generated music'), findsOneWidget);
        expect(find.byKey(LaunchKeys.welcomeAgeNote), findsOneWidget);
        expect(find.text("I'm 18 or older."), findsNothing);
        await _tapKey(tester, LaunchKeys.welcomeStartButton);
        debugPrint(
          '[E2E] welcome gate: one click on Start listening (18+ is a footer note)',
        );
      } else {
        debugPrint(
          '[E2E] welcome already confirmed; launching straight into shell',
        );
      }

      // ------------------------------------------------------------------
      // 2. Live track loads and plays (AAC m4a over HTTP timeline)
      // ------------------------------------------------------------------
      await _pumpUntil(
        tester,
        () {
          final TimelineState state = container.read(
            timelineControllerProvider,
          );
          return state.trackId != null &&
              (state.phase == TimelinePhase.playing ||
                  state.phase == TimelinePhase.paused) &&
              find.byKey(LaunchKeys.onAirTrackTitle).evaluate().isNotEmpty;
        },
        timeout: const Duration(seconds: 35),
        label: 'live track to load and start playing',
      );

      TimelineState state = container.read(timelineControllerProvider);
      if (state.phase == TimelinePhase.paused) {
        await _tapKey(tester, LaunchKeys.onAirPlayPause);
        await _pumpUntil(
          tester,
          () =>
              container.read(timelineControllerProvider).phase ==
              TimelinePhase.playing,
          timeout: const Duration(seconds: 15),
          label: 'playback after tapping play',
        );
        state = container.read(timelineControllerProvider);
      }
      expect(
        state.source,
        TimelineSource.live,
        reason: 'E2E expects the live timeline, not fallback',
      );
      expect(state.trackId, isNotNull);
      expect(state.title, isNotEmpty);
      expect(_textOf(tester, LaunchKeys.onAirStatusLabel), 'Live');
      expect(_textOf(tester, LaunchKeys.onAirAiNote), 'AI-generated music');
      _expectNoOpsText(tester, surface: 'On Air');
      final String titleLabel = _textOf(tester, LaunchKeys.onAirTrackTitle);
      expect(titleLabel, state.title);
      debugPrint(
        '[E2E] live track loaded: "${state.title}" offset=${state.positionSec.toStringAsFixed(2)}s '
        'rtt=${state.rttMs}ms schedule_version=${state.scheduleVersion}',
      );

      // Verify the native player's real position and the displayed timecode
      // advance by more than 2 seconds while the source is live.
      final _Advance firstAdvance = await _expectAdvancing(tester, container);
      debugPrint('[E2E] first advance: $firstAdvance');

      // Pause locally, confirm the cursor freezes, then tap play to resume live.
      await _tapKey(tester, LaunchKeys.onAirPlayPause);
      await _pumpUntil(
        tester,
        () =>
            container.read(timelineControllerProvider).phase ==
            TimelinePhase.paused,
        timeout: const Duration(seconds: 10),
        label: 'local pause',
      );
      expect(_textOf(tester, LaunchKeys.onAirStatusLabel), 'Paused');
      final double frozen = container
          .read(timelineControllerProvider)
          .positionSec;
      await _pumpFrames(
        tester,
        10,
        realDelay: const Duration(milliseconds: 100),
      );
      expect(
        container.read(timelineControllerProvider).positionSec,
        closeTo(frozen, 0.15),
        reason: 'paused local playback must not advance',
      );
      await _tapKey(tester, LaunchKeys.onAirPlayPause);
      await _pumpUntil(
        tester,
        () =>
            container.read(timelineControllerProvider).phase ==
            TimelinePhase.playing,
        timeout: const Duration(seconds: 20),
        label: 'resume live playback after tapping play',
      );
      await _realDelay(tester, const Duration(milliseconds: 600));
      final _Advance secondAdvance = await _expectAdvancing(tester, container);
      debugPrint('[E2E] second advance after pause/play: $secondAdvance');

      // ------------------------------------------------------------------
      // 3. Request: known prompt must return library_match
      // ------------------------------------------------------------------
      await _tapKey(tester, LaunchKeys.tabRequest);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.requestPromptInput).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        label: 'request form',
      );
      await tester.enterText(
        find.byKey(LaunchKeys.requestPromptInput),
        'Morning sunlight acoustic indie folk',
      );
      await tester.pump();
      await _realDelay(tester, const Duration(milliseconds: 200));
      await _tapKey(tester, LaunchKeys.requestSubmitButton);
      await _pumpUntil(
        tester,
        () =>
            find.byKey(LaunchKeys.requestResultCard).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.requestError).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 25),
        label: 'song request result',
      );
      if (find.byKey(LaunchKeys.requestError).evaluate().isNotEmpty) {
        final String error = _textOf(tester, LaunchKeys.requestError);
        fail('Song request failed in E2E: $error');
      }
      final String outcome = _textOf(tester, LaunchKeys.requestResultOutcome);
      final String resultTitle = _textOf(tester, LaunchKeys.requestResultTitle);
      final String resultEta = _textOf(tester, LaunchKeys.requestResultEta);
      debugPrint(
        '[E2E] request outcome="$outcome" title="$resultTitle" eta="$resultEta"',
      );
      expect(
        <String>["You're next.", "You're in line."],
        contains(outcome),
        reason:
            'Known prompt "Morning sunlight acoustic indie folk" should match the library',
      );
      expect(resultTitle, isNotEmpty);
      expect(resultEta, isNotEmpty);
      expect(find.byKey(LaunchKeys.requestResultReason), findsNothing);
      _expectNoOpsText(tester, surface: 'Request result');

      // Library: clean English metadata, no ops labels in the visible rows.
      await _tapKey(tester, LaunchKeys.tabLibrary);
      await _pumpUntil(
        tester,
        () =>
            find.byKey(LaunchKeys.libraryCount).evaluate().isNotEmpty &&
            !_textOf(
              tester,
              LaunchKeys.libraryCount,
            ).toLowerCase().contains('loading'),
        timeout: const Duration(seconds: 20),
        label: 'library to load',
      );
      await _realDelay(tester, const Duration(milliseconds: 300));
      expect(_textOf(tester, LaunchKeys.libraryCount), contains('song'));
      _expectNoOpsText(tester, surface: 'Library');
      expect(find.textContaining('AI-GENERATED'), findsNothing);
      final Iterable<Text> libraryTexts = tester.widgetList<Text>(
        find.byType(Text),
      );
      for (final Text text in libraryTexts) {
        final String value = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(
          RegExp(r'[\u4e00-\u9fff]').hasMatch(value),
          isFalse,
          reason: 'library should be clean English, found: $value',
        );
      }
      debugPrint(
        '[E2E] library loaded: ${_textOf(tester, LaunchKeys.libraryCount)}',
      );
      await _tapKey(tester, LaunchKeys.tabOnAir);
      await _pumpFrames(tester, 3);

      // ------------------------------------------------------------------
      // 4. Report from On Air
      // ------------------------------------------------------------------
      await _tapKey(tester, LaunchKeys.tabOnAir);
      await _pumpFrames(tester, 4);
      await _tapKey(tester, LaunchKeys.onAirMoreButton);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.onAirMoreSheet).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 12),
        label: 'on air more sheet',
      );
      await _tapKey(tester, LaunchKeys.onAirReportButton);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.reportSheet).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 12),
        label: 'report sheet',
      );
      await _tapKey(tester, LaunchKeys.reportReason('copyright'));
      await tester.enterText(
        find.byKey(LaunchKeys.reportDetailsInput),
        'E2E launch verification report (copyright test).',
      );
      await tester.pump();
      await _realDelay(tester, const Duration(milliseconds: 200));
      await _tapKey(tester, LaunchKeys.reportSubmitButton);
      await _pumpUntil(
        tester,
        () =>
            find.byKey(LaunchKeys.reportSuccess).evaluate().isNotEmpty ||
            find.byKey(LaunchKeys.reportError).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 20),
        label: 'report submission result',
      );
      if (find.byKey(LaunchKeys.reportError).evaluate().isNotEmpty) {
        fail(
          'Report submission failed in E2E: ${_textOf(tester, LaunchKeys.reportError)}',
        );
      }
      expect(find.byKey(LaunchKeys.reportSuccess), findsOneWidget);
      debugPrint('[E2E] report submitted: success panel visible');
      await _tapKey(tester, LaunchKeys.reportDoneButton);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.reportSheet).evaluate().isEmpty,
        timeout: const Duration(seconds: 10),
        label: 'report sheet to close',
      );

      // ------------------------------------------------------------------
      // 5. Settings: minimal About only (no flags/resync/TTL/RTT/schedule)
      // ------------------------------------------------------------------
      await _tapKey(tester, LaunchKeys.settingsButton);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.settingsSheet).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        label: 'settings sheet',
      );
      await _realDelay(tester, const Duration(milliseconds: 300));
      expect(
        _textOf(tester, LaunchKeys.settingsAiDisclosure),
        'Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.',
      );
      expect(_textOf(tester, LaunchKeys.settingsSupportEmail), contains('@'));
      expect(_textOf(tester, LaunchKeys.settingsAppVersion), contains('1.0.0'));
      _expectNoOpsText(tester, surface: 'Settings');
      expect(find.textContaining('Resync'), findsNothing);
      expect(find.textContaining('Feature flags'), findsNothing);
      debugPrint('[E2E] settings: minimal About content verified');

      // Legal page opens from the settings sheet and returns cleanly.
      await _tapKey(tester, LaunchKeys.settingsPrivacyLink);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.legalPageTitle).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        label: 'privacy policy page',
      );
      expect(_textOf(tester, LaunchKeys.legalPageTitle), 'Privacy Policy');
      expect(find.textContaining('radio-support@lodejs.org'), findsWidgets);
      await _tapKey(tester, LaunchKeys.legalBackButton);
      await _pumpUntil(
        tester,
        () => find.byKey(LaunchKeys.settingsButton).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
        label: 'back to shell from legal page',
      );
      await _pumpFrames(tester, 4);
      // Stop native playback and dispose the player before the test framework
      // checks for pending frame callbacks (including the player's position timers).
      await _cleanupE2E(tester, container);
      debugPrint('[E2E] ALL CHECKS PASSED');
    },
  );
}

Future<void> _cleanupE2E(
  WidgetTester tester,
  ProviderContainer container,
) async {
  try {
    await container.read(timelineControllerProvider.notifier).pause();
  } catch (_) {
    // Playback may already be stopped.
  }
  await _realDelay(tester, const Duration(milliseconds: 300));
  await tester.pumpWidget(const SizedBox.shrink());
  await _realDelay(tester, const Duration(milliseconds: 250));
  try {
    container.dispose();
  } catch (_) {
    // Already disposed.
  }
  await _realDelay(tester, const Duration(milliseconds: 350));
}

class _Advance {
  const _Advance({
    required this.trackId,
    required this.stateDelta,
    required this.playerDelta,
    required this.timecodeBefore,
    required this.timecodeAfter,
  });

  final String? trackId;
  final double stateDelta;
  final double playerDelta;
  final int timecodeBefore;
  final int timecodeAfter;

  @override
  String toString() =>
      'track=$trackId stateDelta=${stateDelta.toStringAsFixed(2)}s '
      'playerDelta=${playerDelta.toStringAsFixed(2)}s '
      'timecode $timecodeBefore -> $timecodeAfter';
}

Future<_Advance> _expectAdvancing(
  WidgetTester tester,
  ProviderContainer container,
) async {
  Object? lastReason;
  for (int attempt = 0; attempt < 3; attempt++) {
    final TimelineState before = container.read(timelineControllerProvider);
    if (before.playerPositionSec == null) {
      // Give the native player a moment to deliver its first position event.
      await _realDelay(tester, const Duration(milliseconds: 900));
    }
    final TimelineState start = container.read(timelineControllerProvider);
    if (start.playerPositionSec == null) {
      lastReason =
          'native player has not emitted a position yet (phase=${start.phase})';
      await _realDelay(tester, const Duration(milliseconds: 900));
      continue;
    }
    final int timeBefore = _parseTimecode(
      _textOf(tester, LaunchKeys.onAirPosition),
    );
    await _realDelay(tester, const Duration(milliseconds: 3200));
    final TimelineState end = container.read(timelineControllerProvider);
    if (end.trackId != start.trackId) {
      lastReason =
          'track changed during measurement (${start.trackId} -> ${end.trackId})';
      continue;
    }
    if (end.phase != TimelinePhase.playing) {
      lastReason = 'phase left playing during measurement: ${end.phase}';
      continue;
    }
    final double stateDelta = end.positionSec - start.positionSec;
    final double playerDelta =
        (end.playerPositionSec ?? 0) - (start.playerPositionSec ?? 0);
    final int timeAfter = _parseTimecode(
      _textOf(tester, LaunchKeys.onAirPosition),
    );
    if (stateDelta >= 2.0 && playerDelta >= 2.0) {
      return _Advance(
        trackId: end.trackId,
        stateDelta: stateDelta,
        playerDelta: playerDelta,
        timecodeBefore: timeBefore,
        timecodeAfter: timeAfter,
      );
    }
    lastReason =
        'position did not advance enough: stateDelta=$stateDelta playerDelta=$playerDelta';
  }
  fail('Playback position did not advance >2s while live: $lastReason');
}

Future<void> _pumpFrames(
  WidgetTester tester,
  int frames, {
  Duration step = const Duration(milliseconds: 80),
  Duration realDelay = Duration.zero,
}) async {
  for (int i = 0; i < frames; i++) {
    await tester.pump(step);
    if (realDelay > Duration.zero) {
      await Future<void>.delayed(realDelay);
    }
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 20),
  String? label,
}) async {
  final Stopwatch stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 100));
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail(
    'Timed out after ${timeout.inSeconds}s waiting for ${label ?? 'condition'}',
  );
}

Future<void> _realDelay(WidgetTester tester, Duration duration) async {
  final Stopwatch stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < duration) {
    await tester.pump(const Duration(milliseconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, Key key) async {
  final Finder finder = find.byKey(key);
  await _pumpUntil(
    tester,
    () => finder.evaluate().isNotEmpty,
    timeout: const Duration(seconds: 10),
    label: 'widget $key',
  );
  try {
    await tester.ensureVisible(finder);
    await tester.pump();
  } catch (_) {
    // Not inside a scrollable or already visible.
  }
  await tester.tap(finder);
  await tester.pump();
  await Future<void>.delayed(const Duration(milliseconds: 120));
  await tester.pump();
}

String _textOf(WidgetTester tester, Key key) {
  final Finder finder = find.byKey(key);
  expect(
    finder,
    findsOneWidget,
    reason: 'expected exactly one widget for $key',
  );
  final Widget widget = tester.widget(finder);
  if (widget is Text) {
    return widget.data ?? widget.textSpan?.toPlainText() ?? '';
  }
  // PrimaryPillButton / other composite widgets: read the first Text below.
  final Finder textFinder = find.descendant(
    of: finder,
    matching: find.byType(Text),
  );
  if (textFinder.evaluate().isNotEmpty) {
    final Text text = tester.widget<Text>(textFinder.first);
    return text.data ?? text.textSpan?.toPlainText() ?? '';
  }
  return '';
}

/// Guards against internal/ops wording leaking back into the launch UI.
void _expectNoOpsText(WidgetTester tester, {required String surface}) {
  final Iterable<Text> texts = tester.widgetList<Text>(find.byType(Text));
  final String joined = texts
      .map((Text text) => text.data ?? text.textSpan?.toPlainText() ?? '')
      .join('\n');
  final String lower = joined.toLowerCase();
  for (final String banned in <String>[
    'feature flags',
    'flags version',
    'resync',
    'degraded',
    'fallback',
    'ai radio · always on',
    'ace-music',
  ]) {
    expect(
      lower.contains(banned),
      isFalse,
      reason: '$surface must not show ops text "$banned"',
    );
  }
  for (final String pattern in <String>[
    r'\bttl\b',
    r'\brtt\b',
    r'\bschedul(e|ed|ing)?\b',
  ]) {
    expect(
      RegExp(pattern).hasMatch(lower),
      isFalse,
      reason: '$surface must not show ops text matching $pattern',
    );
  }
  expect(
    joined.contains('AI-GENERATED'),
    isFalse,
    reason: '$surface must not show the uppercase badge label',
  );
}

int _parseTimecode(String text) {
  final List<String> parts = text.trim().split(':');
  if (parts.length != 2) {
    throw FormatException('Unexpected timecode "$text"');
  }
  return int.parse(parts[0]) * 60 + int.parse(parts[1]);
}
