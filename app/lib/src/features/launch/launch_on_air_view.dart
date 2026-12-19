import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/launch_bootstrap.dart';
import '../../core/launch/launch_flags.dart';
import '../../core/launch/launch_links.dart';
import '../../core/launch/local_library.dart';
import '../../core/launch/timeline_controller.dart';
import '../../core/launch/timeline_math.dart';
import '../../design_system/design_system.dart';
import 'launch_keys.dart';
import 'launch_legal_page.dart';
import 'launch_sleep_timer_sheet.dart';

/// Screen 01 · On Air — live HTTP timeline playback over the night backdrop.
///
/// Strict live radio: the progress display is read-only (no seek), pause stops
/// this device only, and play always rejoins the live station from a fresh
/// `/v1/station/now`. Play/pause/mute never call legacy room endpoints.
class LaunchOnAirView extends ConsumerStatefulWidget {
  const LaunchOnAirView({super.key, this.onReport, this.onOpenLegal});

  final VoidCallback? onReport;
  final ValueChanged<LaunchLegalDocument>? onOpenLegal;

  @override
  ConsumerState<LaunchOnAirView> createState() => _LaunchOnAirViewState();
}

enum _OnAirMenuAction { share, sleep, report }

class _LaunchOnAirViewState extends ConsumerState<LaunchOnAirView> {
  bool _sharing = false;

  Future<void> _shareCurrent(TimelineState state) async {
    final String? trackId = state.trackId;
    if (trackId == null || _sharing) return;
    final BootstrapResolution? resolution = ref
        .read(launchBootstrapControllerProvider)
        .value;
    if (resolution == null) return;
    final Uri url = launchTrackShareUri(
      resolution.bootstrap.webOrigin,
      trackId,
    );
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    final Rect? origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() => _sharing = true);
    try {
      await ref
          .read(trackShareServiceProvider)
          .shareTrack(
            title: state.title,
            caption: state.caption,
            url: url,
            sharePositionOrigin: origin,
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open the share sheet.")),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _toggleFavourite(TimelineState state) async {
    if (state.trackId == null) return;
    await ref
        .read(localLibraryControllerProvider.notifier)
        .toggleFavourite(SavedTrack.fromTimeline(state));
  }

  Future<void> _openMore({required bool showReport}) async {
    final _OnAirMenuAction? action =
        await showModalBottomSheet<_OnAirMenuAction>(
          context: context,
          useSafeArea: true,
          backgroundColor: Colors.transparent,
          barrierColor: Colors.black.withValues(alpha: 0.62),
          builder: (BuildContext sheetContext) => RadioSurfaceScope(
            surface: RadioSurface.night,
            child: _OnAirMoreSheet(showReport: showReport),
          ),
        );
    if (!mounted || action == null) return;
    switch (action) {
      case _OnAirMenuAction.share:
        await _shareCurrent(ref.read(timelineControllerProvider));
      case _OnAirMenuAction.sleep:
        await showLaunchSleepTimerSheet(context);
      case _OnAirMenuAction.report:
        widget.onReport?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final TimelineState state = ref.watch(timelineControllerProvider);
    final TimelineController controller = ref.read(
      timelineControllerProvider.notifier,
    );
    final LaunchFlags flags = ref.watch(launchFlagsProvider);
    final bool isFavourite = ref.watch(
      localLibraryControllerProvider.select(
        (LocalLibraryState library) => library.isFavourite(state.trackId),
      ),
    );
    final double duration = state.durationSec;
    final double displayedPosition = state.safePositionSec;

    return SingleChildScrollView(
      key: LaunchKeys.onAirView,
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: RadioSpacing.maxContentWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _StatusLine(state: state, palette: palette),
              if (state.isPaused)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Play rejoins the live station.',
                    key: LaunchKeys.onAirPausedHint,
                    style: RadioTypography.caption.copyWith(
                      color: palette.muted,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (state.hasTrack && state.isFallback)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    "Live stream unavailable — playing our backup playlist. We'll switch back automatically.",
                    key: LaunchKeys.onAirFallbackNotice,
                    style: RadioTypography.caption.copyWith(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.55,
                    ),
                  ),
                ),
              if (state.isError)
                _buildError(palette, state, controller)
              else if (!state.hasTrack)
                _buildLoading(palette)
              else ...<Widget>[
                const SizedBox(height: 30),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        state.title,
                        key: LaunchKeys.onAirTrackTitle,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: RadioTypography.displayL.copyWith(
                          color: palette.text,
                          fontSize: 38,
                          height: 1.16,
                        ),
                      ),
                    ),
                    Column(
                      children: <Widget>[
                        LineIconButton(
                          key: LaunchKeys.onAirFavouriteButton,
                          icon: RadioGlyph.heart,
                          label: isFavourite
                              ? 'Remove from Liked'
                              : 'Save to Liked',
                          isToggle: true,
                          active: isFavourite,
                          onPressed: () => unawaited(_toggleFavourite(state)),
                        ),
                        Semantics(
                          button: true,
                          label: 'Share track',
                          child: ExcludeSemantics(
                            child: IconButton(
                              key: LaunchKeys.onAirShareButton,
                              onPressed: _sharing
                                  ? null
                                  : () => unawaited(_shareCurrent(state)),
                              icon: Icon(
                                Icons.ios_share_rounded,
                                size: 20,
                                color: palette.text.withValues(alpha: 0.9),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (state.caption.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    state.caption,
                    key: LaunchKeys.onAirTrackCaption,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: RadioTypography.body.copyWith(
                      color: palette.text.withValues(alpha: 0.78),
                      height: 1.6,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  'AI-generated music',
                  key: LaunchKeys.onAirAiNote,
                  style: RadioTypography.caption.copyWith(
                    color: palette.muted.withValues(alpha: 0.86),
                    fontSize: 12,
                    letterSpacing: 0.1,
                  ),
                ),
                const SizedBox(height: 26),
                SignalWave(
                  key: LaunchKeys.onAirProgressWave,
                  progress: state.progress,
                  height: 46,
                  color: palette.text.withValues(alpha: 0.7),
                  progressColor: palette.signal,
                ),
                const SizedBox(height: 2),
                Semantics(
                  key: LaunchKeys.onAirProgressBar,
                  container: true,
                  label: 'Live progress',
                  value:
                      '${formatTimelineTime(displayedPosition)} of ${formatTimelineTime(duration)}',
                  child: ExcludeSemantics(
                    child: SizedBox(
                      height: 4,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: duration > 0
                              ? (displayedPosition / duration).clamp(0.0, 1.0)
                              : 0,
                          minHeight: 4,
                          backgroundColor: palette.line,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            palette.signal,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: <Widget>[
                      Text(
                        formatTimelineTime(displayedPosition),
                        key: LaunchKeys.onAirPosition,
                        style: RadioTypography.mono.copyWith(
                          fontSize: 12.5,
                          color: palette.text.withValues(alpha: 0.86),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formatTimelineTime(duration),
                        key: LaunchKeys.onAirDuration,
                        style: RadioTypography.mono.copyWith(
                          fontSize: 12.5,
                          color: palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _ControlsRow(
                  state: state,
                  palette: palette,
                  controller: controller,
                  onMore: () => _openMore(
                    showReport:
                        flags.reportAvailable && widget.onReport != null,
                  ),
                ),
                if (state.sleepRemainingSec != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.bedtime_outlined,
                        size: 16,
                        color: palette.muted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Sleep timer · ${formatSleepCountdown(state.sleepRemainingSec!)}',
                          key: LaunchKeys.onAirSleepCountdown,
                          style: RadioTypography.caption.copyWith(
                            color: palette.text.withValues(alpha: 0.82),
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                      TextButton(
                        key: LaunchKeys.onAirSleepCancel,
                        onPressed: () =>
                            unawaited(controller.setSleepTimer(null)),
                        style: TextButton.styleFrom(
                          foregroundColor: palette.muted,
                          minimumSize: const Size(44, 44),
                        ),
                        child: Text(
                          'Cancel',
                          style: RadioTypography.caption.copyWith(
                            color: palette.muted,
                            decoration: TextDecoration.underline,
                            decorationColor: palette.line,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (state.nextTitle.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 30),
                  Container(height: 1, color: palette.line),
                  const SizedBox(height: 16),
                  Text(
                    'Up next',
                    style: RadioTypography.caption.copyWith(
                      color: palette.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    state.nextTitle,
                    key: LaunchKeys.onAirNextTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: RadioTypography.titleS.copyWith(
                      color: palette.text.withValues(alpha: 0.92),
                      fontSize: 18,
                    ),
                  ),
                ],
                const SizedBox(height: 28),
                Container(height: 1, color: palette.line),
                const SizedBox(height: 10),
                if (widget.onOpenLegal != null)
                  Row(
                    children: <Widget>[
                      _FooterLegalLink(
                        key: LaunchKeys.onAirPrivacyLink,
                        label: 'Privacy Policy',
                        palette: palette,
                        onTap: () =>
                            widget.onOpenLegal!(LaunchLegalDocument.privacy),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '·',
                          style: RadioTypography.caption.copyWith(
                            color: palette.muted,
                          ),
                        ),
                      ),
                      _FooterLegalLink(
                        key: LaunchKeys.onAirTermsLink,
                        label: 'Terms of Use',
                        palette: palette,
                        onTap: () =>
                            widget.onOpenLegal!(LaunchLegalDocument.terms),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoading(RadioPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(top: 54),
      child: Center(
        child: Column(
          children: <Widget>[
            SignalWave(
              progress: 0.12,
              height: 46,
              width: 190,
              color: palette.text.withValues(alpha: 0.36),
              progressColor: palette.signal,
              showProgressDot: true,
            ),
            const SizedBox(height: 24),
            SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                valueColor: AlwaysStoppedAnimation<Color>(palette.signal),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Tuning in…',
              key: LaunchKeys.onAirNotice,
              textAlign: TextAlign.center,
              style: RadioTypography.bodySmall.copyWith(color: palette.muted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(
    RadioPalette palette,
    TimelineState state,
    TimelineController controller,
  ) {
    return Padding(
      key: LaunchKeys.onAirError,
      padding: const EdgeInsets.only(top: 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'The signal is quiet.',
            style: RadioTypography.displayL.copyWith(
              color: palette.text,
              fontSize: 34,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            state.errorMessage ??
                "We couldn't reach the station. We'll try again shortly.",
            style: RadioTypography.body.copyWith(
              color: palette.text.withValues(alpha: 0.78),
              height: 1.6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Trying again on its own.',
            style: RadioTypography.caption.copyWith(color: palette.muted),
          ),
          const SizedBox(height: 18),
          TextButton(
            key: LaunchKeys.onAirRetryButton,
            onPressed: controller.retry,
            style: TextButton.styleFrom(
              foregroundColor: palette.muted,
              padding: EdgeInsets.zero,
              minimumSize: const Size(44, 44),
              alignment: Alignment.centerLeft,
            ),
            child: Text(
              'Try again',
              style: RadioTypography.caption.copyWith(
                color: palette.muted,
                fontSize: 12.5,
                decoration: TextDecoration.underline,
                decorationColor: palette.line,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _statusLabel(TimelineState state) {
  if (state.isPaused) return 'Paused';
  switch (state.phase) {
    case TimelinePhase.idle:
    case TimelinePhase.loading:
    case TimelinePhase.buffering:
      return 'Tuning in…';
    case TimelinePhase.playing:
      return state.isFallback ? 'Backup playlist' : 'Live';
    case TimelinePhase.fallback:
      return 'Backup playlist';
    case TimelinePhase.reconnecting:
      return 'Reconnecting…';
    case TimelinePhase.error:
      return 'Off air';
    case TimelinePhase.paused:
      return 'Paused';
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.state, required this.palette});

  final TimelineState state;
  final RadioPalette palette;

  @override
  Widget build(BuildContext context) {
    final bool livePlaying =
        state.phase == TimelinePhase.playing ||
        state.phase == TimelinePhase.fallback;
    final Color color = state.isError
        ? palette.danger
        : livePlaying
        ? palette.signal
        : palette.muted;
    final String label = _statusLabel(state);
    return Row(
      children: <Widget>[
        SignalDot(
          size: 7,
          color: color,
          animate: livePlaying,
          semanticLabel: 'Station status: $label',
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: Text(
            label,
            key: LaunchKeys.onAirStatusLabel,
            style: RadioTypography.caption.copyWith(
              color: state.isError
                  ? palette.danger
                  : palette.text.withValues(alpha: 0.84),
              fontSize: 12.5,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

class _ControlsRow extends StatelessWidget {
  const _ControlsRow({
    required this.state,
    required this.palette,
    required this.controller,
    required this.onMore,
  });

  final TimelineState state;
  final RadioPalette palette;
  final TimelineController controller;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: _MuteButton(
              state: state,
              palette: palette,
              controller: controller,
            ),
          ),
        ),
        PlayPauseButton(
          key: LaunchKeys.onAirPlayPause,
          isPlaying: state.isPlaying,
          isLoading: state.isBusy,
          size: 68,
          semanticLabel: state.isPlaying ? 'Pause' : 'Play',
          onPressed: state.isBusy
              ? null
              : () => unawaited(controller.togglePlayPause()),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: LineIconButton(
              key: LaunchKeys.onAirMoreButton,
              icon: RadioGlyph.more,
              label: 'More options',
              onPressed: onMore,
            ),
          ),
        ),
      ],
    );
  }
}

class _OnAirMoreSheet extends StatelessWidget {
  const _OnAirMoreSheet({required this.showReport});

  final bool showReport;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    return Container(
      key: LaunchKeys.onAirMoreSheet,
      decoration: BoxDecoration(
        color: palette.raised,
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 3,
              decoration: BoxDecoration(
                color: palette.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 6),
            _OnAirMenuItem(
              key: LaunchKeys.onAirMenuShare,
              icon: Icons.ios_share_rounded,
              label: 'Share this track',
              palette: palette,
              onTap: () => Navigator.of(context).pop(_OnAirMenuAction.share),
            ),
            _OnAirMenuItem(
              key: LaunchKeys.onAirMenuSleep,
              icon: Icons.bedtime_outlined,
              label: 'Sleep timer',
              palette: palette,
              onTap: () => Navigator.of(context).pop(_OnAirMenuAction.sleep),
            ),
            if (showReport)
              _OnAirMenuItem(
                key: LaunchKeys.onAirReportButton,
                icon: Icons.flag_outlined,
                label: 'Report this track',
                palette: palette,
                onTap: () => Navigator.of(context).pop(_OnAirMenuAction.report),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _OnAirMenuItem extends StatelessWidget {
  const _OnAirMenuItem({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final RadioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 19, color: palette.muted),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      style: RadioTypography.body.copyWith(color: palette.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MuteButton extends StatelessWidget {
  const _MuteButton({
    required this.state,
    required this.palette,
    required this.controller,
  });

  final TimelineState state;
  final RadioPalette palette;
  final TimelineController controller;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: state.isMuted ? 'Unmute audio' : 'Mute audio',
      child: ExcludeSemantics(
        child: Material(
          color: palette.raised.withValues(alpha: 0.55),
          shape: CircleBorder(side: BorderSide(color: palette.line)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: LaunchKeys.onAirMuteButton,
            onTap: () => unawaited(controller.toggleMute()),
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: 44,
              child: Icon(
                state.isMuted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                size: 20,
                color: palette.text.withValues(alpha: 0.9),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FooterLegalLink extends StatelessWidget {
  const _FooterLegalLink({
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
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  label,
                  style: RadioTypography.caption.copyWith(
                    fontSize: 11.5,
                    color: palette.muted,
                    decoration: TextDecoration.underline,
                    decorationColor: palette.line,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
