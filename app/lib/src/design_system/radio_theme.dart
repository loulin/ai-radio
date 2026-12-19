import 'package:flutter/material.dart';

import 'radio_tokens.dart';

/// Builds the lightweight Material theme for one of Midnight FM's two fixed
/// surface roles. The app keeps its brand appearance even when the system
/// switches between light and dark — pass the surface a screen actually uses.
ThemeData buildRadioTheme(RadioSurface surface) {
  final RadioPalette p = surface.palette;
  final Brightness brightness = surface.brightness;

  final ColorScheme baseScheme = ColorScheme.fromSeed(
    seedColor: RadioTokens.signal,
    brightness: brightness,
  );
  final ColorScheme scheme = baseScheme.copyWith(
    primary: p.signal,
    onPrimary: RadioTokens.ink,
    secondary: p.signal,
    onSecondary: RadioTokens.ink,
    tertiary: p.signal,
    onTertiary: RadioTokens.ink,
    error: p.danger,
    onError: brightness == Brightness.dark
        ? RadioTokens.ink
        : RadioTokens.ivory,
    surface: p.base,
    onSurface: p.text,
    onSurfaceVariant: p.muted,
    surfaceDim: p.base,
    surfaceBright: p.raised,
    surfaceContainerLowest: p.base,
    surfaceContainerLow: p.base,
    surfaceContainer: p.raised,
    surfaceContainerHigh: p.raised,
    surfaceContainerHighest: p.raised,
    primaryContainer: p.raised,
    onPrimaryContainer: p.text,
    secondaryContainer: p.raised,
    onSecondaryContainer: p.text,
    tertiaryContainer: p.raised,
    onTertiaryContainer: p.text,
    outline: p.line,
    outlineVariant: p.line,
    inverseSurface: p.text,
    onInverseSurface: p.base,
    inversePrimary: p.signalInk,
    shadow: Colors.transparent,
    scrim: p.base,
    surfaceTint: Colors.transparent,
  );

  final TextTheme textTheme = _radioTextTheme(surface);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.base,
    canvasColor: p.base,
    cardColor: p.raised,
    dividerColor: p.line,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    iconTheme: IconThemeData(color: p.text, size: 22),
    primaryIconTheme: IconThemeData(color: p.text, size: 22),
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: p.signal.withValues(alpha: 0.16),
    disabledColor: p.muted.withValues(alpha: 0.5),
    materialTapTargetSize: MaterialTapTargetSize.padded,
    visualDensity: VisualDensity.standard,
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: p.text,
      centerTitle: false,
      titleTextStyle: RadioTypography.titleM.copyWith(color: p.text),
      iconTheme: IconThemeData(color: p.text, size: 22),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.signal,
      selectionColor: p.signal.withValues(alpha: 0.28),
      selectionHandleColor: p.signal,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: false,
      contentPadding: EdgeInsets.zero,
      hintStyle: RadioTypography.body.copyWith(color: p.muted),
      helperStyle: RadioTypography.caption.copyWith(color: p.muted),
      errorStyle: RadioTypography.caption.copyWith(color: p.danger),
      labelStyle: RadioTypography.caption.copyWith(color: p.muted),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.raised,
      modalBackgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      dragHandleColor: p.line,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
      titleTextStyle: RadioTypography.titleM.copyWith(color: p.text),
      contentTextStyle: RadioTypography.body.copyWith(color: p.text),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.raised,
      contentTextStyle: RadioTypography.bodySmall.copyWith(color: p.text),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        for (final TargetPlatform platform in TargetPlatform.values)
          platform: const RadioFadePageTransitionsBuilder(),
      },
    ),
    extensions: <ThemeExtension<dynamic>>[RadioSurfaceThemeExtension(surface)],
  );
}

/// Cached theme for use by [RadioSurfaceScope]; identical surfaces share a
/// single immutable ThemeData instance.
ThemeData radioThemeFor(RadioSurface surface) =>
    surface == RadioSurface.night ? _nightTheme : _paperTheme;

final ThemeData _nightTheme = buildRadioTheme(RadioSurface.night);
final ThemeData _paperTheme = buildRadioTheme(RadioSurface.paper);

TextTheme _radioTextTheme(RadioSurface surface) {
  final RadioPalette p = surface.palette;
  final TextStyle titleSmall = RadioTypography.withWeight(
    RadioTypography.body,
    500,
  );
  return TextTheme(
    displayLarge: RadioTypography.displayXl.copyWith(color: p.text),
    displayMedium: RadioTypography.displayL.copyWith(color: p.text),
    displaySmall: RadioTypography.titleM.copyWith(color: p.text),
    headlineLarge: RadioTypography.displayL.copyWith(color: p.text),
    headlineMedium: RadioTypography.titleM.copyWith(color: p.text),
    headlineSmall: RadioTypography.titleS.copyWith(color: p.text),
    titleLarge: RadioTypography.titleM.copyWith(color: p.text),
    titleMedium: RadioTypography.titleS.copyWith(color: p.text),
    titleSmall: titleSmall.copyWith(color: p.text),
    bodyLarge: RadioTypography.body.copyWith(color: p.text),
    bodyMedium: RadioTypography.body.copyWith(color: p.text),
    bodySmall: RadioTypography.caption.copyWith(color: p.muted),
    labelLarge: RadioTypography.button.copyWith(color: p.text),
    labelMedium: RadioTypography.mono.copyWith(color: p.muted),
    labelSmall: RadioTypography.label.copyWith(color: p.muted),
  );
}

/// The surface role carried inside a [ThemeData]. Look it up through
/// [RadioSurfaceScope] / `context.radioPalette`; this also means wrapping a
/// page in `Theme(data: buildRadioTheme(RadioSurface.paper), ...)` is enough
/// for the design-system widgets to pick up the paper palette.
@immutable
class RadioSurfaceThemeExtension
    extends ThemeExtension<RadioSurfaceThemeExtension> {
  const RadioSurfaceThemeExtension(this.surface);

  final RadioSurface surface;

  @override
  RadioSurfaceThemeExtension copyWith({RadioSurface? surface}) =>
      RadioSurfaceThemeExtension(surface ?? this.surface);

  @override
  RadioSurfaceThemeExtension lerp(
    covariant ThemeExtension<RadioSurfaceThemeExtension>? other,
    double t,
  ) {
    return other is RadioSurfaceThemeExtension && t >= 0.5 ? other : this;
  }
}

/// Applies the matching [Theme] for a fixed surface role to its subtree.
///
/// Wrap a screen (or a tab) that uses the warm paper surface in
/// `RadioSurfaceScope(surface: RadioSurface.paper, child: ...)`. Components
/// also accept an explicit `surface:` argument for small snippets.
class RadioSurfaceScope extends StatelessWidget {
  const RadioSurfaceScope({
    super.key,
    required this.surface,
    required this.child,
  });

  final RadioSurface surface;
  final Widget child;

  static RadioSurface? maybeSurfaceOf(BuildContext context) {
    return Theme.of(context).extension<RadioSurfaceThemeExtension>()?.surface;
  }

  static RadioSurface surfaceOf(BuildContext context) =>
      maybeSurfaceOf(context) ?? RadioSurface.night;

  static RadioPalette paletteOf(BuildContext context) =>
      surfaceOf(context).palette;

  static RadioPalette? maybePaletteOf(BuildContext context) =>
      maybeSurfaceOf(context)?.palette;

  @override
  Widget build(BuildContext context) {
    return Theme(data: radioThemeFor(surface), child: child);
  }
}

/// Convenience accessors for components and feature pages.
extension RadioThemeContext on BuildContext {
  /// The palette of the nearest [RadioSurfaceScope] (night when no scope is
  /// present — always wrap paper screens).
  RadioPalette get radioPalette => RadioSurfaceScope.paletteOf(this);

  /// The nearest scope's surface, falling back to night.
  RadioSurface get radioSurface => RadioSurfaceScope.surfaceOf(this);
}

/// Fade-only page transitions (180–240 ms token) with Reduce Motion support.
class RadioFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const RadioFadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return child;
    }
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      child: child,
    );
  }
}

/// A lightweight fade route for full-screen pushes such as Live.
/// Uses the 220 ms [RadioMotion.pageFade] duration and skips the fade when
/// the platform asks for reduced motion.
Route<T> radioFadeRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
  bool fullscreenDialog = false,
}) {
  return PageRouteBuilder<T>(
    settings: settings,
    fullscreenDialog: fullscreenDialog,
    transitionDuration: RadioMotion.pageFade,
    reverseTransitionDuration: RadioMotion.pageFade,
    pageBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => builder(context),
    transitionsBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child,
        ) {
          if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
            return child;
          }
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            ),
            child: child,
          );
        },
  );
}
