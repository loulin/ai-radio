import 'package:flutter/material.dart';

import 'radio_tokens.dart';

/// The two CTA tones allowed by the design system.
enum PrimaryPillButtonTone {
  /// Ivory fill + ink text: the default primary action on night surfaces.
  ivory,

  /// Deep-pine fill + ivory text: the Request page's 「请她唱这一首」.
  pine,
}

/// 56px-high, pill-shaped primary call to action.
///
/// A null [onPressed] or [isLoading] disables the button and prevents double
/// submits. The whole button is one semantics node ("button", enabled state,
/// label). Pass [loadingLabel] when submitting copy differs from the idle one.
class PrimaryPillButton extends StatelessWidget {
  const PrimaryPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = PrimaryPillButtonTone.ivory,
    this.isLoading = false,
    this.loadingLabel,
    this.expanded = true,
    this.height = RadioSpacing.buttonHeight,
    this.semanticsLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final PrimaryPillButtonTone tone;
  final bool isLoading;
  final String? loadingLabel;
  final bool expanded;
  final double height;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || isLoading;
    final Color background = switch (tone) {
      PrimaryPillButtonTone.ivory => RadioTokens.ivory,
      PrimaryPillButtonTone.pine => RadioTokens.pine,
    };
    final Color foreground = switch (tone) {
      PrimaryPillButtonTone.ivory => RadioTokens.ink,
      PrimaryPillButtonTone.pine => RadioTokens.onPine,
    };
    final String displayLabel = isLoading && loadingLabel != null
        ? loadingLabel!
        : label;

    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (isLoading) ...<Widget>[
          SizedBox.square(
            dimension: 15,
            child: CircularProgressIndicator(
              strokeWidth: 1.4,
              valueColor: AlwaysStoppedAnimation<Color>(foreground),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Text(
            displayLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: RadioTypography.button.copyWith(color: foreground),
          ),
        ),
      ],
    );

    final Widget button = Semantics(
      button: true,
      enabled: !disabled,
      label: semanticsLabel ?? label,
      onTap: disabled ? null : onPressed,
      child: ExcludeSemantics(
        child: Material(
          color: background,
          clipBehavior: Clip.antiAlias,
          shape: const StadiumBorder(),
          child: InkWell(
            onTap: disabled ? null : onPressed,
            customBorder: const StadiumBorder(),
            child: SizedBox(
              width: expanded ? double.infinity : null,
              height: height,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: expanded ? RadioSpacing.lg : RadioSpacing.xl,
                ),
                child: Center(child: content),
              ),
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
