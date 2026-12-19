import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_localizations.dart';

/// Shared with the legacy Web client: a BCP-47-ish tag such as `zh-CN` or `ar`.
const String launchLocalePreferenceKey = 'midnight_fm_locale';

@immutable
class AppLocaleState {
  const AppLocaleState({
    required this.locale,
    this.catalogRevision = 0,
    this.initialized = false,
  });

  final Locale locale;

  /// Incremented when a message catalog finishes loading so [Localizations]
  /// reloads the (synchronously available) strings without changing locale.
  final int catalogRevision;

  /// True after the persisted preference has been read at startup.
  final bool initialized;

  AppLocaleState copyWith({
    Locale? locale,
    int? catalogRevision,
    bool? initialized,
  }) => AppLocaleState(
    locale: locale ?? this.locale,
    catalogRevision: catalogRevision ?? this.catalogRevision,
    initialized: initialized ?? this.initialized,
  );
}

final appLocaleControllerProvider =
    NotifierProvider<AppLocaleController, AppLocaleState>(
      AppLocaleController.new,
    );

/// Owns the app's locale: loads the saved preference (else the device locale,
/// else English), loads the matching catalog and persists every user choice.
///
/// Nothing here touches the timeline controller or audio playback, so changing
/// language never restarts the radio.
class AppLocaleController extends Notifier<AppLocaleState> {
  bool _disposed = false;
  bool _userSelected = false;
  Future<void> _ready = Future<void>.value();

  @override
  AppLocaleState build() {
    ref.onDispose(() => _disposed = true);
    final Locale initial = _systemLocale();
    _ready = _initialize(initial);
    return AppLocaleState(locale: initial);
  }

  /// Resolves once the saved preference has been applied.
  Future<void> ready() => _ready;

  Locale _systemLocale() {
    final PlatformDispatcher dispatcher =
        WidgetsBinding.instance.platformDispatcher;
    for (final Locale candidate in dispatcher.locales) {
      final Locale? match = AppLocalizations.matchLocale(candidate);
      if (match != null) return match;
    }
    return AppLocalizations.matchLocale(dispatcher.locale) ??
        AppLocalizations.englishLocale;
  }

  Future<void> _initialize(Locale initial) async {
    Locale target = initial;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final Locale? saved = AppLocalizations.matchLocaleTag(
        prefs.getString(launchLocalePreferenceKey),
      );
      if (saved != null) target = saved;
    } catch (_) {
      // Storage is best-effort: keep the system locale when it is unavailable.
    }
    if (_disposed) return;
    if (!_userSelected && target != state.locale) {
      state = state.copyWith(locale: target);
    }
    await _loadCatalog(_userSelected ? state.locale : target);
    if (_disposed) return;
    state = state.copyWith(initialized: true);
  }

  /// Applies [locale] immediately, persists it, then loads its catalog.
  Future<void> setLocale(Locale locale) async {
    final Locale resolved = AppLocalizations.resolveLocale(locale);
    _userSelected = true;
    final bool changed = resolved != state.locale;
    if (changed) state = state.copyWith(locale: resolved);
    await _persist(resolved);
    if (_disposed || !changed) return;
    await _loadCatalog(resolved);
  }

  Future<void> _loadCatalog(Locale locale) async {
    await AppLocalizations.ensureCatalog(AppLocalizations.localeTag(locale));
    if (_disposed) return;
    state = state.copyWith(catalogRevision: state.catalogRevision + 1);
  }

  Future<void> _persist(Locale locale) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        launchLocalePreferenceKey,
        AppLocalizations.localeTag(locale),
      );
    } catch (_) {
      // Persistence is best-effort; the in-memory choice still applies.
    }
  }
}