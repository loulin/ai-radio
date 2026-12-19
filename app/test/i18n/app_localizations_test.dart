import 'dart:convert';
import 'dart:io';

import 'package:ai_radio/src/i18n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const List<String> _expectedLocaleTags = <String>[
  'en',
  'zh-CN',
  'ja',
  'ko',
  'es',
  'fr',
  'de',
  'pt',
  'ru',
  'ar',
];

const List<String> _expectedNativeNames = <String>[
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
];

/// Keys whose lookup argument is a runtime value (timeline error messages,
/// report reason labels, prompt ideas, legal titles/updated line).
/// They must be in en.json even though no literal `.t('...')` mentions them.
const List<String> _dynamicMessageKeys = <String>[
  'The station is taking a short break. We\'ll try again shortly.',
  'Playback is paused for a moment. We\'ll try again shortly.',
  'Playback is unavailable right now. Check your connection and try again.',
  'Playback is unavailable right now. Please try again.',
  'Couldn\'t rejoin the live station. Check your connection and try again.',
  'Couldn\'t rejoin the backup playlist. Check your connection and try again.',
  'Copyright infringement',
  'Sexual content',
  'Hate or harassment',
  'Violence or threats',
  'Misinformation',
  'Something else',
  'Sunlit acoustic folk',
  'Morning sunlight acoustic indie folk',
  'Rainy lo-fi',
  'Rainy midnight lo-fi for studying',
  'Coming home',
  'A warm song about coming home',
  'Last updated: December 2026',
];

Map<String, String> _readManifest() {
  final Object? decoded = jsonDecode(
    File('assets/i18n/en.json').readAsStringSync(),
  );
  return (decoded as Map<String, dynamic>).cast<String, String>();
}

Set<String> _placeholders(String text) => RegExp(
  r'\{(\w+)\}',
).allMatches(text).map((RegExpMatch m) => m.group(1)!).toSet();

/// Scans launch sources for literal keys passed to `.t('...')`.
Set<String> _literalLaunchKeys() {
  final Set<String> keys = <String>{};
  final Directory directory = Directory('lib/src/features/launch');
  final List<File> files = directory
      .listSync()
      .whereType<File>()
      .where((File f) => f.path.endsWith('.dart'))
      .toList();
  expect(files, isNotEmpty);
  for (final File file in files) {
    final String source = file.readAsStringSync();
    for (final RegExpMatch match in RegExp(r'\.t\(').allMatches(source)) {
      int i = match.end;
      while (i < source.length && source[i].trim().isEmpty) {
        i++;
      }
      if (i >= source.length) continue;
      final String quote = source[i];
      if (quote != "'" && quote != '"') continue;
      final StringBuffer buffer = StringBuffer();
      int j = i + 1;
      while (j < source.length) {
        final String c = source[j];
        if (c == r'\') {
          final String next = source[j + 1];
          if (next == "'" || next == '"' || next == r'\') {
            buffer.write(next);
          } else {
            buffer.write(c);
            buffer.write(next);
          }
          j += 2;
          continue;
        }
        if (c == quote) break;
        buffer.write(c);
        j++;
      }
      keys.add(buffer.toString());
    }
  }
  return keys;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(AppLocalizations.debugResetCatalogs);
  tearDown(AppLocalizations.debugResetCatalogs);

  group('supported locale set', () {
    test('contains exactly the ten launch locales in display order', () {
      expect(
        AppLocalizations.supportedLocales
            .map(AppLocalizations.localeTag)
            .toList(),
        _expectedLocaleTags,
      );
      expect(
        appLanguageOptions.map((AppLanguageOption o) => o.nativeName).toList(),
        _expectedNativeNames,
      );
      expect(appLanguageOptions, hasLength(10));
    });

    test('prefix-matches platform tags including zh and regional variants', () {
      expect(AppLocalizations.matchLocaleTag('zh'), const Locale('zh', 'CN'));
      expect(AppLocalizations.matchLocaleTag('zh-CN'), const Locale('zh', 'CN'));
      expect(AppLocalizations.matchLocaleTag('zh-TW'), const Locale('zh', 'CN'));
      expect(AppLocalizations.matchLocaleTag('zh_CN'), const Locale('zh', 'CN'));
      expect(AppLocalizations.matchLocaleTag('zh-Hant-HK'), const Locale('zh', 'CN'));
      expect(AppLocalizations.matchLocaleTag('ja-JP'), const Locale('ja'));
      expect(AppLocalizations.matchLocaleTag('ko-KR'), const Locale('ko'));
      expect(AppLocalizations.matchLocaleTag('es-419'), const Locale('es'));
      expect(AppLocalizations.matchLocaleTag('fr-CA'), const Locale('fr'));
      expect(AppLocalizations.matchLocaleTag('de-AT'), const Locale('de'));
      expect(AppLocalizations.matchLocaleTag('pt-BR'), const Locale('pt'));
      expect(AppLocalizations.matchLocaleTag('ru-RU'), const Locale('ru'));
      expect(AppLocalizations.matchLocaleTag('ar-EG'), const Locale('ar'));
      expect(AppLocalizations.matchLocaleTag('en-GB'), const Locale('en'));
      expect(AppLocalizations.matchLocaleTag('  pt_BR  '), const Locale('pt'));
      expect(AppLocalizations.matchLocaleTag('sv-SE'), isNull);
      expect(AppLocalizations.matchLocaleTag(''), isNull);
      expect(AppLocalizations.matchLocaleTag(null), isNull);
    });

    test('preferred list picks the first supported language and else English', () {
      expect(
        AppLocalizations.matchPreferredLocales(const <Locale>[
          Locale('sv'),
          Locale('ar', 'EG'),
          Locale('fr'),
        ]),
        const Locale('ar'),
      );
      expect(
        AppLocalizations.matchPreferredLocales(const <Locale>[
          Locale('xx'),
          Locale('yy'),
        ]),
        AppLocalizations.englishLocale,
      );
      expect(
        AppLocalizations.matchPreferredLocales(const <Locale>[]),
        AppLocalizations.englishLocale,
      );
    });

    test('delegate supports all ten and reloads only when its revision changes', () {
      const AppLocalizationsDelegate delegate = AppLocalizationsDelegate(
        revision: 2,
      );
      for (final Locale locale in AppLocalizations.supportedLocales) {
        expect(delegate.isSupported(locale), isTrue);
      }
      expect(delegate.isSupported(const Locale('zh', 'TW')), isTrue);
      expect(delegate.isSupported(const Locale('sv')), isFalse);
      expect(
        delegate.shouldReload(const AppLocalizationsDelegate(revision: 2)),
        isFalse,
      );
      expect(
        delegate.shouldReload(const AppLocalizationsDelegate(revision: 1)),
        isTrue,
      );
    });
  });

  group('catalogs on disk', () {
    test('en.json maps every English key to itself (195 keys)', () {
      final Map<String, String> manifest = _readManifest();
      expect(manifest.length, 195);
      for (final MapEntry<String, String> entry in manifest.entries) {
        expect(entry.value, entry.key, reason: 'en.json must be identity');
        expect(entry.key.trim(), isNotEmpty);
      }
      for (final String tag in _expectedLocaleTags) {
        final File file = File(AppLocalizations.catalogAsset(tag));
        expect(file.existsSync(), isTrue, reason: 'missing ${file.path}');
      }
    });

    test('all ten catalogs cover the 195 English keys with no empty values', () {
      final Set<String> expected = _readManifest().keys.toSet();
      for (final String tag in _expectedLocaleTags) {
        final Map<String, dynamic> decoded =
            jsonDecode(
                  File(AppLocalizations.catalogAsset(tag)).readAsStringSync(),
                )
                as Map<String, dynamic>;
        expect(decoded.keys.toSet(), expected, reason: tag);
        for (final MapEntry<String, dynamic> entry in decoded.entries) {
          expect(entry.value, isA<String>(), reason: '$tag: ${entry.key}');
          expect(
            (entry.value as String).trim(),
            isNotEmpty,
            reason: '$tag has an empty translation for ${entry.key}',
          );
        }
      }
    });

    test('placeholder names are consistent between keys and values', () {
      final Map<String, String> manifest = _readManifest();
      for (final String tag in _expectedLocaleTags.skip(1)) {
        final Map<String, String> catalog =
            (jsonDecode(
                      File(AppLocalizations.catalogAsset(tag)).readAsStringSync(),
                    )
                    as Map<String, dynamic>)
                .cast<String, String>();
        for (final MapEntry<String, String> entry in catalog.entries) {
          expect(manifest.containsKey(entry.key), isTrue, reason: entry.key);
          expect(
            _placeholders(entry.value),
            _placeholders(entry.key),
            reason: 'placeholder mismatch for ${entry.key}',
          );
        }
      }
      for (final String key in manifest.keys) {
        final Set<String> names = _placeholders(key);
        final Map<String, Object?> values = <String, Object?>{
          for (final String name in names) name: 'X',
        };
        final String rendered = AppLocalizations(const Locale('en'), manifest).t(
          key,
          values,
        );
        expect(rendered.contains('{'), isFalse, reason: key);
      }
    });

    test('catalog assets are bundled and readable through rootBundle', () async {
      final String raw = await rootBundle.loadString(
        AppLocalizations.catalogAsset('en'),
      );
      expect((jsonDecode(raw) as Map<String, dynamic>).length, 195);
    });

    test('ensureCatalog loads real translations for each non-English locale', () async {
      for (final AppLanguageOption option in appLanguageOptions.skip(1)) {
        final String tag = option.tag;
        await AppLocalizations.ensureCatalog(tag);
        final AppLocalizations l10n = AppLocalizations.fromLocale(option.locale);
        expect(l10n.t('Settings'), isNot('Settings'), reason: tag);
        expect(l10n.t('Settings').trim(), isNotEmpty, reason: tag);
      }
    });
  });

  group('lookup and fallback', () {
    test('all ten locales use their own messages and fall back per key', () {
      for (final AppLanguageOption option in appLanguageOptions) {
        final String tag = AppLocalizations.localeTag(option.locale);
        AppLocalizations.debugSetCatalog(tag, <String, String>{
          'Settings': 'Settings[$tag]',
          'Hello {name}': 'Hello[$tag] {name}',
        });
        final AppLocalizations l10n = AppLocalizations.fromLocale(option.locale);
        expect(l10n.locale, option.locale, reason: tag);
        expect(l10n.t('Settings'), 'Settings[$tag]');
        expect(l10n.t('Hello {name}', <String, Object?>{'name': 'Ada'}), 'Hello[$tag] Ada');
        expect(l10n.t('Untranslated source key'), 'Untranslated source key');
      }
    });

    test('unknown platform locales resolve to English; zh resolves to zh-CN', () {
      expect(AppLocalizations.fromLocale(const Locale('sv')).locale, const Locale('en'));
      expect(AppLocalizations.fromLocale(const Locale('zh', 'TW')).locale, const Locale('zh', 'CN'));
      expect(AppLocalizations.resolveLocale(const Locale('pt', 'BR')), const Locale('pt'));
    });

    test('English fallback applies before any catalog is loaded', () {
      expect(AppLocalizations.fromLocale(const Locale('fr')).messages, isEmpty);
      expect(
        AppLocalizations.fromLocale(const Locale('fr')).t('Settings'),
        'Settings',
      );
    });

    test('partial and empty translations fall back to the English key', () {
      AppLocalizations.debugSetCatalog('de', <String, String>{
        'Settings': 'Einstellungen',
        'Language': '',
      });
      final AppLocalizations l10n = AppLocalizations.fromLocale(const Locale('de'));
      expect(l10n.t('Settings'), 'Einstellungen');
      expect(l10n.t('Language'), 'Language');
      expect(l10n.t('Play'), 'Play');
    });

    test('simple {name} placeholders interpolate and missing values stay intact', () {
      AppLocalizations.debugSetCatalog('es', <String, String>{
        'Saved {count} songs': 'Se guardaron {count} canciones',
        'Hello {name} from {place}': 'Hola {name} de {place}',
      });
      final AppLocalizations l10n = AppLocalizations.fromLocale(const Locale('es'));
      expect(
        l10n.t('Saved {count} songs', <String, Object?>{'count': 3}),
        'Se guardaron 3 canciones',
      );
      expect(
        l10n.t('Hello {name} from {place}', <String, Object?>{'name': 'Ada'}),
        'Hola Ada de {place}',
      );
      expect(l10n.t('Saved {count} songs'), 'Se guardaron {count} canciones');
    });
  });

  group('source key coverage', () {
    test('every literal l10n.t key exists in en.json with English identity', () {
      final Map<String, String> manifest = _readManifest();
      final Set<String> literalKeys = _literalLaunchKeys();
      expect(literalKeys, isNotEmpty);
      final List<String> missing = literalKeys
          .where((String key) => !manifest.containsKey(key))
          .toList()
        ..sort();
      expect(missing, isEmpty, reason: 'Missing en.json keys: $missing');
      for (final String key in literalKeys) {
        expect(manifest[key], key);
      }
    });

    test('runtime-selected message keys exist in en.json', () {
      final Map<String, String> manifest = _readManifest();
      for (final String key in _dynamicMessageKeys) {
        expect(manifest.containsKey(key), isTrue, reason: 'missing: $key');
        expect(manifest[key], key);
      }
    });

    test('en.json has no keys beyond the scanned source and dynamic set', () {
      final Map<String, String> manifest = _readManifest();
      final Set<String> known = <String>{
        ..._literalLaunchKeys(),
        ..._dynamicMessageKeys,
      };
      final List<String> extra = manifest.keys
          .where((String key) => !known.contains(key))
          .toList()
        ..sort();
      expect(extra, isEmpty, reason: 'Unaccounted en.json keys: $extra');
    });
  });
}
