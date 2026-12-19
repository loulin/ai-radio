import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One of the ten locales the lean launch app offers.
@immutable
class AppLanguageOption {
  const AppLanguageOption(this.locale, this.nativeName);

  final Locale locale;

  /// The language's own name for itself. Native names are never translated.
  final String nativeName;

  String get tag => AppLocalizations.localeTag(locale);
}

/// Display order for the language picker (also the app's supported locale list).
const List<AppLanguageOption> appLanguageOptions = <AppLanguageOption>[
  AppLanguageOption(Locale('en'), 'English'),
  AppLanguageOption(Locale('zh', 'CN'), '简体中文'),
  AppLanguageOption(Locale('ja'), '日本語'),
  AppLanguageOption(Locale('ko'), '한국어'),
  AppLanguageOption(Locale('es'), 'Español'),
  AppLanguageOption(Locale('fr'), 'Français'),
  AppLanguageOption(Locale('de'), 'Deutsch'),
  AppLanguageOption(Locale('pt'), 'Português'),
  AppLanguageOption(Locale('ru'), 'Русский'),
  AppLanguageOption(Locale('ar'), 'العربية'),
];

/// Localized copy for the lean launch app.
///
/// Catalogs live at `assets/i18n/<tag>.json`. Keys are the exact English
/// source strings, with `{name}` placeholders. Missing strings (or missing
/// catalogs, e.g. while an async load is in flight) fall back to the key,
/// which is the English source text. `en.json` maps every key to itself.
@immutable
class AppLocalizations {
  const AppLocalizations(this.locale, this.messages);

  final Locale locale;

  /// Strings for [locale] that are currently loaded. Empty means English
  /// fallback (every lookup returns its own English key).
  final Map<String, String> messages;

  static const Locale englishLocale = Locale('en');
  static const String englishTag = 'en';
  static const String catalogDirectory = 'assets/i18n';

  static List<Locale> get supportedLocales => <Locale>[
    for (final AppLanguageOption option in appLanguageOptions) option.locale,
  ];

  /// Canonical locale tag used by the JSON catalogs and persistence.
  static const Map<String, String> _tagsByLanguage = <String, String>{
    'en': 'en',
    'zh': 'zh-CN',
    'ja': 'ja',
    'ko': 'ko',
    'es': 'es',
    'fr': 'fr',
    'de': 'de',
    'pt': 'pt',
    'ru': 'ru',
    'ar': 'ar',
  };

  static String localeTag(Locale locale) =>
      _tagsByLanguage[locale.languageCode] ?? englishTag;

  /// Resolves any Flutter/platform locale to one of the supported locales.
  /// Unknown languages resolve to English.
  static Locale resolveLocale(Locale? locale) {
    if (locale == null) return englishLocale;
    final Locale? matched = matchLocale(locale);
    return matched ?? englishLocale;
  }

  /// Matches a language tag such as `zh-TW`, `pt_BR` or `es-419` to a
  /// supported locale. Returns null for unknown or empty tags.
  static Locale? matchLocaleTag(String? raw) {
    if (raw == null) return null;
    final String normalized = raw.trim().toLowerCase().replaceAll('_', '-');
    if (normalized.isEmpty) return null;
    final String language = normalized.split('-').first;
    return matchLanguage(language);
  }

  /// Matches a platform [Locale] by language prefix (`zh` -> `zh-CN`, ...).
  static Locale? matchLocale(Locale locale) =>
      matchLanguage(locale.languageCode.toLowerCase());

  /// Picks the first supported locale from a platform preference list.
  static Locale matchPreferredLocales(Iterable<Locale> preferred) {
    for (final Locale locale in preferred) {
      final Locale? matched = matchLocale(locale);
      if (matched != null) return matched;
    }
    return englishLocale;
  }

  static Locale? matchLanguage(String language) {
    switch (language) {
      case 'zh':
        return const Locale('zh', 'CN');
      case 'en':
        return const Locale('en');
      case 'ja':
        return const Locale('ja');
      case 'ko':
        return const Locale('ko');
      case 'es':
        return const Locale('es');
      case 'fr':
        return const Locale('fr');
      case 'de':
        return const Locale('de');
      case 'pt':
        return const Locale('pt');
      case 'ru':
        return const Locale('ru');
      case 'ar':
        return const Locale('ar');
    }
    return null;
  }

  /// Localizes one string. [key] is the exact English source string.
  String t(String key, [Map<String, Object?>? params]) {
    final String? translated = messages[key];
    final String template = (translated == null || translated.isEmpty)
        ? key
        : translated;
    if (params == null || params.isEmpty) return template;
    return template.replaceAllMapped(_placeholder, (Match match) {
      final Object? value = params[match.group(1)!];
      return value == null ? match.group(0)! : '$value';
    });
  }

  static final RegExp _placeholder = RegExp(r'\{(\w+)\}');

  /// Returns true when [key] has a loaded, non-empty translation. For English
  /// the key itself is the translation.
  bool hasTranslation(String key) =>
      key == '' ? false : (messages[key]?.isNotEmpty == true || locale.languageCode == 'en');

  /// The lazy [Localizations] lookup. Throws when the app is mounted without
  /// [LaunchRadioApp]'s localization delegates.
  static AppLocalizations of(BuildContext context) {
    final AppLocalizations? value = Localizations.of<AppLocalizations>(
      context,
      AppLocalizations,
    );
    if (value == null) {
      throw FlutterError(
        'AppLocalizations is not available above this context. '
        'Mount the widget under LaunchRadioApp or add AppLocalizationsDelegate.',
      );
    }
    return value;
  }

  static AppLocalizations? maybeOf(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations);

  /// Builds the resource object from the catalogs already loaded into memory.
  /// Always synchronous: before a catalog finishes loading, English is used.
  static AppLocalizations fromLocale(Locale locale) {
    final Locale resolved = resolveLocale(locale);
    final String tag = localeTag(resolved);
    return AppLocalizations(
      resolved,
      _catalogs[tag] ?? const <String, String>{},
    );
  }

  // ---------------------------------------------------------------------
  // Catalog store
  // ---------------------------------------------------------------------

  static final Map<String, Map<String, String>> _catalogs =
      <String, Map<String, String>>{};
  static final Map<String, Future<void>> _catalogLoads =
      <String, Future<void>>{};

  static String catalogAsset(String tag) => '$catalogDirectory/$tag.json';

  /// Loads `assets/i18n/<tag>.json` into the in-memory catalog store.
  ///
  /// Safe to call repeatedly. A missing or malformed catalog leaves the
  /// English fallback in place rather than failing startup.
  static Future<void> ensureCatalog(String tag) {
    if (tag == englishTag || _catalogs.containsKey(tag)) {
      return Future<void>.value();
    }
    return _catalogLoads[tag] ??= _loadCatalog(tag);
  }

  static Future<void> _loadCatalog(String tag) async {
    Map<String, String> parsed = const <String, String>{};
    try {
      final String raw = await rootBundle.loadString(catalogAsset(tag));
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) {
        final Map<String, String> strings = <String, String>{};
        decoded.forEach((Object? key, Object? value) {
          if (key is String && key.isNotEmpty && value is String) {
            strings[key] = value;
          }
        });
        parsed = Map<String, String>.unmodifiable(strings);
      }
    } catch (_) {
      parsed = const <String, String>{};
    }
    _catalogs[tag] = parsed;
    _catalogLoads.remove(tag);
  }

  @visibleForTesting
  static void debugSetCatalog(String tag, Map<String, String> messages) {
    _catalogs[tag] = Map<String, String>.unmodifiable(messages);
  }

  @visibleForTesting
  static void debugResetCatalogs() {
    _catalogs.clear();
    _catalogLoads.clear();
  }
}

/// [LocalizationsDelegate] for [AppLocalizations].
///
/// [load] is synchronous by design: the app always renders (English at least)
/// and re-renders with fresh messages when [revision] changes after a catalog
/// finished loading. That keeps widget tests from waiting on asset I/O.
class AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const AppLocalizationsDelegate({this.revision = 0});

  /// Bumped by the locale controller whenever a catalog becomes available.
  final int revision;

  @override
  bool isSupported(Locale locale) => AppLocalizations.matchLocale(locale) != null;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations.fromLocale(locale));

  @override
  bool shouldReload(AppLocalizationsDelegate oldDelegate) =>
      oldDelegate.revision != revision;
}
