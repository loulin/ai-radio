import 'package:flutter/material.dart';

import 'radio_theme.dart';
import 'radio_tokens.dart';

/// Small uppercase eyebrow / label (NOW PLAYING, ON AIR, 今晚的节目单).
///
/// Typography: Inter 500, 11px, line-height 1.4, +0.16em tracking, default
/// colour = surface muted. ASCII is uppercased automatically; pass
/// `uppercase: false` to keep the source casing.
class RadioEyebrow extends StatelessWidget {
  const RadioEyebrow(
    this.text, {
    super.key,
    this.color,
    this.letterSpacing = 1.76,
    this.uppercase = true,
    this.textAlign = TextAlign.start,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.semanticsLabel,
  });

  final String text;
  final Color? color;
  final double letterSpacing;
  final bool uppercase;
  final TextAlign textAlign;
  final int maxLines;
  final TextOverflow overflow;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final TextStyle style = RadioTypography.label.copyWith(
      color: color ?? context.radioPalette.muted,
      letterSpacing: letterSpacing,
    );
    final Widget label = Text(
      uppercase ? text.toUpperCase() : text,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
    if (semanticsLabel == null) return label;
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: label,
    );
  }
}

/// Short alias used in the technical plan: `RadioLabel('UP NEXT')`.
typedef RadioLabel = RadioEyebrow;
