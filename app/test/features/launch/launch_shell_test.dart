import 'package:ai_radio/src/core/launch/launch_flags.dart';
import 'package:ai_radio/src/core/launch/local_library.dart';
import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:ai_radio/src/features/launch/launch_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/launch_widget_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  group('Welcome gate and onboarding', () {
    launchTest(
      'shows brand, one AI disclosure and legal links; one click starts live playback',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          welcomeConfirmed: false,
        );
        await pumpUntilFound(tester, find.byKey(LaunchKeys.welcomeGate));
        expect(find.text('Midnight FM'), findsOneWidget);
        expect(find.text('AI-generated music'), findsOneWidget);
        expect(find.text("I'm 18 or older."), findsNothing);
        expect(find.byKey(LaunchKeys.welcomeAgeNote), findsOneWidget);
        expect(find.textContaining('No account needed'), findsOneWidget);
        expect(find.textContaining('Anonymous'), findsNothing);
        expect(find.byKey(LaunchKeys.welcomeStartButton), findsOneWidget);
        expect(
          tester
              .widget<PrimaryPillButton>(
                find.byKey(LaunchKeys.welcomeStartButton),
              )
              .onPressed,
          isNotNull,
          reason: 'Start listening is enabled immediately (no checkbox gate)',
        );
        expect(find.byKey(LaunchKeys.onAirTrackTitle), findsNothing);
        expect(h.state.phase, TimelinePhase.idle);

        // Legal links work from the welcome gate without leaving onboarding.
        await tapKey(tester, LaunchKeys.welcomePrivacyLink);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.legalPageTitle));
        expect(textOf(tester, LaunchKeys.legalPageTitle), 'Privacy Policy');
        expect(find.textContaining('18+ only'), findsWidgets);
        expect(find.textContaining('radio-support@lodejs.org'), findsWidgets);
        await pumpFor(tester, const Duration(milliseconds: 300));
        await tapKey(tester, LaunchKeys.legalBackButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.welcomeGate));
        await pumpFor(tester, const Duration(milliseconds: 300));

        // One click enters, remembers the welcome screen and starts live audio.
        await tapKey(tester, LaunchKeys.welcomeStartButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 300));

        expect(h.state.phase, TimelinePhase.playing);
        expect(h.state.source, TimelineSource.live);
        expect(
          textOf(tester, LaunchKeys.onAirTrackTitle),
          'Neon Rain on the Overpass',
        );
        expect(textOf(tester, LaunchKeys.onAirStatusLabel), 'Live');
        expect(
          textOf(tester, LaunchKeys.onAirAiNote),
          'AI-generated music',
        );
        expect(find.text('AI-GENERATED'), findsNothing);
        expect(find.text('AI RADIO · ALWAYS ON'), findsNothing);
        expect(find.textContaining('18+'), findsNothing);
        expect(
          h.port.loadedUrls.single,
          'http://127.0.0.1:3300/tracks/11111111-1111-4111-8111-111111111111.m4a',
        );
        expect(h.port.playing, isTrue);
        expect(find.textContaining('Private Room'), findsNothing);
        expect(find.textContaining('Join a live call'), findsNothing);

        final SharedPreferences prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(launchWelcomeConfirmedKey), isTrue);
      },
    );

    launchTest('remembers the welcome screen on the next launch', (
      WidgetTester tester,
    ) async {
      await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      expect(find.byKey(LaunchKeys.welcomeGate), findsNothing);
    });
  });

  group('On Air controls', () {
    launchTest(
      'shows track metadata, timecodes, next track and advances via player positions',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(tester);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 250));

        expect(find.byKey(LaunchKeys.onAirView), findsOneWidget);
        expect(
          textOf(tester, LaunchKeys.onAirTrackTitle),
          'Neon Rain on the Overpass',
        );
        expect(
          textOf(tester, LaunchKeys.onAirTrackCaption),
          contains('slow synth ballad'),
        );
        expect(textOf(tester, LaunchKeys.onAirDuration), '3:20');
        expect(
          textOf(tester, LaunchKeys.onAirPosition),
          matches(RegExp(r'^0:5\d$')),
        );
        expect(textOf(tester, LaunchKeys.onAirNextTitle), 'Paper Lanterns');
        expect(find.byKey(LaunchKeys.onAirProgressBar), findsOneWidget);
        expect(find.byKey(LaunchKeys.onAirProgressWave), findsOneWidget);
        expect(find.byType(Slider), findsNothing);
        expect(find.text('AI-generated music'), findsOneWidget);

        final SemanticsHandle semantics = tester.ensureSemantics();
        expect(find.bySemanticsLabel('Live progress'), findsOneWidget);
        semantics.dispose();

        // Simulated native player position events drive the timecode.
        h.port.emitPosition(const Duration(seconds: 63));
        await pumpFor(tester, const Duration(milliseconds: 120));
        expect(textOf(tester, LaunchKeys.onAirPosition), '1:03');
        expect(h.state.positionSec, closeTo(63.0, 0.2));
        expect(h.state.playerPositionSec, closeTo(63.0, 0.01));
      },
    );

    launchTest(
      'pause is local; play rejoins fresh live; progress is read-only; mute works',
      (WidgetTester tester) async {
        final LaunchTestHarness h = await pumpLaunchApp(tester);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 250));
        h.port.emitPosition(const Duration(seconds: 55));
        await pumpFor(tester, const Duration(milliseconds: 120));

        // Pause locally.
        await tapKey(tester, LaunchKeys.onAirPlayPause);
        await pumpFor(tester, const Duration(milliseconds: 150));
        expect(h.state.phase, TimelinePhase.paused);
        expect(h.port.playing, isFalse);
        expect(textOf(tester, LaunchKeys.onAirStatusLabel), 'Paused');
        expect(
          textOf(tester, LaunchKeys.onAirPausedHint),
          'Play rejoins the live station.',
        );
        final double frozen = h.state.positionSec;
        await pumpFor(tester, const Duration(milliseconds: 500));
        expect(h.state.positionSec, closeTo(frozen, 0.05));

        // Resume fetches a fresh now and rejoins the live offset.
        h.backend.nowOffsetSec = 75;
        await tapKey(tester, LaunchKeys.onAirPlayPause);
        await pumpFor(tester, const Duration(milliseconds: 350));
        expect(h.state.phase, TimelinePhase.playing);
        expect(h.port.playing, isTrue);
        expect(h.state.positionSec, closeTo(75.0, 1.0));
        expect(h.port.seeks.last.inMilliseconds, closeTo(75000, 1500));
        expect(find.text('Paused'), findsNothing);

        // Mute / unmute drives port volume.
        await tapKey(tester, LaunchKeys.onAirMuteButton);
        await pumpFor(tester, const Duration(milliseconds: 100));
        expect(h.state.isMuted, isTrue);
        expect(h.port.volumes.last, 0.0);
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
        await tapKey(tester, LaunchKeys.onAirMuteButton);
        await pumpFor(tester, const Duration(milliseconds: 100));
        expect(h.state.isMuted, isFalse);
        expect(h.port.volumes.last, 1.0);

        // The progress display is read-only: tapping it does not seek.
        final int seeksBefore = h.port.seeks.length;
        final double positionBefore = h.state.positionSec;
        final Finder bar = find.byKey(LaunchKeys.onAirProgressBar);
        final Rect rect = tester.getRect(bar);
        await tester.tapAt(
          Offset(rect.left + rect.width * 0.8, rect.center.dy),
        );
        await pumpFor(tester, const Duration(milliseconds: 200));
        expect(h.port.seeks.length, seeksBefore);
        expect(h.state.positionSec, closeTo(positionBefore, 0.6));
        expect(h.state.phase, TimelinePhase.playing);
      },
    );

    launchTest('report sheet submits reason, details and shows success', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));

      await tapKey(tester, LaunchKeys.onAirMoreButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirMoreSheet));
      await tapKey(tester, LaunchKeys.onAirReportButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSheet));
      expect(
        find.textContaining('Reporting: Neon Rain on the Overpass'),
        findsOneWidget,
      );
      expect(find.text('Copyright infringement'), findsOneWidget);

      await tapKey(tester, LaunchKeys.reportReason('copyright'));
      await tester.enterText(
        find.byKey(LaunchKeys.reportDetailsInput),
        'Sounds like a copyrighted recording.',
      );
      await pumpFor(tester, const Duration(milliseconds: 100));
      await tapKey(tester, LaunchKeys.reportSubmitButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSuccess));
      expect(find.byKey(LaunchKeys.reportError), findsNothing);

      final body = h.backend
          .requestsTo('/v1/report', method: 'POST')
          .single
          .body!;
      expect(body['track_id'], h.state.trackId);
      expect(body['reason'], 'copyright');
      expect(body['details'], 'Sounds like a copyrighted recording.');
      expect(body.containsKey('request_id'), isFalse);
      // Reporting never forces a guest session.
      expect(h.backend.requestsTo('/v1/session', method: 'POST'), isEmpty);

      await tapKey(tester, LaunchKeys.reportDoneButton);
      await pumpUntilGone(tester, find.byKey(LaunchKeys.reportSheet));
    });

    launchTest('report failure shows an inline error and stays on the form', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()..reportFails = true;
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));

      await tapKey(tester, LaunchKeys.onAirMoreButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirMoreSheet));
      await tapKey(tester, LaunchKeys.onAirReportButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSheet));
      await tapKey(tester, LaunchKeys.reportReason('other'));
      await tapKey(tester, LaunchKeys.reportSubmitButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.reportError));
      expect(h.backend.requestsTo('/v1/report', method: 'POST'), hasLength(1));
      expect(find.byKey(LaunchKeys.reportSuccess), findsNothing);

      backend.reportFails = false;
      await tapKey(tester, LaunchKeys.reportSubmitButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.reportSuccess));
      expect(h.backend.requestsTo('/v1/report', method: 'POST'), hasLength(2));
    });
  });

  group('Settings sheet and legal', () {
    launchTest(
      'shows only minimal About content and never ops terms; legal pages open',
      (WidgetTester tester) async {
        final FakeLaunchBackend backend = FakeLaunchBackend();
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          backend: backend,
        );
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 250));

        await tapKey(tester, LaunchKeys.settingsButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
        final Finder sheet = find.byKey(LaunchKeys.settingsSheet);
        expect(
          textOf(tester, LaunchKeys.settingsAiDisclosure),
          'Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.',
        );
        expect(
          textOf(tester, LaunchKeys.settingsSupportEmail),
          'radio-support@lodejs.org',
        );
        expect(
          textOf(tester, LaunchKeys.settingsAppVersion),
          contains('1.0.0'),
        );
        for (final String banned in <String>[
          'Feature flags',
          'Flags version',
          'Resync',
          'TTL',
          'RTT',
          'Playback',
          'Requests',
          'Library',
          'Report',
        ]) {
          expect(
            find.descendant(of: sheet, matching: find.textContaining(banned)),
            findsNothing,
            reason: 'settings must not show ops term "$banned"',
          );
        }
        expect(
          find.descendant(
            of: sheet,
            matching: find.textContaining('authorized'),
          ),
          findsNothing,
        );

        // Privacy policy opens from the settings sheet.
        await tapKey(tester, LaunchKeys.settingsPrivacyLink);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.legalPageTitle));
        expect(textOf(tester, LaunchKeys.legalPageTitle), 'Privacy Policy');
        expect(find.textContaining('AI-generated content'), findsWidgets);
        expect(find.textContaining('does not request access to your microphone'), findsWidgets);
        expect(find.textContaining('host voices'), findsNothing);
        await pumpFor(tester, const Duration(milliseconds: 300));
        await tapKey(tester, LaunchKeys.legalBackButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsButton));
        await pumpFor(tester, const Duration(milliseconds: 300));

        // Terms of use opens from the settings sheet.
        await tapKey(tester, LaunchKeys.settingsButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
        await tapKey(tester, LaunchKeys.settingsTermsLink);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.legalPageTitle));
        expect(textOf(tester, LaunchKeys.legalPageTitle), 'Terms of Use');
        await pumpFor(tester, const Duration(milliseconds: 300));
        await tapKey(tester, LaunchKeys.legalBackButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsButton));
        await pumpFor(tester, const Duration(milliseconds: 300));

        // A silent config refresh that disables library_browse hides the tab.
        backend.libraryBrowse = false;
        backend.flagsVersion = 4;
        await h.container
            .read(launchFlagsControllerProvider.notifier)
            .refreshNow();
        await pumpFor(tester, const Duration(milliseconds: 300));
        expect(find.byKey(LaunchKeys.tabLibrary), findsNothing);
        expect(find.byKey(LaunchKeys.tabRequest), findsOneWidget);
        expect(find.byKey(LaunchKeys.tabOnAir), findsOneWidget);
        expect(find.textContaining('Resync'), findsNothing);
        expect(find.textContaining('Feature flags'), findsNothing);
        expect(find.textContaining('Flags version'), findsNothing);
      },
    );
  });

  group('Gates and resilience', () {
    launchTest(
      'maintenance gate shows the bootstrap message and recovers on retry',
      (WidgetTester tester) async {
        final FakeLaunchBackend backend = FakeLaunchBackend()
          ..maintenance = true
          ..maintenanceMessage = 'Back on air at 03:00 UTC.';
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          backend: backend,
        );
        await pumpUntilFound(tester, find.byKey(LaunchKeys.maintenanceGate));
        expect(
          textOf(tester, LaunchKeys.maintenanceMessage),
          'Back on air at 03:00 UTC.',
        );
        expect(find.byKey(LaunchKeys.welcomeGate), findsNothing);
        expect(find.byKey(LaunchKeys.onAirTrackTitle), findsNothing);
        expect(h.state.phase, TimelinePhase.idle);

        backend.maintenance = false;
        await tapKey(tester, LaunchKeys.maintenanceRetryButton);
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 300));
        expect(h.state.phase, TimelinePhase.playing);
      },
    );

    launchTest('update gate blocks an unsupported client version', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..minSupportedVersion = '1.2.0'
        ..latestVersion = '1.2.0';
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.updateGate));
      expect(find.textContaining('1.2.0'), findsWidgets);
      expect(find.textContaining('1.0.0'), findsWidgets);
      expect(find.byKey(LaunchKeys.onAirTrackTitle), findsNothing);
      expect(find.byKey(LaunchKeys.updateStoreButton), findsNothing);
      expect(h.state.phase, TimelinePhase.idle);
    });

    launchTest('update gate offers a store link only when config provides one', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..minSupportedVersion = '1.2.0'
        ..latestVersion = '1.2.0'
        ..androidStoreUrl =
            'https://play.google.com/store/apps/details?id=com.midnightfm.ai_radio';
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.updateGate));
      await pumpUntilFound(tester, find.byKey(LaunchKeys.updateStoreButton));
      await tapKey(tester, LaunchKeys.updateStoreButton);
      await pumpFor(tester, const Duration(milliseconds: 100));
      expect(
        h.linkLauncher.uris.single.toString(),
        'https://play.google.com/store/apps/details?id=com.midnightfm.ai_radio',
      );
    });

    launchTest(
      'unreachable live now falls back to the backup playlist with clear indicator',
      (WidgetTester tester) async {
        final FakeLaunchBackend backend = FakeLaunchBackend()..nowFails = true;
        final LaunchTestHarness h = await pumpLaunchApp(
          tester,
          backend: backend,
        );
        await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
        await pumpFor(tester, const Duration(milliseconds: 350));

        expect(h.state.source, TimelineSource.fallback);
        expect(h.state.phase, TimelinePhase.fallback);
        expect(h.state.isFallbackFromLive, isTrue);
        expect(textOf(tester, LaunchKeys.onAirStatusLabel), 'Backup playlist');
        expect(find.text('FALLBACK'), findsNothing);
        expect(find.byKey(LaunchKeys.onAirFallbackNotice), findsOneWidget);
        expect(
          find.text(
            "Live stream unavailable — playing our backup playlist. We'll switch back automatically.",
          ),
          findsOneWidget,
        );
        expect(h.port.loadedUrls.single, contains('/tracks/fallback-'));
        expect(h.port.playing, isTrue);
        expect(h.backend.requestsTo('/manifests/fallback.json'), hasLength(1));
      },
    );

    launchTest('playback-disabled error shows Off Air and retries to playing', (
      WidgetTester tester,
    ) async {
      final FakeLaunchBackend backend = FakeLaunchBackend()
        ..playbackDisabled = true;
      final LaunchTestHarness h = await pumpLaunchApp(tester, backend: backend);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirError));
      expect(find.textContaining('Playback is paused'), findsOneWidget);
      expect(h.state.phase, TimelinePhase.error);
      expect(h.port.loadedUrls, isEmpty);
      expect(find.byKey(LaunchKeys.onAirRetryButton), findsOneWidget);

      backend.playbackDisabled = false;
      await tapKey(tester, LaunchKeys.onAirRetryButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 300));
      expect(h.state.phase, TimelinePhase.playing);
      expect(h.port.playing, isTrue);
      expect(h.port.loadedUrls, hasLength(1));
    });
  });

  group('Round 3 playback and sharing', () {
    launchTest('heart saves the current track to the local Liked shelf', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.onAirFavouriteButton);
      await pumpFor(tester, const Duration(milliseconds: 120));
      expect(
        h.container
            .read(localLibraryControllerProvider)
            .isFavourite(h.state.trackId),
        isTrue,
      );

      await tapKey(tester, LaunchKeys.tabLibrary);
      await pumpUntilFound(
        tester,
        find.byKey(LaunchKeys.libraryTrack('track-morning')),
      );
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.libraryTabLiked);
      await pumpFor(tester, const Duration(milliseconds: 150));
      expect(
        find.byKey(LaunchKeys.libraryTrack(h.state.trackId!)),
        findsOneWidget,
      );
    });

    launchTest('share on the current track builds the Web ?track= URL', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.onAirShareButton);
      await pumpFor(tester, const Duration(milliseconds: 100));
      expect(h.shareService.calls, hasLength(1));
      final SharedTrackCall call = h.shareService.calls.single;
      expect(
        call.url.toString(),
        'http://127.0.0.1:3320/?track=${h.state.trackId}',
      );
      expect(call.title, 'Neon Rain on the Overpass');
    });

    launchTest('sleep timer offers 15/30/60 with countdown and cancel', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.onAirMoreButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirMoreSheet));
      await tapKey(tester, LaunchKeys.onAirMenuSleep);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.sleepTimerSheet));
      await pumpFor(tester, const Duration(milliseconds: 250));

      expect(find.byKey(LaunchKeys.sleepTimerOption(15)), findsOneWidget);
      expect(find.byKey(LaunchKeys.sleepTimerOption(30)), findsOneWidget);
      expect(find.byKey(LaunchKeys.sleepTimerOption(60)), findsOneWidget);
      await tapKey(tester, LaunchKeys.sleepTimerOption(15));
      await pumpFor(tester, const Duration(milliseconds: 200));
      expect(h.state.sleepRemainingSec, isNotNull);
      expect(
        textOf(tester, LaunchKeys.sleepTimerCountdown),
        startsWith('Sleep in 15:'),
      );

      await tapKey(tester, LaunchKeys.sleepTimerClose);
      await pumpUntilGone(tester, find.byKey(LaunchKeys.sleepTimerSheet));
      await pumpFor(tester, const Duration(milliseconds: 200));
      expect(find.byKey(LaunchKeys.onAirSleepCountdown), findsOneWidget);
      expect(
        textOf(tester, LaunchKeys.onAirSleepCountdown),
        contains('Sleep timer'),
      );
      await tapKey(tester, LaunchKeys.onAirSleepCancel);
      await pumpFor(tester, const Duration(milliseconds: 100));
      expect(h.state.sleepRemainingSec, isNull);
      expect(find.byKey(LaunchKeys.onAirSleepCountdown), findsNothing);
    });

    launchTest('settings support email opens a mailto link', (
      WidgetTester tester,
    ) async {
      final LaunchTestHarness h = await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      await tapKey(tester, LaunchKeys.settingsButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
      await tapKey(tester, LaunchKeys.settingsSupportEmail);
      await pumpFor(tester, const Duration(milliseconds: 100));
      expect(
        h.linkLauncher.uris.single.toString(),
        'mailto:radio-support@lodejs.org',
      );
    });
  });
}
