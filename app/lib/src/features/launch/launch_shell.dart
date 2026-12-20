import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/launch/launch_bootstrap.dart';
import '../../core/launch/launch_flags.dart';
import '../../core/launch/launch_links.dart';
import '../../core/launch/local_library.dart';
import '../../core/launch/timeline_controller.dart';
import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import 'launch_keys.dart';
import 'launch_legal_page.dart';
import 'launch_library_view.dart';
import 'launch_on_air_view.dart';
import 'launch_report_sheet.dart';
import 'launch_request_view.dart';
import 'launch_settings_sheet.dart';

const String launchWelcomeConfirmedKey = 'ai_radio_launch_welcome_confirmed_v1';

enum LaunchTab { onAir, request, library }

/// Root shell for the lean launch client.
///
/// Gates: bootstrap loading → maintenance / update → 18+ welcome → main tabs.
/// Tabs: On Air, Request (always visible; explains when disabled) and Library
/// (hidden when library_browse is off). Settings and Report open as sheets.
class LaunchShell extends ConsumerStatefulWidget {
  const LaunchShell({super.key});

  @override
  ConsumerState<LaunchShell> createState() => _LaunchShellState();
}

class _LaunchShellState extends ConsumerState<LaunchShell>
    with WidgetsBindingObserver {
  bool _welcomeLoaded = false;
  bool _welcomeConfirmed = false;
  LaunchTab _tab = LaunchTab.onAir;
  final Set<LaunchTab> _visited = <LaunchTab>{LaunchTab.onAir};
  bool _autoStartRequested = false;
  bool _gateWasActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadWelcome();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(
        ref.read(launchBootstrapControllerProvider.notifier).refreshSilently(),
      );
      unawaited(
        ref.read(launchFlagsControllerProvider.notifier).onAppResumed(),
      );
      unawaited(ref.read(timelineControllerProvider.notifier).onAppResumed());
    } else {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        ref.read(launchFlagsControllerProvider.notifier).onAppPaused();
      }
      ref.read(timelineControllerProvider.notifier).onAppBackgrounded();
    }
  }

  void _refreshGates() {
    unawaited(ref.read(launchFlagsControllerProvider.notifier).refreshNow());
    unawaited(ref.read(launchBootstrapControllerProvider.notifier).refresh());
  }

  Future<void> _loadWelcome() async {
    bool confirmed = false;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      confirmed = prefs.getBool(launchWelcomeConfirmedKey) ?? false;
    } catch (_) {
      confirmed = false;
    }
    if (!mounted) return;
    setState(() {
      _welcomeConfirmed = confirmed;
      _welcomeLoaded = true;
    });
  }

  /// One click starts audio in the same gesture (no age checkbox gate), then
  /// remembers that the welcome screen was passed.
  void _handleEnter() {
    _autoStartRequested = true;
    setState(() => _welcomeConfirmed = true);
    unawaited(ref.read(timelineControllerProvider.notifier).start());
    unawaited(_rememberWelcomeConfirmed());
  }

  Future<void> _rememberWelcomeConfirmed() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(launchWelcomeConfirmedKey, true);
    } catch (_) {
      // Remembering the confirmation is best-effort; playback already started.
    }
  }

  void _selectTab(LaunchTab tab) {
    if (_tab == tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  Future<void> _openLegal(LaunchLegalDocument document, String supportEmail) {
    return Navigator.of(context).push<void>(
      radioFadeRoute<void>(
        builder: (BuildContext context) =>
            AnnotatedRegion<SystemUiOverlayStyle>(
              value: _paperSystemUi,
              child: LaunchLegalPage(
                document: document,
                supportEmail: supportEmail,
              ),
            ),
      ),
    );
  }

  Future<void> _openReport({
    String? trackId,
    String? requestId,
    required String subjectLabel,
  }) {
    return showLaunchReportSheet(
      context,
      trackId: trackId,
      requestId: requestId,
      subjectLabel: subjectLabel,
    );
  }

  Future<void> _openSettings(String supportEmail) async {
    final LaunchSettingsAction? action = await showLaunchSettingsSheet(context);
    if (!mounted || action == null) return;
    switch (action) {
      case LaunchSettingsAction.privacy:
        _openLegal(LaunchLegalDocument.privacy, supportEmail);
      case LaunchSettingsAction.terms:
        _openLegal(LaunchLegalDocument.terms, supportEmail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    // Server gate signals from now/maintenance and recovery to live both
    // revalidate config silently, so gates and flags catch up without a tap.
    ref.listen<TimelineState>(timelineControllerProvider, (
      TimelineState? previous,
      TimelineState next,
    ) {
      final bool gateSignal =
          previous != null &&
          next.serverRefreshSignal != previous.serverRefreshSignal;
      final bool recovered =
          previous != null &&
          next.phase == TimelinePhase.playing &&
          next.source == TimelineSource.live &&
          (previous.phase == TimelinePhase.reconnecting ||
              previous.phase == TimelinePhase.error ||
              previous.phase == TimelinePhase.fallback);
      if (gateSignal || recovered) {
        unawaited(
          ref.read(launchFlagsControllerProvider.notifier).refreshNow(),
        );
      }
    });

    final AsyncValue<BootstrapResolution> bootstrapAsync = ref.watch(
      launchBootstrapControllerProvider,
    );
    final BootstrapResolution? resolution = bootstrapAsync.value;
    final FlagsSnapshot? flagsSnapshot = ref
        .watch(launchFlagsControllerProvider)
        .value;
    final LaunchFlags flags = flagsSnapshot?.flags ?? LaunchFlags.safeDefault();
    final TimelineState timeline = ref.watch(timelineControllerProvider);
    // Starts the per-device favourites / Recently played tracker.
    ref.watch(
      localLibraryControllerProvider.select(
        (LocalLibraryState library) => library.loaded,
      ),
    );

    if (!_welcomeLoaded || (resolution == null && bootstrapAsync.isLoading)) {
      return const _LaunchSplash();
    }
    if (resolution == null) {
      return _LaunchBootstrapError(
        onRetry: () =>
            ref.read(launchBootstrapControllerProvider.notifier).refresh(),
      );
    }

    final LaunchBootstrap bootstrap = resolution.bootstrap;
    final bool maintenanceEnabled =
        flags.maintenance?.enabled ?? bootstrap.maintenanceEnabled;
    final String maintenanceMessage =
        flags.maintenance?.message ?? bootstrap.maintenanceMessage;
    final String minSupportedVersion =
        flags.release?.minSupportedVersion ?? bootstrap.minSupportedVersion;
    final String latestVersion =
        flags.release?.latestVersion ?? bootstrap.latestVersion;
    final bool requiresUpdate =
        compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0;

    if (maintenanceEnabled || requiresUpdate) {
      _gateWasActive = true;
      if (maintenanceEnabled) {
        return _LaunchMaintenanceGate(
          message: maintenanceMessage,
          onRetry: _refreshGates,
        );
      }
      return _LaunchUpdateGate(
        latestVersion: latestVersion,
        supportEmail: bootstrap.supportEmail,
        iosStoreUrl: flags.release?.iosStoreUrl,
        androidStoreUrl: flags.release?.androidStoreUrl,
        onRetry: _refreshGates,
      );
    }
    if (!_welcomeConfirmed) {
      return _LaunchWelcomeGate(
        onEnter: _handleEnter,
        onOpenLegal: (LaunchLegalDocument document) =>
            _openLegal(document, bootstrap.supportEmail),
      );
    }

    if (_gateWasActive) {
      _gateWasActive = false;
      // A dynamic maintenance or update gate just cleared: go straight back
      // to the radio without making the listener tap anything.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            ref.read(timelineControllerProvider.notifier).onGateCleared(),
          );
        }
      });
    }

    if (_tab == LaunchTab.library && !flags.libraryAvailable) {
      // Commit the fallback, not just a local render value: when the flag is
      // enabled again the listener must stay on On Air instead of being
      // bounced back into the previously hidden Library tab.
      _tab = LaunchTab.onAir;
    }
    final LaunchTab effectiveTab = _tab;
    if (!_autoStartRequested) {
      _autoStartRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(ref.read(timelineControllerProvider.notifier).start());
        }
      });
    }

    final List<LaunchTab> tabs = <LaunchTab>[
      LaunchTab.onAir,
      LaunchTab.request,
      if (flags.libraryAvailable) LaunchTab.library,
    ];
    final RadioSurface surface = effectiveTab == LaunchTab.request
        ? RadioSurface.paper
        : RadioSurface.night;
    final RadioPalette palette = surface.palette;

    final List<Widget> pages = <Widget>[
      LaunchOnAirView(
        onReport: flags.reportAvailable
            ? () => _openReport(
                trackId: timeline.trackId,
                subjectLabel: timeline.title.isEmpty
                    ? l10n.t('Current track')
                    : timeline.title,
              )
            : null,
        onOpenLegal: (LaunchLegalDocument document) =>
            _openLegal(document, bootstrap.supportEmail),
      ),
      _visited.contains(LaunchTab.request)
          ? AnnotatedRegion<SystemUiOverlayStyle>(
              value: _paperSystemUi,
              child: LaunchRequestView(
                onOpenLegal: (LaunchLegalDocument document) =>
                    _openLegal(document, bootstrap.supportEmail),
              ),
            )
          : const SizedBox.shrink(),
      _visited.contains(LaunchTab.library) && flags.libraryAvailable
          ? LaunchLibraryView(
              onReport: (track) =>
                  _openReport(trackId: track.id, subjectLabel: track.title),
            )
          : const SizedBox.shrink(),
    ];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: surface == RadioSurface.paper ? _paperSystemUi : _nightSystemUi,
      child: RadioSurfaceScope(
        surface: surface,
        child: Scaffold(
          key: LaunchKeys.shell,
          backgroundColor: palette.base,
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : RadioMotion.pageFade,
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                child: KeyedSubtree(
                  key: ValueKey<RadioSurface>(surface),
                  child: _LaunchBackdrop(tab: effectiveTab),
                ),
              ),
              SafeArea(
                bottom: false,
                child: Column(
                  children: <Widget>[
                    _LaunchTopBar(
                      palette: palette,
                      onSettings: () => _openSettings(bootstrap.supportEmail),
                    ),
                    Expanded(
                      child: IndexedStack(
                        index: effectiveTab.index,
                        children: pages,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: _LaunchTabBar(
            tabs: tabs,
            current: effectiveTab,
            surface: surface,
            onTap: _selectTab,
          ),
        ),
      ),
    );
  }
}

class _LaunchBackdrop extends StatelessWidget {
  const _LaunchBackdrop({required this.tab});

  final LaunchTab tab;

  @override
  Widget build(BuildContext context) {
    switch (tab) {
      case LaunchTab.onAir:
        return AtmosphereBackdrop.onAir(
          imageAsset: 'assets/images/atmosphere_on_air.jpg',
          scrimOpacity: 0.68,
        );
      case LaunchTab.request:
        return AtmosphereBackdrop.request(
          imageAsset: 'assets/images/atmosphere_paper.jpg',
          scrimOpacity: 0.52,
        );
      case LaunchTab.library:
        return AtmosphereBackdrop.library(
          imageAsset: 'assets/images/atmosphere_library.jpg',
          scrimOpacity: 0.68,
        );
    }
  }
}

class _LaunchTopBar extends StatelessWidget {
  const _LaunchTopBar({required this.palette, required this.onSettings});

  final RadioPalette palette;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.only(left: 24, right: 12),
        child: Row(
          children: <Widget>[
            Text(
              'Midnight FM',
              style: RadioTypography.titleS.copyWith(
                color: palette.text,
                fontSize: 20,
                letterSpacing: 0.2,
              ),
            ),
            const Spacer(),
            Semantics(
              button: true,
              label: l10n.t('Settings'),
              onTap: onSettings,
              child: ExcludeSemantics(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: LaunchKeys.settingsButton,
                    onTap: onSettings,
                    customBorder: const CircleBorder(),
                    child: SizedBox.square(
                      dimension: 44,
                      child: Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: palette.text.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LaunchTabBar extends StatelessWidget {
  const _LaunchTabBar({
    required this.tabs,
    required this.current,
    required this.surface,
    required this.onTap,
  });

  final List<LaunchTab> tabs;
  final LaunchTab current;
  final RadioSurface surface;
  final ValueChanged<LaunchTab> onTap;

  static String _label(LaunchTab tab, AppLocalizations l10n) => switch (tab) {
    LaunchTab.onAir => l10n.t('On Air'),
    LaunchTab.request => l10n.t('Request'),
    LaunchTab.library => l10n.t('Library'),
  };

  static const Map<LaunchTab, Key> _keys = <LaunchTab, Key>{
    LaunchTab.onAir: LaunchKeys.tabOnAir,
    LaunchTab.request: LaunchKeys.tabRequest,
    LaunchTab.library: LaunchKeys.tabLibrary,
  };

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final RadioPalette palette = surface.palette;
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(
        color: palette.base.withValues(alpha: 0.95),
        border: Border(top: BorderSide(color: palette.line)),
      ),
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: 56,
        child: Row(
          children: <Widget>[
            for (final LaunchTab tab in tabs)
              Expanded(
                child: _TabButton(
                  tabKey: _keys[tab]!,
                  label: _label(tab, l10n),
                  selected: tab == current,
                  palette: palette,
                  onTap: () => onTap(tab),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.tabKey,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final Key tabKey;
  final String label;
  final bool selected;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final TextStyle base = RadioTypography.bodySmall.copyWith(
      fontSize: 14,
      height: 1.2,
    );
    final TextStyle style = selected
        ? RadioTypography.withWeight(
            base,
            500,
          ).copyWith(color: palette.text, letterSpacing: 0.3)
        : base.copyWith(color: palette.muted, letterSpacing: 0.3);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: tabKey,
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  height: 4,
                  width: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: selected ? palette.signal : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(label, maxLines: 1, style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LaunchSplash extends StatelessWidget {
  const _LaunchSplash();

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    const RadioPalette palette = RadioPalette.night;
    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: Scaffold(
        backgroundColor: palette.base,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            AtmosphereBackdrop.onAir(
              imageAsset: 'assets/images/atmosphere_on_air.jpg',
              scrimOpacity: 0.72,
            ),
            SafeArea(
              child: Center(
                child: Column(
                  key: LaunchKeys.splash,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Midnight FM',
                      style: RadioTypography.displayL.copyWith(
                        color: palette.text,
                        fontSize: 36,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.4,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          RadioTokens.signal,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.t('Tuning in…'),
                      style: RadioTypography.caption.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LaunchWelcomeGate extends StatelessWidget {
  const _LaunchWelcomeGate({required this.onEnter, required this.onOpenLegal});

  final VoidCallback onEnter;
  final ValueChanged<LaunchLegalDocument> onOpenLegal;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    const RadioPalette palette = RadioPalette.night;
    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: Scaffold(
        backgroundColor: palette.base,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            AtmosphereBackdrop.onAir(
              imageAsset: 'assets/images/atmosphere_on_air.jpg',
              scrimOpacity: 0.74,
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  return SingleChildScrollView(
                    key: LaunchKeys.welcomeGate,
                    padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 52,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const SizedBox(height: 26),
                          Text(
                            'Midnight FM',
                            style: RadioTypography.displayXl.copyWith(
                              color: palette.text,
                              fontSize: 52,
                              height: 1.04,
                              letterSpacing: -0.8,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            l10n.t(
                              'A late-night station for the quiet hours. Songs for the long way home.',
                            ),
                            style: RadioTypography.body.copyWith(
                              color: palette.text.withValues(alpha: 0.8),
                              fontSize: 16,
                              height: 1.65,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            l10n.t('AI-generated music'),
                            key: LaunchKeys.welcomeAiDisclosure,
                            style: RadioTypography.caption.copyWith(
                              color: palette.text.withValues(alpha: 0.62),
                              fontSize: 12.5,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 52),
                          PrimaryPillButton(
                            key: LaunchKeys.welcomeStartButton,
                            label: l10n.t('Start listening'),
                            onPressed: onEnter,
                          ),
                          const SizedBox(height: 14),
                          Center(
                            child: Text(
                              l10n.t(
                                'No account needed · No name or email required',
                              ),
                              textAlign: TextAlign.center,
                              style: RadioTypography.caption.copyWith(
                                color: palette.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(height: 28),
                          Row(
                            children: <Widget>[
                              _WelcomeLegalLink(
                                key: LaunchKeys.welcomePrivacyLink,
                                label: l10n.t('Privacy Policy'),
                                palette: palette,
                                onTap: () =>
                                    onOpenLegal(LaunchLegalDocument.privacy),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  '·',
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                              ),
                              _WelcomeLegalLink(
                                key: LaunchKeys.welcomeTermsLink,
                                label: l10n.t('Terms of Use'),
                                palette: palette,
                                onTap: () =>
                                    onOpenLegal(LaunchLegalDocument.terms),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.t('18+ only'),
                            key: LaunchKeys.welcomeAgeNote,
                            style: RadioTypography.caption.copyWith(
                              color: palette.muted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WelcomeLegalLink extends StatelessWidget {
  const _WelcomeLegalLink({
    super.key,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                label,
                style: RadioTypography.caption.copyWith(
                  fontSize: 11.5,
                  color: palette.text.withValues(alpha: 0.88),
                  decoration: TextDecoration.underline,
                  decorationColor: palette.line,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GateFrame extends StatelessWidget {
  const _GateFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    const RadioPalette palette = RadioPalette.night;
    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: Scaffold(
        backgroundColor: palette.base,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            AtmosphereBackdrop.onAir(
              imageAsset: 'assets/images/atmosphere_on_air.jpg',
              scrimOpacity: 0.76,
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Midnight FM',
                          style: RadioTypography.titleS.copyWith(
                            color: palette.text.withValues(alpha: 0.8),
                            fontSize: 20,
                          ),
                        ),
                        const SizedBox(height: 52),
                        child,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

TextStyle _quietTextButtonStyle(RadioPalette palette) {
  return RadioTypography.caption.copyWith(
    color: palette.muted,
    fontSize: 12.5,
    decoration: TextDecoration.underline,
    decorationColor: palette.line,
  );
}

class _LaunchMaintenanceGate extends StatelessWidget {
  const _LaunchMaintenanceGate({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    const RadioPalette palette = RadioPalette.night;
    final String display = message.trim().isEmpty
        ? l10n.t('The station is taking a short break.')
        : message.trim();
    return _GateFrame(
      child: Column(
        key: LaunchKeys.maintenanceGate,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            l10n.t("We're tuning the signal."),
            style: RadioTypography.displayL.copyWith(
              color: palette.text,
              fontSize: 34,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            display,
            key: LaunchKeys.maintenanceMessage,
            style: RadioTypography.body.copyWith(
              color: palette.text.withValues(alpha: 0.8),
              height: 1.65,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            l10n.t(
              'The station will be back on its own. No need to do anything.',
            ),
            style: RadioTypography.caption.copyWith(color: palette.muted),
          ),
          const SizedBox(height: 10),
          TextButton(
            key: LaunchKeys.maintenanceRetryButton,
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: palette.muted,
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              alignment: Alignment.centerLeft,
            ),
            child: Text(
              l10n.t('Check again'),
              style: _quietTextButtonStyle(palette),
            ),
          ),
        ],
      ),
    );
  }
}

class _LaunchUpdateGate extends ConsumerWidget {
  const _LaunchUpdateGate({
    required this.latestVersion,
    required this.supportEmail,
    required this.onRetry,
    this.iosStoreUrl,
    this.androidStoreUrl,
  });

  final String latestVersion;
  final String supportEmail;
  final VoidCallback onRetry;
  final String? iosStoreUrl;
  final String? androidStoreUrl;

  String? _storeUrlForPlatform() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return iosStoreUrl;
      case TargetPlatform.android:
        return androidStoreUrl;
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    const RadioPalette palette = RadioPalette.night;
    final String? storeUrl = _storeUrlForPlatform();
    return _GateFrame(
      child: Column(
        key: LaunchKeys.updateGate,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            l10n.t('A new version is on the air.'),
            style: RadioTypography.displayL.copyWith(
              color: palette.text,
              fontSize: 34,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l10n.t(
              'Midnight FM {latestVersion} is ready. This version ({appVersion}) is no longer supported — please update the app to keep listening.',
              <String, Object?>{
                'latestVersion': latestVersion,
                'appVersion': launchAppVersion,
              },
            ),
            style: RadioTypography.body.copyWith(
              color: palette.text.withValues(alpha: 0.8),
              height: 1.65,
            ),
          ),
          if (storeUrl != null && storeUrl.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: PrimaryPillButton(
                key: LaunchKeys.updateStoreButton,
                label: l10n.t('Update the app'),
                onPressed: () => unawaited(
                  ref
                      .read(externalLinkLauncherProvider)
                      .launch(Uri.parse(storeUrl)),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Semantics(
            button: true,
            label: l10n.t('Email support at {email}', <String, Object?>{
              'email': supportEmail,
            }),
            onTap: () => unawaited(
              ref
                  .read(externalLinkLauncherProvider)
                  .launch(launchSupportEmailUri(supportEmail)),
            ),
            child: ExcludeSemantics(
              child: InkWell(
                onTap: () => unawaited(
                  ref
                      .read(externalLinkLauncherProvider)
                      .launch(launchSupportEmailUri(supportEmail)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    l10n.t('Need help? {email}', <String, Object?>{
                      'email': supportEmail,
                    }),
                    style: RadioTypography.caption.copyWith(
                      color: palette.muted,
                      decoration: TextDecoration.underline,
                      decorationColor: palette.line,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            key: LaunchKeys.updateRetryButton,
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: palette.muted,
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              alignment: Alignment.centerLeft,
            ),
            child: Text(
              l10n.t('Check again'),
              style: _quietTextButtonStyle(palette),
            ),
          ),
        ],
      ),
    );
  }
}

class _LaunchBootstrapError extends StatelessWidget {
  const _LaunchBootstrapError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    const RadioPalette palette = RadioPalette.night;
    return _GateFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            l10n.t('The signal is quiet.'),
            style: RadioTypography.displayL.copyWith(
              color: palette.text,
              fontSize: 34,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.t(
              "We couldn't reach the station. Check your connection and try again.",
            ),
            style: RadioTypography.body.copyWith(
              color: palette.text.withValues(alpha: 0.8),
              height: 1.65,
            ),
          ),
          const SizedBox(height: 24),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: PrimaryPillButton(
              label: l10n.t('Try again'),
              onPressed: onRetry,
            ),
          ),
        ],
      ),
    );
  }
}

const SystemUiOverlayStyle _nightSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarDividerColor: Colors.transparent,
);

const SystemUiOverlayStyle _paperSystemUi = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarDividerColor: Colors.transparent,
);
