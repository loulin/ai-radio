import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/launch/launch_bootstrap.dart';
import '../../core/launch/launch_links.dart';
import '../../design_system/design_system.dart';
import 'launch_keys.dart';

enum LaunchSettingsAction { privacy, terms }

Future<LaunchSettingsAction?> showLaunchSettingsSheet(BuildContext context) {
  return showModalBottomSheet<LaunchSettingsAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (BuildContext sheetContext) {
      return const RadioSurfaceScope(
        surface: RadioSurface.night,
        child: LaunchSettingsSheet(),
      );
    },
  );
}

/// Minimal Settings / About sheet: a human AI note, legal links, support email
/// and the app version only. Configuration sync is silent and never surfaced.
class LaunchSettingsSheet extends ConsumerStatefulWidget {
  const LaunchSettingsSheet({super.key});

  @override
  ConsumerState<LaunchSettingsSheet> createState() =>
      _LaunchSettingsSheetState();
}

class _LaunchSettingsSheetState extends ConsumerState<LaunchSettingsSheet> {
  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final BootstrapResolution? resolution = ref
        .watch(launchBootstrapControllerProvider)
        .value;
    final String supportEmail =
        resolution?.bootstrap.supportEmail ?? launchDefaultSupportEmail;

    return Container(
      key: LaunchKeys.settingsSheet,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.92,
      ),
      decoration: BoxDecoration(
        color: palette.raised,
        border: Border(top: BorderSide(color: palette.line)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 28),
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
                      'Settings',
                      style: RadioTypography.titleM.copyWith(
                        color: palette.text,
                        fontSize: 26,
                      ),
                    ),
                  ),
                  LineIconButton(
                    key: LaunchKeys.settingsCloseButton,
                    icon: RadioGlyph.close,
                    label: 'Close settings',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.',
                key: LaunchKeys.settingsAiDisclosure,
                style: RadioTypography.body.copyWith(
                  color: palette.text.withValues(alpha: 0.84),
                  height: 1.65,
                ),
              ),
              const SizedBox(height: 26),
              Container(height: 1, color: palette.line.withValues(alpha: 0.7)),
              _SettingsLinkRow(
                key: LaunchKeys.settingsPrivacyLink,
                label: 'Privacy Policy',
                palette: palette,
                onTap: () =>
                    Navigator.of(context).pop(LaunchSettingsAction.privacy),
              ),
              _SettingsLinkRow(
                key: LaunchKeys.settingsTermsLink,
                label: 'Terms of Use',
                palette: palette,
                onTap: () =>
                    Navigator.of(context).pop(LaunchSettingsAction.terms),
              ),
              Semantics(
                button: true,
                label: 'Email support at $supportEmail',
                child: ExcludeSemantics(
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: () => unawaited(
                        ref
                            .read(externalLinkLauncherProvider)
                            .launch(launchSupportEmailUri(supportEmail)),
                      ),
                      child: Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(minHeight: 52),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: palette.line.withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              'Support',
                              style: RadioTypography.caption.copyWith(
                                color: palette.muted,
                                fontSize: 11.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              supportEmail,
                              key: LaunchKeys.settingsSupportEmail,
                              style: RadioTypography.bodySmall.copyWith(
                                color: palette.text,
                                decoration: TextDecoration.underline,
                                decorationColor: palette.line,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'Version $launchAppVersion (1)',
                key: LaunchKeys.settingsAppVersion,
                style: RadioTypography.caption.copyWith(
                  color: palette.muted,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsLinkRow extends StatelessWidget {
  const _SettingsLinkRow({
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
