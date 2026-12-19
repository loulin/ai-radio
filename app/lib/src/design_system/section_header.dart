import 'package:flutter/material.dart';

import 'radio_eyebrow.dart';
import 'radio_theme.dart';
import 'radio_tokens.dart';

/// Group heading used by every section (将响起, 正在成形, UP NEXT…).
///
/// Renders an optional [eyebrow] above a serif title and an optional
/// [trailing] widget (count, link, small action) aligned to the title baseline.
/// [titleStyle] can be overridden for page-level headings
/// (e.g. RadioTypography.displayL.copyWith(color: palette.text)).
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.trailing,
    this.titleStyle,
    this.padding = EdgeInsets.zero,
    this.titleMaxLines = 2,
    this.semanticsLabel,
  });

  final String title;
  final String? eyebrow;
  final Widget? trailing;
  final TextStyle? titleStyle;
  final EdgeInsetsGeometry padding;
  final int titleMaxLines;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final TextStyle style =
        titleStyle ?? RadioTypography.titleM.copyWith(color: palette.text);

    final Widget titleWidget = Semantics(
      header: true,
      label: semanticsLabel,
      excludeSemantics: semanticsLabel != null,
      child: Text(
        title,
        maxLines: titleMaxLines,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (eyebrow != null) ...<Widget>[
            RadioEyebrow(eyebrow!),
            const SizedBox(height: 8),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(child: titleWidget),
              if (trailing != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 3),
                  child: trailing!,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
