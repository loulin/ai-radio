import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/timeline_controller.dart';
import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import 'launch_keys.dart';

const List<int> launchSleepTimerMinutes = <int>[15, 30, 60];

String formatSleepCountdown(int seconds) {
  final int safe = seconds < 0 ? 0 : seconds;
  final int minutes = safe ~/ 60;
  final int secs = safe % 60;
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

Future<void> showLaunchSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (BuildContext sheetContext) => const RadioSurfaceScope(
      surface: RadioSurface.night,
      child: LaunchSleepTimerSheet(),
    ),
  );
}

/// 15 / 30 / 60 minute sleep timer with a live countdown and cancel, plus a
/// debug-only 45-second option for acceptance tests.
class LaunchSleepTimerSheet extends ConsumerWidget {
  const LaunchSleepTimerSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final RadioPalette palette = context.radioPalette;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final TimelineState state = ref.watch(timelineControllerProvider);
    final TimelineController controller = ref.read(
      timelineControllerProvider.notifier,
    );
    final int? remaining = state.sleepRemainingSec;
    return Container(
      key: LaunchKeys.sleepTimerSheet,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      decoration: BoxDecoration(
        color: palette.raised,
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 3,
                  decoration: BoxDecoration(
                    color: palette.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      l10n.t('Sleep timer'),
                      style: RadioTypography.titleM.copyWith(
                        color: palette.text,
                        fontSize: 24,
                      ),
                    ),
                  ),
                  LineIconButton(
                    key: LaunchKeys.sleepTimerClose,
                    icon: RadioGlyph.close,
                    label: l10n.t('Close sleep timer'),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l10n.t(
                  'The sound fades out over the last 30 seconds, then pauses. Press play again to rejoin the live station.',
                ),
                style: RadioTypography.bodySmall.copyWith(
                  color: palette.text.withValues(alpha: 0.82),
                  height: 1.6,
                ),
              ),
              if (remaining != null) ...<Widget>[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: palette.line),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          l10n.t('Sleep in {time}', <String, Object?>{
                            'time': formatSleepCountdown(remaining),
                          }),
                          key: LaunchKeys.sleepTimerCountdown,
                          style: RadioTypography.body.copyWith(
                            color: palette.text,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ),
                      TextButton(
                        key: LaunchKeys.sleepTimerCancel,
                        onPressed: () =>
                            unawaited(controller.setSleepTimer(null)),
                        style: TextButton.styleFrom(
                          foregroundColor: palette.signalInk,
                          minimumSize: const Size(44, 44),
                        ),
                        child: Text(
                          l10n.t('Cancel timer'),
                          style: RadioTypography.caption.copyWith(
                            color: palette.signalInk,
                            decoration: TextDecoration.underline,
                            decorationColor: palette.signalInk,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              for (final int minutes in launchSleepTimerMinutes)
                _SleepOptionRow(
                  key: LaunchKeys.sleepTimerOption(minutes),
                  label: l10n.t(
                    '{minutes} minutes',
                    <String, Object?>{'minutes': minutes},
                  ),
                  palette: palette,
                  onTap: () => unawaited(
                    controller.setSleepTimer(Duration(minutes: minutes)),
                  ),
                ),
              if (kDebugMode)
                _SleepOptionRow(
                  key: LaunchKeys.sleepTimerDebug45Seconds,
                  label: l10n.t('45 seconds (debug)'),
                  palette: palette,
                  onTap: () => unawaited(
                    controller.setSleepTimer(const Duration(seconds: 45)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SleepOptionRow extends StatelessWidget {
  const _SleepOptionRow({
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
    final AppLocalizations l10n = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: l10n.t(
        'Sleep timer {label}',
        <String, Object?>{'label': label},
      ),
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: palette.line.withValues(alpha: 0.55),
                  ),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      label,
                      style: RadioTypography.body.copyWith(color: palette.text),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: palette.muted,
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
