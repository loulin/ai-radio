import 'package:flutter/material.dart';

import 'radio_line_icon.dart';
import 'radio_tokens.dart';

/// 64px circular playback control: warm ivory disc with an ink play / pause
/// mark. It controls this device's listening state, not the station.
///
/// A null [onPressed] disables it; [isLoading] shows a thin progress ring for
/// the "starting" state. The default semantic label is 「开始收听」 /
/// 「暂停本机收听」 and can be overridden with [semanticLabel].
class PlayPauseButton extends StatelessWidget {
  const PlayPauseButton({
    super.key,
    required this.isPlaying,
    required this.onPressed,
    this.isLoading = false,
    this.semanticLabel,
    this.size = RadioSpacing.playButtonSize,
  });

  final bool isPlaying;
  final VoidCallback? onPressed;
  final bool isLoading;
  final String? semanticLabel;
  final double size;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || isLoading;
    final String accessibleLabel =
        semanticLabel ?? (isPlaying ? '暂停本机收听' : '开始收听');

    final Widget mark = isLoading
        ? SizedBox.square(
            dimension: size * 0.34,
            child: const CircularProgressIndicator(
              strokeWidth: 1.5,
              valueColor: AlwaysStoppedAnimation<Color>(RadioTokens.ink),
            ),
          )
        : RadioLineIcon(
            isPlaying ? RadioGlyph.pause : RadioGlyph.play,
            size: size * 0.42,
            color: RadioTokens.ink,
            filled: true,
          );

    final Widget button = Semantics(
      button: true,
      enabled: !disabled,
      label: accessibleLabel,
      onTap: disabled ? null : onPressed,
      child: ExcludeSemantics(
        child: Material(
          color: RadioTokens.ivory,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : onPressed,
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: size,
              child: Center(child: mark),
            ),
          ),
        ),
      ),
    );

    if (disabled && !isLoading) {
      return Opacity(opacity: 0.42, child: button);
    }
    return button;
  }
}
