import 'dart:ui' as ui;

import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_widget_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  launchTest('semantic taps activate welcome, playback and settings controls', (
    WidgetTester tester,
  ) async {
    final LaunchTestHarness h = await pumpLaunchApp(
      tester,
      welcomeConfirmed: false,
    );
    await pumpUntilFound(tester, find.byKey(LaunchKeys.welcomeStartButton));
    final SemanticsHandle semantics = tester.ensureSemantics();

    void semanticTap(Key key) {
      final SemanticsNode node = tester.getSemantics(find.byKey(key));
      expect(
        node.getSemanticsData().hasAction(ui.SemanticsAction.tap),
        isTrue,
        reason: '$key must expose an accessibility tap action',
      );
      // ignore: deprecated_member_use
      tester.binding.pipelineOwner.semanticsOwner!.performAction(
        node.id,
        ui.SemanticsAction.tap,
      );
    }

    semanticTap(LaunchKeys.welcomeStartButton);
    await tester.pump();
    await pumpFor(tester, const Duration(milliseconds: 250));
    expect(
      h.state.phase,
      isNot(TimelinePhase.idle),
      reason: 'semantic tap on Start listening must enter start()',
    );
    await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
    await pumpFor(tester, const Duration(milliseconds: 250));
    expect(h.state.phase, TimelinePhase.playing);

    semanticTap(LaunchKeys.onAirPlayPause);
    await pumpFor(tester, const Duration(milliseconds: 250));
    expect(h.state.phase, TimelinePhase.paused);
    expect(h.port.playing, isFalse);

    semanticTap(LaunchKeys.onAirPlayPause);
    await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
    await pumpFor(tester, const Duration(milliseconds: 350));
    expect(h.state.phase, TimelinePhase.playing);
    expect(h.port.playing, isTrue);

    semanticTap(LaunchKeys.settingsButton);
    await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
    semantics.dispose();
  });
}
