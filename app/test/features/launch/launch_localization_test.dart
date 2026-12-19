import 'dart:ui' as ui;

import 'package:ai_radio/src/core/launch/timeline_controller.dart';
import 'package:ai_radio/src/design_system/design_system.dart';
import 'package:ai_radio/src/features/launch/launch_keys.dart';
import 'package:ai_radio/src/i18n/app_localizations.dart';
import 'package:ai_radio/src/i18n/locale_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/launch_widget_harness.dart';

Future<void> _pumpUntilLocale(WidgetTester tester, Locale expected) async {
  for (int i = 0; i < 200; i++) {
    final Finder shell = find.byKey(LaunchKeys.shell);
    if (shell.evaluate().isNotEmpty) {
      final Locale current = Localizations.localeOf(tester.element(shell));
      if (current == expected) return;
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
  fail('Locale did not become $expected');
}

Future<void> _pumpUntilTrue(
  WidgetTester tester,
  bool Function() condition, {
  String reason = 'condition was not met',
}) async {
  for (int i = 0; i < 200; i++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  fail(reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadRadioFonts);

  setUp(AppLocalizations.debugResetCatalogs);
  tearDown(AppLocalizations.debugResetCatalogs);

  launchTest(
    'Settings language sheet lists ten native names, checks the current one, and cancels',
    (WidgetTester tester) async {
      await pumpLaunchApp(
        tester,
        prefs: <String, Object>{launchLocalePreferenceKey: 'en'},
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));

      await tapKey(tester, LaunchKeys.settingsButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));

      final SemanticsHandle semantics = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Language: English'), findsOneWidget);

      await tapKey(tester, LaunchKeys.settingsLanguageRow);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.languageSheet));
      final Finder sheet = find.byKey(LaunchKeys.languageSheet);
      for (final String name in <String>[
        'English',
        '简体中文',
        '日本語',
        '한국어',
        'Español',
        'Français',
        'Deutsch',
        'Português',
        'Русский',
        'العربية',
      ]) {
        expect(
          find.descendant(of: sheet, matching: find.text(name)),
          findsOneWidget,
          reason: name,
        );
      }
      final Finder englishOption = find.byKey(LaunchKeys.languageOption('en'));
      expect(
        tester.getSemantics(englishOption).getSemanticsData().label,
        'English',
      );
      expect(
        tester
            .getSemantics(englishOption)
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        ui.Tristate.isTrue,
      );
      expect(
        tester
            .getSemantics(find.byKey(LaunchKeys.languageOption('fr')))
            .getSemanticsData()
            .flagsCollection
            .isSelected,
        isNot(ui.Tristate.isTrue),
      );
      semantics.dispose();

      await tapKey(tester, LaunchKeys.languageSheetCancel);
      await pumpUntilGone(tester, find.byKey(LaunchKeys.languageSheet));
      expect(find.byKey(LaunchKeys.settingsSheet), findsOneWidget);
      expect(
        Localizations.localeOf(
          tester.element(find.byKey(LaunchKeys.settingsSheet)),
        ),
        const Locale('en'),
      );
    },
  );

  launchTest(
    'choosing a language in Settings updates the UI without resetting the timeline',
    (WidgetTester tester) async {
      AppLocalizations.debugSetCatalog('fr', <String, String>{
        'Settings': 'Réglages',
        'On Air': 'En direct',
        'Request': 'Demande',
        'Library': 'Bibliothèque',
        'Language': 'Langue',
        'Close settings': 'Fermer les réglages',
        'Close language picker': 'Fermer le choix de langue',
        'Language: {language}': 'Langue : {language}',
        'Cancel': 'Annuler',
      });
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        prefs: <String, Object>{launchLocalePreferenceKey: 'en'},
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await pumpFor(tester, const Duration(milliseconds: 250));
      final TimelineController controllerBefore = h.container.read(
        timelineControllerProvider.notifier,
      );
      final String trackBefore = h.state.trackId!;
      final int loadsBefore = h.port.loadedUrls.length;
      expect(h.state.phase, TimelinePhase.playing);
      expect(h.port.playing, isTrue);

      await tapKey(tester, LaunchKeys.settingsButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
      await tapKey(tester, LaunchKeys.settingsLanguageRow);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.languageSheet));
      await tapKey(tester, LaunchKeys.languageOption('fr'));
      await pumpFor(tester, const Duration(milliseconds: 250));

      final BuildContext shellContext = tester.element(
        find.byKey(LaunchKeys.settingsSheet),
      );
      expect(Localizations.localeOf(shellContext), const Locale('fr'));
      expect(find.text('Réglages'), findsWidgets);
      expect(find.text('En direct'), findsOneWidget);
      expect(find.text('Langue'), findsWidgets);
      expect(find.byKey(LaunchKeys.settingsSheet), findsOneWidget);

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(launchLocalePreferenceKey), 'fr');
      expect(
        identical(
          controllerBefore,
          h.container.read(timelineControllerProvider.notifier),
        ),
        isTrue,
      );
      expect(h.state.trackId, trackBefore);
      expect(h.state.phase, TimelinePhase.playing);
      expect(h.port.playing, isTrue);
      expect(h.port.loadedUrls.length, loadsBefore);

      await tapKey(tester, LaunchKeys.settingsCloseButton);
      await pumpUntilGone(tester, find.byKey(LaunchKeys.settingsSheet));
      expect(find.text('En direct'), findsOneWidget);
      expect(h.state.phase, TimelinePhase.playing);
    },
  );

  launchTest(
    'a saved Arabic locale renders right-to-left with Arabic Material localizations',
    (WidgetTester tester) async {
      await pumpLaunchApp(
        tester,
        prefs: <String, Object>{launchLocalePreferenceKey: 'ar'},
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await _pumpUntilLocale(tester, const Locale('ar'));

      final BuildContext context = tester.element(
        find.byKey(LaunchKeys.onAirTrackTitle),
      );
      expect(Localizations.localeOf(context), const Locale('ar'));
      expect(Directionality.of(context), TextDirection.rtl);
      expect(AppLocalizations.of(context).locale, const Locale('ar'));
      expect(
        MaterialLocalizations.of(context).backButtonTooltip,
        isNot('Back'),
      );
      await _pumpUntilTrue(
        tester,
        () => AppLocalizations.of(context).t('Settings') != 'Settings',
        reason: 'the Arabic catalog never loaded',
      );
      expect(AppLocalizations.of(context).t('Settings'), 'الإعدادات');
      expect(find.text('على الهواء'), findsOneWidget);

      final Directionality direction = tester.widget<Directionality>(
        find.byType(Directionality).first,
      );
      expect(direction.textDirection, TextDirection.rtl);
    },
  );

  launchTest(
    'Arabic RTL chrome keeps the binding English legal body left-to-right',
    (WidgetTester tester) async {
      await pumpLaunchApp(
        tester,
        prefs: <String, Object>{launchLocalePreferenceKey: 'ar'},
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await _pumpUntilLocale(tester, const Locale('ar'));
      await tapKey(tester, LaunchKeys.settingsButton);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.settingsSheet));
      await tapKey(tester, LaunchKeys.settingsPrivacyLink);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.legalPageTitle));
      final BuildContext body = tester.element(
        find.byKey(LaunchKeys.legalBody),
      );
      expect(AppLocalizations.of(body).locale, const Locale('ar'));
      expect(Directionality.of(body), TextDirection.ltr);
      expect(
        find.textContaining('does not request access to your microphone'),
        findsWidgets,
      );
    },
  );

  launchTest(
    'an unsaved device locale is prefix matched (zh-TW becomes zh-CN)',
    (WidgetTester tester) async {
      tester.binding.platformDispatcher.localesTestValue = <Locale>[
        const Locale('zh', 'TW'),
        const Locale('en', 'US'),
      ];
      addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
      await pumpLaunchApp(tester);
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await _pumpUntilLocale(tester, const Locale('zh', 'CN'));

      final BuildContext context = tester.element(
        find.byKey(LaunchKeys.onAirTrackTitle),
      );
      expect(Localizations.localeOf(context), const Locale('zh', 'CN'));
      expect(Directionality.of(context), TextDirection.ltr);
      await _pumpUntilTrue(
        tester,
        () => AppLocalizations.of(context).t('On Air') == '播出中',
        reason: 'the zh-CN catalog never loaded into the widget tree',
      );
      expect(find.text('播出中'), findsOneWidget);
    },
  );

  launchTest(
    'the shared track message follows the active locale while the title stays server data',
    (WidgetTester tester) async {
      AppLocalizations.debugSetCatalog('fr', <String, String>{
        'Listen to {title} on Midnight FM': 'Écoutez {title} sur Midnight FM',
      });
      final LaunchTestHarness h = await pumpLaunchApp(
        tester,
        prefs: <String, Object>{launchLocalePreferenceKey: 'fr'},
      );
      await pumpUntilFound(tester, find.byKey(LaunchKeys.onAirTrackTitle));
      await _pumpUntilLocale(tester, const Locale('fr'));
      await pumpFor(tester, const Duration(milliseconds: 250));

      await tapKey(tester, LaunchKeys.onAirShareButton);
      await pumpFor(tester, const Duration(milliseconds: 100));
      expect(h.shareService.calls, hasLength(1));
      final SharedTrackCall call = h.shareService.calls.single;
      expect(call.title, 'Neon Rain on the Overpass');
      expect(call.message, 'Écoutez Neon Rain on the Overpass sur Midnight FM');
    },
  );
}
