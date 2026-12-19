import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/design_system/radio_fonts.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:ai_radio/src/features/launch/launch_sleep_timer_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_widget_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  launchTest(
    'debug sleep timer offers a 45-second option that starts countdown',
    (WidgetTester tester) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.onAirMoreButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirMoreSheet));
      await tapKey(tester, LaunchKeys.onAirMenuSleep);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.sleepTimerSheet));
      await pumpFor(tester, const Duration(milliseconds: 250));

      // Normal options stay unchanged; the debug-only option is compiled in
      // for debug widget tests via kDebugMode.
      expect(find.byKey(LaunchKeys.sleepTimerOption(15)), findsOneWidget);
      expect(find.byKey(LaunchKeys.sleepTimerOption(30)), findsOneWidget);
      expect(find.byKey(LaunchKeys.sleepTimerOption(60)), findsOneWidget);
      expect(find.byKey(LaunchKeys.sleepTimerDebug45Seconds), findsOneWidget);
      expect(find.text('45 seconds (debug)'), findsOneWidget);

      await tapKey(tester, LaunchKeys.sleepTimerDebug45Seconds);
      await pumpFor(tester, const Duration(milliseconds: 200));
      final int remaining = h.state.sleepRemainingSec!;
      expect(remaining, inInclusiveRange(43, 45));
      expect(h.state.sleepTimerActive, isTrue);
      expect(
        textOf(tester, LaunchKeys.sleepTimerCountdown),
        'Sleep in ${formatSleepCountdown(remaining)}',
      );
      expect(h.state.phase, TimelinePhase.playing);
    },
  );
}
