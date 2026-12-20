import 'package:flutter/material.dart';

import 'radio_line_icon.dart';
import 'radio_theme.dart';
import 'radio_tokens.dart';

/// A line-only icon action with a 44×44 minimum touch target, an optional
/// visible caption and a semantics label.
///
/// [label] is required and is used for the accessible name and the tooltip.
/// [semanticLabel] can override it for richer copy (e.g. 「收藏曲目」).
/// When [isToggle] is true the [active] state is exposed through semantics.
/// [showLabel] draws the caption under the glyph (the On Air control row does
/// this); library row actions leave it false.
class LineIconButton extends StatelessWidget {
  const LineIconButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.semanticLabel,
    this.showLabel = false,
    this.active = false,
    this.isToggle = false,
    this.color,
    this.activeColor,
    this.iconSize = 22,
    this.minimumSize = RadioSpacing.minTap,
    this.surface,
    this.labelStyle,
    this.padding,
  });

  final RadioGlyph icon;
  final String label;
  final VoidCallback? onPressed;
  final String? semanticLabel;
  final bool showLabel;
  final bool active;
  final bool isToggle;
  final Color? color;
  final Color? activeColor;
  final double iconSize;
  final double minimumSize;
  final RadioSurface? surface;
  final TextStyle? labelStyle;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = surface?.palette ?? context.radioPalette;
    final Color effectiveColor = active
        ? (activeColor ?? palette.signal)
        : (color ??
              (onPressed == null
                  ? palette.muted.withValues(alpha: 0.45)
                  : palette.text));
    final String accessibleLabel = semanticLabel ?? label;

    final Widget glyph = RadioLineIcon(
      icon,
      size: iconSize,
      color: effectiveColor,
    );

    final Widget content = showLabel
        ? Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              glyph,
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style:
                    labelStyle ??
                    RadioTypography.caption.copyWith(
                      fontSize: 11,
                      height: 1.3,
                      color: effectiveColor,
                    ),
              ),
            ],
          )
        : Center(child: glyph);

    final Widget body = SizedBox(
      width: showLabel ? null : minimumSize,
      height: showLabel ? null : minimumSize,
      child: Padding(
        padding:
            padding ??
            (showLabel
                ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
                : EdgeInsets.zero),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: minimumSize,
            minHeight: minimumSize,
          ),
          child: Center(child: content),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: accessibleLabel,
      onTap: onPressed,
      toggled: isToggle ? active : null,
      selected: !isToggle && active ? true : null,
      child: Tooltip(
        message: accessibleLabel,
        excludeFromSemantics: true,
        child: ExcludeSemantics(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(RadioRadii.circle),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
