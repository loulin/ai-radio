import 'package:ai_radio/src/core/launch/launch_flags.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/launch_widget_harness.dart';

LaunchFlagsSyncPolicy _fastPolicy({List<Duration>? backoffSteps}) {
  return LaunchFlagsSyncPolicy(
    minRefreshInterval: const Duration(milliseconds: 300),
    backoffSteps:
        backoffSteps ??
        const <Duration>[
          Duration(milliseconds: 200),
          Duration(milliseconds: 400),
          Duration(milliseconds: 600),
          Duration(milliseconds: 800),
        ],
    jitter: 0,
  );
}

FlagsSnapshot _snapshot(LaunchTestHarness h) =>
    h.container.read(launchFlagsControllerProvider).value!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  launchTest(
    'foreground periodic refresh is silent, conditional (ETag) and survives 304',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()..configTtlSec = 1;
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        backend: backend,
        syncPolicy: _fastPolicy(),
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      expect(backend.requestsTo('/v1/config'), hasLength(1));
      expect(_snapshot(h).flags.flagsVersion, 3);
      expect(find.textContaining('Resync'), findsNothing);

      backend.flagsVersion = 4;
      await pumpFor(tester, const Duration(milliseconds: 1300));
      expect(backend.requestsTo('/v1/config').length, greaterThanOrEqualTo(2));
      expect(_snapshot(h).flags.flagsVersion, 4);
      expect(
        backend.requestsTo('/v1/config')[1].headers['If-None-Match'],
        isNotNull,
      );

      final int before = backend.requestsTo('/v1/config').length;
      await pumpFor(tester, const Duration(milliseconds: 1300));
      expect(backend.requestsTo('/v1/config').length, greaterThan(before));
      expect(
        _snapshot(h).flags.flagsVersion,
        4,
        reason: 'a 304 response must keep the cached config',
      );
      expect(find.byKey(LaunchKeys.onAirTrackTitle), findsOneWidget);
    },
  );

  launchTest('resume from background triggers an immediate config refresh', (
    WidgetTester tester,
  ) async {
    final FakeLaunchBackend backend = FakeLaunchBackend()..configTtlSec = 1;
    final LaunchTestHarness h = await pumpLaunchApp(
      tester,
      backend: backend,
      syncPolicy: _fastPolicy(),
    );
    await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
    final int before = backend.requestsTo('/v1/config').length;
    backend.flagsVersion = 5;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpFor(tester, const Duration(milliseconds: 300));

    expect(backend.requestsTo('/v1/config').length, greaterThan(before));
    expect(_snapshot(h).flags.flagsVersion, 5);
  });

  launchTest(
    'dynamic maintenance gate stays in auto-sync and clears without a tap',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()..configTtlSec = 1;
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        backend: backend,
        syncPolicy: _fastPolicy(),
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      expect(
        h.container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );

      backend
        ..maintenance = true
        ..maintenanceMessage = 'Back with the night show at 03:00.'
        ..flagsVersion = 4;
      await pumpFor(tester, const Duration(milliseconds: 1400));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.maintenanceGate));
      expect(
        textOf(tester, LaunchKeys.maintenanceMessage),
        'Back with the night show at 03:00.',
      );
      expect(find.byKey(LaunchKeys.onAirTrackTitle), findsNothing);

      // The flags timer kept running behind the gate; clearing maintenance
      // from /v1/config must enter radio with no manual retry.
      backend
        ..maintenance = false
        ..maintenanceMessage = ''
        ..flagsVersion = 5;
      await pumpFor(tester, const Duration(milliseconds: 1400));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 200));
      expect(
        h.container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );
      expect(find.byKey(LaunchKeys.maintenanceGate), findsNothing);
    },
  );

  launchTest(
    'lowering the minimum version from /v1/config clears the update gate automatically',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..configTtlSec = 1
        ..minSupportedVersion = '9.0.0'
        ..latestVersion = '9.1.0';
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        backend: backend,
        syncPolicy: _fastPolicy(),
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.updateGate));
      expect(find.textContaining('9.1.0'), findsWidgets);
      expect(find.byKey(LaunchKeys.onAirTrackTitle), findsNothing);

      backend
        ..minSupportedVersion = '1.0.0'
        ..latestVersion = '1.0.0'
        ..flagsVersion = 4;
      await pumpFor(tester, const Duration(milliseconds: 1400));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 200));
      expect(
        h.container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );
      expect(find.byKey(LaunchKeys.updateGate), findsNothing);
    },
  );

  launchTest(
    'offline retry uses short backoff and recovers with the last good config kept',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..configTtlSec = 1
        ..configFails = true;
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        backend: backend,
        syncPolicy: _fastPolicy(),
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      expect(_snapshot(h).source, FlagsSource.safeDefault);
      final int before = backend.requestsTo('/v1/config').length;
      await pumpFor(tester, const Duration(milliseconds: 700));
      expect(
        backend.requestsTo('/v1/config').length,
        greaterThan(before),
        reason: 'a failed config fetch must retry on its own',
      );
      expect(_snapshot(h).source, FlagsSource.safeDefault);

      backend.configFails = false;
      await pumpFor(tester, const Duration(milliseconds: 1200));
      expect(_snapshot(h).source, FlagsSource.network);
      expect(_snapshot(h).flags.flagsVersion, 3);
      expect(find.byKey(LaunchKeys.onAirTrackTitle), findsOneWidget);
    },
  );

  launchTest(
    'a playback-disabled 503 nudges flags to refresh and recovers automatically',
    (WidgetTester tester) async {
      final FakeLaunchBackend backend = FakeLaunchBackend();
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      final int configCallsBefore = backend.requestsTo('/v1/config').length;
      backend
        ..playbackDisabled = true
        ..flagsVersion = 4;

      await tester.pump(const Duration(seconds: 15));
      await pumpFor(tester, const Duration(milliseconds: 500));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirError));
      expect(
        backend.requestsTo('/v1/config').length,
        greaterThan(configCallsBefore),
      );
      expect(_snapshot(h).flags.flagsVersion, 4);

      backend.playbackDisabled = false;
      await tester.pump(const Duration(seconds: 15));
      await pumpFor(tester, const Duration(milliseconds: 500));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      expect(
        h.container.read(timelineControllerProvider).phase,
        TimelinePhase.playing,
      );
    },
  );
}
