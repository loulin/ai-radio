import 'package:flutter/material.dart';

import 'radio_theme.dart';
import 'radio_tokens.dart';

/// Four text-only bottom tabs — 直播 / 点歌 / 歌单 / 曲库.
///
/// The current tab is marked by a 4px signal-orange dot above its label.
/// Every tab is at least 56px tall (and wraps its own bottom safe-area inset by
/// default). Tapping reports the index through [onTap]. The order is fixed so
/// pages can use the static index constants.
class TextBottomNav extends StatelessWidget {
  const TextBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.surface,
    this.applySafeArea = true,
    this.showTopLine = true,
    this.backgroundColor,
  });

  static const List<String> labels = <String>['直播', '点歌', '歌单', '曲库'];
  static const int liveIndex = 0;
  static const int requestIndex = 1;
  static const int queueIndex = 2;
  static const int libraryIndex = 3;

  final int currentIndex;
  final ValueChanged<int> onTap;
  final RadioSurface? surface;
  final bool applySafeArea;
  final bool showTopLine;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = surface?.palette ?? context.radioPalette;
    final double bottomInset = applySafeArea
        ? (MediaQuery.maybeOf(context)?.padding.bottom ?? 0)
        : 0;

    final Widget tabs = SizedBox(
      height: 56,
      child: Row(
        children: <Widget>[
          for (int i = 0; i < labels.length; i++)
            Expanded(
              child: _TextTab(
                label: labels[i],
                selected: i == currentIndex,
                palette: palette,
                onTap: () => onTap(i),
              ),
            ),
        ],
      ),
    );

    return ColoredBox(
      color: backgroundColor ?? Colors.transparent,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (showTopLine)
              Container(height: RadioStroke.hairline, color: palette.line),
            tabs,
          ],
        ),
      ),
    );
  }
}

class _TextTab extends StatelessWidget {
  const _TextTab({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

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
        child: InkWell(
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
    );
  }
}

/// Alias matching the technical plan's name.
typedef BottomTextNav = TextBottomNav;
