import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/format.dart';
import '../../core/mic/mic.dart';
import '../../core/models/models.dart';
import '../../core/room/room.dart';
import '../../core/session/session.dart';
import '../../design_system/design_system.dart';

/// Which primary action the 64px circle currently offers.
enum _LivePrimaryAction { start, end, retry }

/// Screen 03 · 连麦 — full-screen voice conversation with 暖暖.
///
/// The page owns its own [Scaffold] and has no bottom navigation. The
/// auto-dispose [micControllerProvider] is watched for the lifetime of the
/// route so the session is released when the page leaves the tree; explicit
/// exits still await [MicController.end] before popping.
class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage>
    with WidgetsBindingObserver {
  bool _showGain = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (!mounted) return;
    ref.read(micControllerProvider.notifier).handleAppLifecycleState(state);
  }

  void _ignoreErrors(Future<void> future) {
    unawaited(future.catchError((Object _) {}));
  }

  void _toggleGain() {
    setState(() => _showGain = !_showGain);
  }

  void _handlePrimaryPressed(_LivePrimaryAction action) {
    final MicController controller = ref.read(micControllerProvider.notifier);
    switch (action) {
      case _LivePrimaryAction.start:
        _ignoreErrors(controller.acquire());
      case _LivePrimaryAction.retry:
        _ignoreErrors(controller.retry());
      case _LivePrimaryAction.end:
        unawaited(_requestLeave());
    }
  }

  /// Releases the microphone/lease and only then pops the route.
  ///
  /// While an active session is on mic the user first confirms through the
  /// 「结束连麦？」 sheet; 「继续」 keeps the session, 「结束」 releases it.
  Future<void> _requestLeave() async {
    if (_leaving) return;
    _leaving = true;
    try {
      final MicStatus status = ref.read(micControllerProvider).status;
      if (status == MicStatus.onMic) {
        final bool? confirmed = await _showEndConfirmation();
        if (confirmed != true || !mounted) return;
      }
      if (!mounted) return;
      await ref.read(micControllerProvider.notifier).end();
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      _leaving = false;
    }
  }

  Future<bool?> _showEndConfirmation() {
    final RadioPalette palette = RadioSurface.night.palette;
    return showModalBottomSheet<bool>(
      context: context,
      backgroundColor: palette.raised,
      barrierColor: palette.base.withValues(alpha: 0.72),
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      builder: (BuildContext sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  '结束连麦？',
                  style: RadioTypography.titleM.copyWith(color: palette.text),
                ),
                const SizedBox(height: 8),
                Text(
                  '结束后会释放麦克风，暖暖就不能听到你说话了。',
                  style: RadioTypography.bodySmall.copyWith(
                    color: palette.muted,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    _SheetTextAction(
                      label: '继续',
                      color: palette.text,
                      onTap: () => Navigator.of(sheetContext).pop(false),
                    ),
                    const SizedBox(width: 8),
                    _SheetTextAction(
                      label: '结束',
                      color: palette.signal,
                      onTap: () => Navigator.of(sheetContext).pop(true),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep the autoDispose controller alive for the whole route.
    final MicState mic = ref.watch(micControllerProvider);
    final RoomState room = ref.watch(roomControllerProvider);
    final String? mySessionId = ref.watch(clientSessionIdProvider).value;
    final DateTime now = ref.watch(micNowProvider)();
    final bool heldByAnother = _heldByAnother(
      room.snapshot?.mic,
      mySessionId,
      now,
    );

    return RadioSurfaceScope(
      surface: RadioSurface.night,
      child: Builder(
        builder: (BuildContext context) {
          final RadioPalette palette = context.radioPalette;
          final bool isOnMic = mic.status == MicStatus.onMic;
          final bool isAcquiring = mic.status == MicStatus.acquiring;
          final bool isEnding = mic.status == MicStatus.ending;
          final bool remoteOccupied =
              heldByAnother && !isOnMic && !isAcquiring && !isEnding;
          final bool occupied =
              mic.status == MicStatus.occupied || remoteOccupied;
          final bool canRetry =
              !occupied &&
              (mic.status == MicStatus.permissionDenied ||
                  mic.status == MicStatus.expired ||
                  mic.status == MicStatus.error);

          final _LivePrimaryAction action = isOnMic
              ? _LivePrimaryAction.end
              : (canRetry
                    ? _LivePrimaryAction.retry
                    : _LivePrimaryAction.start);
          final bool enabled =
              isOnMic ||
              canRetry ||
              (mic.status == MicStatus.idle && !occupied);

          final String statusText = _statusText(mic, occupied);
          final Color statusColor = _isErrorStatus(mic, occupied)
              ? palette.danger
              : palette.text;
          final String transcript = mic.transcript.trim();
          final String subtitle = transcript.isEmpty
              ? (isOnMic ? '正在等待你的声音…' : '夜色还长，你慢慢说。')
              : transcript;

          final String caption;
          final RadioGlyph icon;
          final bool filledIcon;
          final String semanticLabel;
          if (isOnMic) {
            caption = '结束连麦 · ${formatDuration(mic.remainingSeconds)}';
            icon = RadioGlyph.stop;
            filledIcon = true;
            semanticLabel = '结束连麦';
          } else if (isEnding) {
            caption = '结束连麦';
            icon = RadioGlyph.stop;
            filledIcon = true;
            semanticLabel = '结束连麦';
          } else if (canRetry) {
            caption = '再次尝试';
            icon = RadioGlyph.retry;
            filledIcon = false;
            semanticLabel = '再次尝试';
          } else {
            caption = '开始连麦';
            icon = RadioGlyph.mic;
            filledIcon = false;
            semanticLabel = '开始连麦';
          }

          final BorderSide border = BorderSide(
            color: enabled
                ? palette.signal
                : palette.muted.withValues(alpha: 0.55),
            width: RadioStroke.icon,
          );

          return PopScope<void>(
            canPop: false,
            onPopInvokedWithResult: (bool didPop, void result) {
              if (didPop) return;
              unawaited(_requestLeave());
            },
            child: Scaffold(
              backgroundColor: RadioTokens.nightBase,
              body: AtmosphereBackdrop.live(
                imageAsset: 'assets/images/atmosphere_live.jpg',
                child: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: RadioSpacing.maxContentWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: RadioSpacing.pageHorizontal,
                        ),
                        child: Column(
                          children: <Widget>[
                            _LiveTopBar(
                              palette: palette,
                              countdown: isOnMic
                                  ? formatDuration(mic.remainingSeconds)
                                  : null,
                              onClose: () => unawaited(_requestLeave()),
                            ),
                            Expanded(
                              child: Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: RadioSpacing.md,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      _PulseRings(
                                        color: palette.text,
                                        active: isOnMic,
                                      ),
                                      const SizedBox(height: 20),
                                      Text(
                                        'AI 主播 暖暖',
                                        maxLines: 1,
                                        style: RadioTypography.displayL
                                            .copyWith(
                                              color: palette.text,
                                              letterSpacing: 2,
                                            ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        statusText,
                                        textAlign: TextAlign.center,
                                        style: RadioTypography.body.copyWith(
                                          color: statusColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      if (mic.status ==
                                          MicStatus
                                              .permissionDenied) ...<Widget>[
                                        const SizedBox(height: 6),
                                        Text(
                                          '若系统不再弹出授权，请到系统设置中开启麦克风权限。',
                                          textAlign: TextAlign.center,
                                          style: RadioTypography.caption
                                              .copyWith(color: palette.muted),
                                        ),
                                      ],
                                      const SizedBox(height: 12),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Text(
                                          subtitle,
                                          textAlign: TextAlign.center,
                                          maxLines: 4,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              RadioTypography.withWeight(
                                                RadioTypography.titleS,
                                                400,
                                              ).copyWith(
                                                color: palette.text,
                                                height: 1.5,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (!isOnMic && !isEnding)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '连麦语音仅用于本次对话，请勿提供敏感信息。',
                                  textAlign: TextAlign.center,
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                              ),
                            _MicGainControl(
                              palette: palette,
                              gain: mic.gain,
                              expanded: _showGain,
                              onToggle: _toggleGain,
                              onChanged: (double value) {
                                ref
                                    .read(micControllerProvider.notifier)
                                    .setGain(value);
                              },
                            ),
                            const SizedBox(height: RadioSpacing.md),
                            _LiveCircleButton(
                              palette: palette,
                              icon: icon,
                              filledIcon: filledIcon,
                              enabled: enabled,
                              semanticLabel: semanticLabel,
                              onPressed: enabled
                                  ? () => _handlePrimaryPressed(action)
                                  : null,
                              border: border,
                            ),
                            const SizedBox(height: 6),
                            ExcludeSemantics(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: enabled
                                    ? () => _handlePrimaryPressed(action)
                                    : null,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: RadioSpacing.minTap,
                                    minHeight: RadioSpacing.minTap,
                                  ),
                                  child: Center(
                                    child: Text(
                                      caption,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: RadioTypography.caption.copyWith(
                                        color: enabled
                                            ? palette.ivory
                                            : palette.muted,
                                        fontFeatures: const <FontFeature>[
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: RadioSpacing.xs),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static bool _heldByAnother(
    MicStateDto? mic,
    String? mySessionId,
    DateTime now,
  ) {
    if (mic == null) return false;
    final String? holder = mic.holderSessionId;
    if (holder == null || holder.isEmpty) return false;
    if (mySessionId == null || holder == mySessionId) return false;
    return mic.isOccupiedAt(now);
  }

  static bool _isErrorStatus(MicState mic, bool occupied) {
    if (occupied) return false;
    return mic.status == MicStatus.permissionDenied ||
        mic.status == MicStatus.expired ||
        mic.status == MicStatus.error;
  }

  static String _statusText(MicState mic, bool occupied) {
    if (occupied) return MicMessages.occupied;
    return switch (mic.status) {
      MicStatus.idle => '点击下方按钮，与 AI 主播暖暖语音对话',
      MicStatus.acquiring => MicMessages.acquiring,
      MicStatus.onMic => _djStatusText(mic.djState),
      MicStatus.ending => '正在结束连麦…',
      MicStatus.occupied => MicMessages.occupied,
      MicStatus.permissionDenied => MicMessages.permissionDenied,
      MicStatus.expired => MicMessages.expired,
      MicStatus.error => mic.errorMessage ?? MicMessages.unknownError,
    };
  }

  static String _djStatusText(DjState state) {
    return switch (state) {
      DjState.idle => '我在听',
      DjState.listening => '正在听你说',
      DjState.thinking => '正在想下一句',
      DjState.speaking => '正在说话',
    };
  }
}

class _LiveTopBar extends StatelessWidget {
  const _LiveTopBar({
    required this.palette,
    required this.countdown,
    required this.onClose,
  });

  final RadioPalette palette;
  final String? countdown;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Align(
            alignment: Alignment.centerLeft,
            child: LineIconButton(
              key: const Key('live-close-button'),
              icon: RadioGlyph.close,
              label: '关闭',
              onPressed: onClose,
              iconSize: 22,
              color: palette.text,
              surface: RadioSurface.night,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SignalDot(size: 8, color: palette.signal),
              const SizedBox(width: 8),
              Text(
                countdown == null ? 'AI 主播 暖暖' : '与暖暖同频 · $countdown',
                maxLines: 1,
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 1px concentric wave rings around the thin-line 「暖」 circle.
class _PulseRings extends StatelessWidget {
  const _PulseRings({required this.color, required this.active});

  final Color color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 208,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            CustomPaint(
              size: const Size.square(208),
              painter: _PulseRingsPainter(color: color, active: active),
            ),
            SizedBox.square(
              dimension: 100,
              child: Center(
                child: ExcludeSemantics(
                  child: Text(
                    '暖',
                    maxLines: 1,
                    style: RadioTypography.displayL.copyWith(
                      color: color,
                      fontSize: 38,
                      height: 1,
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

class _PulseRingsPainter extends CustomPainter {
  const _PulseRingsPainter({required this.color, required this.active});

  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final Paint ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = RadioStroke.hairline
      ..isAntiAlias = true;

    final double baseAlpha = active ? 0.34 : 0.20;
    const List<double> radii = <double>[66, 84, 102];
    for (int i = 0; i < radii.length; i++) {
      ring.color = color.withValues(alpha: baseAlpha * (1 - i * 0.28));
      canvas.drawCircle(center, radii[i], ring);
    }
    // Thin-line circle that holds 「暖」.
    ring
      ..color = color.withValues(alpha: active ? 0.72 : 0.55)
      ..strokeWidth = RadioStroke.icon;
    canvas.drawCircle(center, 50, ring);
  }

  @override
  bool shouldRepaint(covariant _PulseRingsPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.active != active;
  }
}

class _MicGainControl extends StatelessWidget {
  const _MicGainControl({
    required this.palette,
    required this.gain,
    required this.expanded,
    required this.onToggle,
    required this.onChanged,
  });

  final RadioPalette palette;
  final double gain;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final double safeGain = gain.clamp(micMinGain, micMaxGain).toDouble();
    final int percent = (safeGain * 100).round();
    final String gainLabel = '话筒 $percent%';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          key: const Key('live-gain-control'),
          button: true,
          toggled: expanded,
          label: gainLabel,
          hint: '调整话筒音量',
          child: Tooltip(
            message: '调整话筒音量',
            excludeFromSemantics: true,
            child: ExcludeSemantics(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onToggle,
                  borderRadius: BorderRadius.circular(22),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: RadioSpacing.minTap,
                      minHeight: RadioSpacing.minTap,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          RadioLineIcon(
                            RadioGlyph.mic,
                            size: 18,
                            color: palette.text,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            gainLabel,
                            style: RadioTypography.bodySmall.copyWith(
                              color: palette.text,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          RadioLineIcon(
                            expanded ? RadioGlyph.chevronDown : RadioGlyph.more,
                            size: 16,
                            color: palette.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (expanded)
          SizedBox(
            width: 240,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: RadioStroke.hairline,
                activeTrackColor: palette.signal,
                inactiveTrackColor: palette.line,
                thumbColor: palette.ivory,
                overlayShape: SliderComponentShape.noOverlay,
                tickMarkShape: SliderTickMarkShape.noTickMark,
                showValueIndicator: ShowValueIndicator.never,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 5,
                  elevation: 0,
                  pressedElevation: 0,
                ),
              ),
              child: Slider(
                key: const Key('live-gain-slider'),
                value: safeGain,
                min: micMinGain,
                max: micMaxGain,
                divisions: 20,
                label: gainLabel,
                semanticFormatterCallback: (double value) =>
                    '话筒 ${(value * 100).round()}%',
                onChanged: onChanged,
              ),
            ),
          ),
      ],
    );
  }
}

class _LiveCircleButton extends StatelessWidget {
  const _LiveCircleButton({
    required this.palette,
    required this.icon,
    required this.filledIcon,
    required this.enabled,
    required this.semanticLabel,
    required this.onPressed,
    required this.border,
  });

  final RadioPalette palette;
  final RadioGlyph icon;
  final bool filledIcon;
  final bool enabled;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final BorderSide border;

  @override
  Widget build(BuildContext context) {
    final Color iconColor = enabled ? palette.ivory : palette.muted;
    return Semantics(
      key: const Key('live-primary-button'),
      button: true,
      enabled: enabled,
      label: semanticLabel,
      child: Tooltip(
        message: semanticLabel,
        excludeFromSemantics: true,
        child: ExcludeSemantics(
          child: Opacity(
            opacity: enabled ? 1 : 0.5,
            child: Container(
              width: RadioSpacing.playButtonSize,
              height: RadioSpacing.playButtonSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.fromBorderSide(border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: enabled ? onPressed : null,
                  customBorder: const CircleBorder(),
                  child: Center(
                    child: RadioLineIcon(
                      icon,
                      size: 24,
                      color: iconColor,
                      filled: filledIcon,
                    ),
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

class _SheetTextAction extends StatelessWidget {
  const _SheetTextAction({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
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
            borderRadius: BorderRadius.circular(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: RadioSpacing.minTap,
                minHeight: RadioSpacing.minTap,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  child: Text(
                    label,
                    style: RadioTypography.body.copyWith(
                      color: color,
                      fontWeight: FontWeight.w500,
                    ),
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
