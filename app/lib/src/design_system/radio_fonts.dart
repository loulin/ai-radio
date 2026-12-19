import 'package:flutter/services.dart';

Future<void>? _loadFuture;

/// Loads the three bundled OFL families into the Flutter test engine.
///
/// In the running app the `fonts:` block in pubspec.yaml registers them
/// automatically. Widget and golden tests use the platform test font unless
/// the app fonts are loaded explicitly, so call this once in `setUpAll`:
///
/// ```dart
/// setUpAll(loadRadioFonts);
/// ```
///
/// Repeated calls in the same isolate are no-ops.
Future<void> loadRadioFonts() => _loadFuture ??= _loadRadioFonts();

Future<void> _loadRadioFonts() async {
  const Map<String, List<String>> families = <String, List<String>>{
    'Noto Serif SC': <String>[
      'assets/fonts/NotoSerifSC-Regular.otf',
      'assets/fonts/NotoSerifSC-Medium.otf',
    ],
    'Noto Sans SC': <String>[
      'assets/fonts/NotoSansSC-Regular.otf',
      'assets/fonts/NotoSansSC-Medium.otf',
    ],
    'Inter': <String>['assets/fonts/Inter-VariableFont_opsz_wght.ttf'],
  };

  for (final MapEntry<String, List<String>> family in families.entries) {
    final FontLoader loader = FontLoader(family.key);
    for (final String path in family.value) {
      loader.addFont(rootBundle.load(path));
    }
    await loader.load();
  }
}
