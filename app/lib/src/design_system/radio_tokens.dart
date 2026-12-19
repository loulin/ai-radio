import 'package:flutter/material.dart';

/// Surface roles fixed by the Midnight FM brand.
///
/// These are deliberately *not* derived from [Brightness] / system theme.
/// A screen's surface is part of its design, not a user preference.
enum RadioSurface {
  /// Deep pine-night surface used by On Air, Live and Library.
  night,

  /// Warm-paper surface used by Request and Queue.
  paper,
}

/// Colour tokens for one surface.
///
/// All hex values in the app live in [RadioTokens] / this class; screens should
/// consume the palette instead of declaring their own colours.
@immutable
class RadioPalette {
  const RadioPalette({
    required this.surface,
    required this.base,
    required this.raised,
    required this.text,
    required this.muted,
    required this.line,
    required this.signal,
    required this.signalInk,
    required this.danger,
  });

  final RadioSurface surface;

  /// Page / scaffold background.
  final Color base;

  /// Secondary raised layer (inputs, sheets, secondary surfaces).
  final Color raised;

  /// Primary reading colour.
  final Color text;

  /// Secondary colour for metadata, numbers and hints (>= 4.5:1 on [base]).
  final Color muted;

  /// Hairline colour (already carries the design's 18–22% alpha).
  final Color line;

  /// The single accent colour. Use for dots, progress and selection marks.
  final Color signal;

  /// Text-safe accent for small copy on this surface (>= 4.5:1).
  final Color signalInk;

  /// Error / destructive semantics, calibrated for this surface.
  final Color danger;

  /// Shared ivory ink for filled buttons and the 64px play control.
  Color get ivory => RadioTokens.ivory;

  /// Shared deep ink for text on ivory.
  Color get ink => RadioTokens.ink;

  /// Deep-pine CTA fill (Request page primary button).
  Color get pine => RadioTokens.pine;

  /// Text on [pine].
  Color get onPine => RadioTokens.onPine;

  static const RadioPalette night = RadioPalette(
    surface: RadioSurface.night,
    base: RadioTokens.nightBase,
    raised: RadioTokens.nightRaised,
    text: RadioTokens.nightText,
    muted: RadioTokens.nightMuted,
    line: RadioTokens.nightLine,
    signal: RadioTokens.signal,
    signalInk: RadioTokens.signal,
    danger: RadioTokens.dangerOnNight,
  );

  static const RadioPalette paper = RadioPalette(
    surface: RadioSurface.paper,
    base: RadioTokens.paperBase,
    raised: RadioTokens.paperRaised,
    text: RadioTokens.paperText,
    muted: RadioTokens.paperMuted,
    line: RadioTokens.paperLine,
    signal: RadioTokens.signal,
    signalInk: RadioTokens.signalInkOnPaper,
    danger: RadioTokens.danger,
  );

  static RadioPalette of(RadioSurface surface) => surface.palette;
}

extension RadioSurfacePalette on RadioSurface {
  RadioPalette get palette => switch (this) {
    RadioSurface.night => RadioPalette.night,
    RadioSurface.paper => RadioPalette.paper,
  };

  Brightness get brightness =>
      this == RadioSurface.night ? Brightness.dark : Brightness.light;
}

/// Raw design tokens for Midnight FM.
///
/// The palette is the preferred API inside widgets; use these constants when a
/// token is shared between surfaces (for example [ivory] / [ink]).
abstract final class RadioTokens {
  // Night surface.
  static const Color nightBase = Color(0xFF111B18);
  static const Color nightRaised = Color(0xFF1A2723);
  static const Color nightText = Color(0xFFF1E7D6);
  static const Color nightMuted = Color(0xFFADA697);
  static const Color nightLine = Color(0x38F1E7D6); // #F1E7D6 at 22%

  // Paper surface.
  static const Color paperBase = Color(0xFFE9DFD2);
  static const Color paperRaised = Color(0xFFF0E7DC);
  static const Color paperText = Color(0xFF17221F);

  /// Calibrated from the reference #797468 so secondary copy clears 4.5:1
  /// on the warm paper surface (4.97:1 on [paperBase]).
  static const Color paperMuted = Color(0xFF625D53);
  static const Color paperLine = Color(0x2E17221F); // #17221F at 18%

  // Shared accents.
  static const Color signal = Color(0xFFC46A3C);

  /// Darker burnt orange used only for small copy on the paper surface.
  static const Color signalInkOnPaper = Color(0xFF974C25);
  static const Color danger = Color(0xFF9B4A3A);

  /// Lighter danger used for copy on the night surface (6.35:1 on base).
  static const Color dangerOnNight = Color(0xFFD08A76);

  // Shared fills.
  static const Color ivory = Color(0xFFF1E7D6);
  static const Color ink = Color(0xFF17221F);
  static const Color pine = Color(0xFF20362D);
  static const Color onPine = Color(0xFFF1E7D6);

  // Typography families (declared in pubspec.yaml, assets/fonts).
  static const String serifFamily = 'Noto Serif SC';
  static const String sansFamily = 'Noto Sans SC';
  static const String latinFamily = 'Inter';

  static const List<String> serifFallback = <String>[
    'Noto Serif CJK SC',
    'Songti SC',
    'STSong',
    'serif',
  ];
  static const List<String> sansFallback = <String>[
    'Noto Sans CJK SC',
    'PingFang SC',
    'Microsoft YaHei',
    'sans-serif',
  ];
  static const List<String> latinFallback = <String>[
    'Noto Sans SC',
    'Noto Sans CJK SC',
    'PingFang SC',
    'Helvetica Neue',
    'Arial',
    'sans-serif',
  ];

  /// Default scrim opacity over atmosphere imagery (design range 0.40–0.65).
  static const double scrimOpacity = 0.56;
  static const double minScrimOpacity = 0.40;
  static const double maxScrimOpacity = 0.65;
}

/// 8pt spacing scale and layout constants.
abstract final class RadioSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 40;
  static const double xxxl = 56;

  /// Horizontal page margin on a 393-wide phone.
  static const double pageHorizontal = lg;

  /// Space above a page's first title block.
  static const double pageTop = xl;

  /// Space between major sections.
  static const double sectionGap = xl;

  /// Minimum touch target (also used by LineIconButton).
  static const double minTap = 44;

  /// Max reading width used on tablets / landscape (content is centred).
  static const double maxContentWidth = 520;

  /// Height of [PrimaryPillButton].
  static const double buttonHeight = 56;

  /// Diameter of [PlayPauseButton].
  static const double playButtonSize = 64;

  static const EdgeInsets pageInsets = EdgeInsets.symmetric(
    horizontal: pageHorizontal,
  );
  static const EdgeInsets pagePadding = EdgeInsets.fromLTRB(
    pageHorizontal,
    pageTop,
    pageHorizontal,
    0,
  );
}

/// Corner radii and the 1px / 1.5px line language.
abstract final class RadioRadii {
  /// Containers stay square; only primary CTA and circular play controls round.
  static const double none = 0;
  static const double pill = 28;
  static const double circle = 999;

  static const BorderRadius pillBorder = BorderRadius.all(
    Radius.circular(circle),
  );
}

abstract final class RadioStroke {
  static const double hairline = 1;
  static const double icon = 1.5;
}

/// Motion tokens. Every ambient animation must respect
/// [MediaQueryData.disableAnimations].
abstract final class RadioMotion {
  static const Duration signalPulse = Duration(milliseconds: 2800);
  static const Duration waveDrift = Duration(milliseconds: 3200);
  static const Duration pageFade = Duration(milliseconds: 220);
  static const Duration tabFade = Duration(milliseconds: 200);
}

FontWeight _fontWeightFor(int weight) =>
    FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)];

TextStyle _serif({
  required double size,
  required double height,
  int weight = 400,
  double letterSpacing = 0,
  FontStyle fontStyle = FontStyle.normal,
}) {
  return TextStyle(
    fontFamily: RadioTokens.serifFamily,
    fontFamilyFallback: RadioTokens.serifFallback,
    fontSize: size,
    height: height,
    fontWeight: _fontWeightFor(weight),
    letterSpacing: letterSpacing,
    fontStyle: fontStyle,
    leadingDistribution: TextLeadingDistribution.even,
  );
}

TextStyle _sans({
  required double size,
  required double height,
  int weight = 400,
  double letterSpacing = 0,
}) {
  return TextStyle(
    fontFamily: RadioTokens.sansFamily,
    fontFamilyFallback: RadioTokens.sansFallback,
    fontSize: size,
    height: height,
    fontWeight: _fontWeightFor(weight),
    letterSpacing: letterSpacing,
    leadingDistribution: TextLeadingDistribution.even,
  );
}

TextStyle _latin({
  required double size,
  required double height,
  required int weight,
  double letterSpacing = 0,
  List<FontFeature>? features,
}) {
  return TextStyle(
    fontFamily: RadioTokens.latinFamily,
    fontFamilyFallback: RadioTokens.latinFallback,
    fontSize: size,
    height: height,
    fontWeight: _fontWeightFor(weight),
    letterSpacing: letterSpacing,
    fontFeatures: features,
    fontVariations: <FontVariation>[FontVariation('wght', weight.toDouble())],
    leadingDistribution: TextLeadingDistribution.even,
  );
}

/// Midnight FM type scale.
///
/// Styles intentionally carry no colour: [buildRadioTheme] paints them for each
/// surface, and a bare `Text` inherits the right colour from the theme.
abstract final class RadioTypography {
  /// 52 / 1.08 — song name, hero headings.
  static final TextStyle displayXl = _serif(
    size: 52,
    height: 1.08,
    weight: 400,
    letterSpacing: -0.4,
  );

  /// 42 / 1.12 — page and route headings.
  static final TextStyle displayL = _serif(
    size: 42,
    height: 1.12,
    weight: 400,
    letterSpacing: -0.2,
  );

  /// 24 / 1.35 — section titles and DJ name.
  static final TextStyle titleM = _serif(size: 24, height: 1.35, weight: 500);

  /// 20 / 1.30 — compact titles such as [TrackRow].
  static final TextStyle titleS = _serif(size: 20, height: 1.30, weight: 500);

  /// 15 / 1.60 — body copy and inputs.
  static final TextStyle body = _sans(size: 15, height: 1.60);

  /// 14 / 1.55 — compact body copy.
  static final TextStyle bodySmall = _sans(size: 14, height: 1.55);

  /// 12 / 1.50 — metadata and hints.
  static final TextStyle caption = _sans(size: 12, height: 1.50);

  /// 11 / 1.40, +0.16em, uppercase. Use [RadioEyebrow] for the uppercasing.
  static final TextStyle label = _latin(
    size: 11,
    height: 1.40,
    weight: 500,
    letterSpacing: 1.76,
  );

  /// 12 / 1.40 tabular figures — times, countdowns and track numbers.
  static final TextStyle mono = _latin(
    size: 12,
    height: 1.40,
    weight: 400,
    features: const <FontFeature>[FontFeature.tabularFigures()],
  );

  /// 15 / 1.20, medium — CTA and control labels.
  static final TextStyle button = _sans(size: 15, height: 1.20, weight: 500);

  /// 15 / 1.50 serif italic — the brand line and editorial asides.
  static final TextStyle brandItalic = _serif(
    size: 15,
    height: 1.50,
    weight: 400,
    fontStyle: FontStyle.italic,
  );

  /// Returns [style] with the requested weight. Inter uses its `wght` axis;
  /// the Noto families use the static 400/500 faces.
  static TextStyle withWeight(TextStyle style, int weight) {
    final bool isLatin = style.fontFamily == RadioTokens.latinFamily;
    return style.copyWith(
      fontWeight: _fontWeightFor(weight),
      fontVariations: isLatin
          ? <FontVariation>[FontVariation('wght', weight.toDouble())]
          : null,
    );
  }
}
