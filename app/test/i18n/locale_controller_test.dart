import 'package:ai_radio/src/i18n/app_localizations.dart';
import 'package:ai_radio/src/i18n/locale_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppLocalizations.debugResetCatalogs();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(AppLocalizations.debugResetCatalogs);

  TestPlatformDispatcher dispatcher() =>
      TestWidgetsFlutterBinding.instance.platformDispatcher;

  ProviderContainer createContainer() {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  Future<AppLocaleState> freshState(ProviderContainer container) async {
    container.read(appLocaleControllerProvider);
    await container.read(appLocaleControllerProvider.notifier).ready();
    return container.read(appLocaleControllerProvider);
  }

  group('initial locale', () {
    test('defaults to English when the device locale is unsupported', () async {
      final TestPlatformDispatcher d = dispatcher();
      d.localesTestValue = <Locale>[const Locale('sv', 'SE')];
      d.localeTestValue = const Locale('sv', 'SE');
      addTearDown(d.clearLocalesTestValue);
      addTearDown(d.clearLocaleTestValue);

      final ProviderContainer container = createContainer();
      expect(
        container.read(appLocaleControllerProvider).locale,
        AppLocalizations.englishLocale,
      );
      final AppLocaleState state = await freshState(container);
      expect(state.locale, AppLocalizations.englishLocale);
      expect(state.initialized, isTrue);
    });

    test('uses the system locale prefix when no preference is saved', () async {
      final TestPlatformDispatcher d = dispatcher();
      d.localesTestValue = <Locale>[
        const Locale('zh', 'TW'),
        const Locale('en', 'US'),
      ];
      d.localeTestValue = const Locale('zh', 'TW');
      addTearDown(d.clearLocalesTestValue);
      addTearDown(d.clearLocaleTestValue);

      final ProviderContainer container = createContainer();
      expect(container.read(appLocaleControllerProvider).locale, const Locale('zh', 'CN'));
      final AppLocaleState state = await freshState(container);
      expect(state.locale, const Locale('zh', 'CN'));
    });

    test('matches a regional system tag such as pt-BR to pt', () async {
      final TestPlatformDispatcher d = dispatcher();
      d.localesTestValue = <Locale>[
        const Locale('sv'),
        const Locale('pt', 'BR'),
      ];
      d.localeTestValue = const Locale('pt', 'BR');
      addTearDown(d.clearLocalesTestValue);
      addTearDown(d.clearLocaleTestValue);

      final AppLocaleState state = await freshState(createContainer());
      expect(state.locale, const Locale('pt'));
    });

    test('a saved preference wins over the system locale', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        launchLocalePreferenceKey: 'ja',
      });
      final TestPlatformDispatcher d = dispatcher();
      d.localesTestValue = <Locale>[const Locale('zh', 'TW')];
      d.localeTestValue = const Locale('zh', 'TW');
      addTearDown(d.clearLocalesTestValue);
      addTearDown(d.clearLocaleTestValue);

      final AppLocaleState state = await freshState(createContainer());
      expect(state.locale, const Locale('ja'));
    });

    test('an unknown saved value is ignored and the system locale applies', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        launchLocalePreferenceKey: 'xx-invalid',
      });
      final TestPlatformDispatcher d = dispatcher();
      d.localesTestValue = <Locale>[const Locale('fr', 'CA')];
      d.localeTestValue = const Locale('fr', 'CA');
      addTearDown(d.clearLocalesTestValue);
      addTearDown(d.clearLocaleTestValue);

      final AppLocaleState state = await freshState(createContainer());
      expect(state.locale, const Locale('fr'));
    });
  });

  group('setLocale', () {
    test('updates state immediately and persists the canonical tag', () async {
      final ProviderContainer container = createContainer();
      await freshState(container);
      final AppLocaleController controller = container.read(
        appLocaleControllerProvider.notifier,
      );

      final Future<void> pending = controller.setLocale(const Locale('fr', 'CA'));
      expect(container.read(appLocaleControllerProvider).locale, const Locale('fr'));
      await pending;

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(launchLocalePreferenceKey), 'fr');
      expect(
        container.read(appLocaleControllerProvider).locale,
        const Locale('fr'),
      );
    });

    test('persists zh-CN and ar exactly as the shared Web key', () async {
      final ProviderContainer container = createContainer();
      await freshState(container);
      final AppLocaleController controller = container.read(
        appLocaleControllerProvider.notifier,
      );

      await controller.setLocale(const Locale('zh', 'CN'));
      SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(launchLocalePreferenceKey), 'zh-CN');

      await controller.setLocale(const Locale('ar'));
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(launchLocalePreferenceKey), 'ar');
    });

    test('choosing the current locale still persists it', () async {
      final ProviderContainer container = createContainer();
      await freshState(container);
      expect(container.read(appLocaleControllerProvider).locale, const Locale('en'));

      await container
          .read(appLocaleControllerProvider.notifier)
          .setLocale(const Locale('en'));
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(launchLocalePreferenceKey), 'en');
    });

    test('a saved selection is reused by a fresh app container', () async {
      final ProviderContainer first = createContainer();
      await freshState(first);
      await first
          .read(appLocaleControllerProvider.notifier)
          .setLocale(const Locale('de'));

      final ProviderContainer second = createContainer();
      final AppLocaleState state = await freshState(second);
      expect(state.locale, const Locale('de'));
    });
  });
}
