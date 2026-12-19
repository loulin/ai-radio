import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design_system/design_system.dart';
import '../features/launch/launch_shell.dart';
import '../i18n/app_localizations.dart';
import '../i18n/locale_controller.dart';

/// Root of the lean launch client (mounted by `main.dart`).
///
/// The legacy [RadioApp] and its screens/tests remain intact but are no longer
/// mounted. The launch client uses the Midnight FM night theme, warm-paper
/// Request surface and the existing design-system components.
class LaunchRadioApp extends ConsumerWidget {
  const LaunchRadioApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocaleState localeState = ref.watch(appLocaleControllerProvider);
    return MaterialApp(
      title: 'Midnight FM',
      debugShowCheckedModeBanner: false,
      theme: radioThemeFor(RadioSurface.night),
      themeAnimationDuration: Duration.zero,
      locale: localeState.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: <LocalizationsDelegate<dynamic>>[
        AppLocalizationsDelegate(revision: localeState.catalogRevision),
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      home: const LaunchShell(),
    );
  }
}
