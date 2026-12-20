import 'package:flutter/material.dart';

import 'line_icon_button.dart';
import 'radio_line_icon.dart';
import 'radio_theme.dart';
import 'radio_tokens.dart';

/// A single track line — no artwork, the title is the cover.
///
/// [title] and [meta] are pre-formatted strings so the design system never
/// depends on the data layer (pages build e.g. `#104 · 城市民谣 · 2:00`).
/// The row renders an optional mono [leadingText] (queue position `01`),
/// the pin/play line actions, and the archived variant: dimmer copy and the
/// signal text action [onRegenerate] instead of pin/play.
///
/// The bottom hairline is included by default to match the 1px list rules;
/// set [showDivider] to false for the last row if needed.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.title,
    required this.meta,
    this.leadingText,
    this.archived = false,
    this.isPinned = false,
    this.onPin,
    this.onPlay,
    this.onRegenerate,
    this.pinLabel = '收藏曲目',
    this.unpinLabel = '取消收藏',
    this.playLabel = '加入播放队列',
    this.regenerateLabel = '重新制作',
    this.surface,
    this.padding = const EdgeInsets.symmetric(vertical: 10),
    this.showDivider = true,
    this.titleMaxLines = 1,
    this.metaMaxLines = 2,
  });

  final String title;
  final String meta;

  /// Small mono prefix such as `01` for the queue, or `#104`.
  final String? leadingText;

  /// Archived / evicted tracks are dimmer and only offer [onRegenerate].
  final bool archived;

  final bool isPinned;
  final VoidCallback? onPin;
  final VoidCallback? onPlay;
  final VoidCallback? onRegenerate;

  final String pinLabel;
  final String unpinLabel;
  final String playLabel;
  final String regenerateLabel;

  final RadioSurface? surface;
  final EdgeInsetsGeometry padding;
  final bool showDivider;
  final int titleMaxLines;
  final int metaMaxLines;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = surface?.palette ?? context.radioPalette;

    final Color titleColor = archived ? palette.muted : palette.text;
    final Color metaColor = archived && palette.surface == RadioSurface.night
        ? palette.muted.withValues(alpha: 0.82)
        : palette.muted;

    final Widget textBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          maxLines: titleMaxLines,
          overflow: TextOverflow.ellipsis,
          style: RadioTypography.titleS.copyWith(color: titleColor),
        ),
        const SizedBox(height: 4),
        Text(
          meta,
          maxLines: metaMaxLines,
          overflow: TextOverflow.ellipsis,
          style: RadioTypography.caption.copyWith(
            color: metaColor,
            fontSize: 11,
            height: 1.5,
          ),
        ),
      ],
    );

    final List<Widget> actions = <Widget>[];
    if (archived) {
      if (onRegenerate != null) {
        actions.add(
          _RegenerateTextAction(
            label: regenerateLabel,
            color: palette.signalInk,
            onTap: onRegenerate!,
          ),
        );
      }
    } else {
      if (onPin != null) {
        actions.add(
          LineIconButton(
            icon: RadioGlyph.pin,
            label: isPinned ? unpinLabel : pinLabel,
            onPressed: onPin,
            active: isPinned,
            isToggle: true,
            activeColor: palette.signal,
            color: palette.muted,
            surface: palette.surface,
          ),
        );
      }
      if (onPlay != null) {
        actions.add(
          LineIconButton(
            icon: RadioGlyph.play,
            label: playLabel,
            onPressed: onPlay,
            color: palette.text,
            surface: palette.surface,
          ),
        );
      }
    }

    final Widget row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 72),
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            if (leadingText != null)
              SizedBox(
                width: 32,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      leadingText!,
                      maxLines: 1,
                      style: RadioTypography.mono.copyWith(
                        color: metaColor,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(child: textBlock),
            if (actions.isNotEmpty) ...<Widget>[
              const SizedBox(width: 4),
              Row(mainAxisSize: MainAxisSize.min, children: actions),
            ],
          ],
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        row,
        if (showDivider)
          Container(height: RadioStroke.hairline, color: palette.line),
      ],
    );
  }
}

class _RegenerateTextAction extends StatelessWidget {
  const _RegenerateTextAction({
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
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: RadioSpacing.minTap,
              minHeight: RadioSpacing.minTap,
            ),
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                style: RadioTypography.withWeight(
                  RadioTypography.caption,
                  500,
                ).copyWith(color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
