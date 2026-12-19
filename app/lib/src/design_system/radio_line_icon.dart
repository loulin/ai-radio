import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'radio_theme.dart';
import 'radio_tokens.dart';

/// Line glyphs drawn by the design system at a unified 24×24 optical grid.
enum RadioGlyph {
  heart,
  play,
  pause,
  next,
  mic,
  plus,
  close,
  arrowLeft,
  search,
  pin,
  retry,
  stop,
  check,
  chevronDown,
  more,
}

/// 1.5px line icon in the Midnight FM visual language.
///
/// Use [RadioLineIcon] directly for decorative glyphs (search field, mic,
/// status rows). [LineIconButton] adds the touch target, label and semantics.
class RadioLineIcon extends StatelessWidget {
  const RadioLineIcon(
    this.glyph, {
    super.key,
    this.size = 22,
    this.color,
    this.strokeWidth = RadioStroke.icon,
    this.filled = false,
    this.semanticLabel,
  });

  final RadioGlyph glyph;
  final double size;
  final Color? color;
  final double strokeWidth;

  /// Fill closed shapes — used for the play/pause marks and stop square.
  final bool filled;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final Color iconColor = color ?? context.radioPalette.text;
    final Widget icon = SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _RadioGlyphPainter(
          glyph: glyph,
          color: iconColor,
          strokeWidth: strokeWidth,
          filled: filled,
        ),
      ),
    );
    if (semanticLabel != null) {
      return Semantics(
        label: semanticLabel,
        child: ExcludeSemantics(child: icon),
      );
    }
    return ExcludeSemantics(child: icon);
  }
}

class _RadioGlyphPainter extends CustomPainter {
  const _RadioGlyphPainter({
    required this.glyph,
    required this.color,
    required this.strokeWidth,
    required this.filled,
  });

  final RadioGlyph glyph;
  final Color color;
  final double strokeWidth;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = math.min(size.width, size.height) / 24;
    if (scale <= 0) return;
    canvas.save();
    canvas.translate(
      (size.width - 24 * scale) / 2,
      (size.height - 24 * scale) / 2,
    );
    canvas.scale(scale);

    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final Paint fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (glyph) {
      case RadioGlyph.heart:
        final Path path = Path()
          ..moveTo(12, 20.2)
          ..cubicTo(9.5, 18.2, 3.7, 14.1, 3.7, 8.8)
          ..cubicTo(3.7, 6.3, 5.7, 4.4, 8.1, 4.4)
          ..cubicTo(9.7, 4.4, 11.1, 5.2, 12, 6.6)
          ..cubicTo(12.9, 5.2, 14.3, 4.4, 15.9, 4.4)
          ..cubicTo(18.3, 4.4, 20.3, 6.3, 20.3, 8.8)
          ..cubicTo(20.3, 14.1, 14.5, 18.2, 12, 20.2)
          ..close();
        canvas.drawPath(path, filled ? fill : stroke);
      case RadioGlyph.play:
        final Path path = Path()
          ..moveTo(8.2, 5.4)
          ..lineTo(19.0, 12)
          ..lineTo(8.2, 18.6)
          ..close();
        canvas.drawPath(path, filled ? fill : stroke);
      case RadioGlyph.pause:
        final RRect left = RRect.fromRectAndRadius(
          const Rect.fromLTWH(6.6, 5.0, 4.2, 14.0),
          const Radius.circular(1.2),
        );
        final RRect right = RRect.fromRectAndRadius(
          const Rect.fromLTWH(13.2, 5.0, 4.2, 14.0),
          const Radius.circular(1.2),
        );
        canvas.drawRRect(left, filled ? fill : stroke);
        canvas.drawRRect(right, filled ? fill : stroke);
      case RadioGlyph.next:
        final Path triangle = Path()
          ..moveTo(6.2, 5.9)
          ..lineTo(15.2, 12)
          ..lineTo(6.2, 18.1)
          ..close();
        canvas.drawPath(triangle, filled ? fill : stroke);
        canvas.drawLine(
          const Offset(18.3, 6.0),
          const Offset(18.3, 18.0),
          stroke,
        );
      case RadioGlyph.mic:
        final RRect capsule = RRect.fromRectAndRadius(
          const Rect.fromLTWH(9.0, 3.2, 6.0, 11.0),
          const Radius.circular(3.0),
        );
        canvas.drawRRect(capsule, stroke);
        final Rect arcRect = Rect.fromCircle(
          center: const Offset(12, 11.7),
          radius: 6.5,
        );
        canvas.drawArc(arcRect, 0, math.pi, false, stroke);
        canvas.drawLine(const Offset(12, 18.2), const Offset(12, 21.0), stroke);
        canvas.drawLine(
          const Offset(8.4, 21.0),
          const Offset(15.6, 21.0),
          stroke,
        );
      case RadioGlyph.plus:
        canvas.drawLine(const Offset(12, 5), const Offset(12, 19), stroke);
        canvas.drawLine(const Offset(5, 12), const Offset(19, 12), stroke);
      case RadioGlyph.close:
        canvas.drawLine(
          const Offset(5.6, 5.6),
          const Offset(18.4, 18.4),
          stroke,
        );
        canvas.drawLine(
          const Offset(18.4, 5.6),
          const Offset(5.6, 18.4),
          stroke,
        );
      case RadioGlyph.arrowLeft:
        canvas.drawLine(const Offset(19, 12), const Offset(5, 12), stroke);
        final Path head = Path()
          ..moveTo(11.4, 5.6)
          ..lineTo(5, 12)
          ..lineTo(11.4, 18.4);
        canvas.drawPath(head, stroke);
      case RadioGlyph.search:
        canvas.drawCircle(const Offset(10.6, 10.6), 6.1, stroke);
        canvas.drawLine(
          const Offset(15.2, 15.2),
          const Offset(20.0, 20.0),
          stroke,
        );
      case RadioGlyph.pin:
        final Path path = Path()
          ..moveTo(8.3, 4.2)
          ..lineTo(15.7, 4.2)
          ..moveTo(9.2, 4.2)
          ..lineTo(8.4, 10.2)
          ..lineTo(5.5, 12.8)
          ..lineTo(18.5, 12.8)
          ..lineTo(15.6, 10.2)
          ..lineTo(14.8, 4.2)
          ..moveTo(12, 12.8)
          ..lineTo(12, 20.2);
        canvas.drawPath(path, stroke);
      case RadioGlyph.retry:
        const Offset center = Offset(12, 12);
        const double radius = 6.6;
        const double start = -math.pi * 0.32;
        const double sweep = math.pi * 1.5;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          start,
          sweep,
          false,
          stroke,
        );
        final double endAngle = start + sweep;
        final Offset end =
            center + Offset(math.cos(endAngle), math.sin(endAngle)) * radius;
        final Offset tangent = Offset(-math.sin(endAngle), math.cos(endAngle));
        final Offset normal = Offset(math.cos(endAngle), math.sin(endAngle));
        canvas.drawLine(end, end - tangent * 3.0 + normal * 2.0, stroke);
        canvas.drawLine(end, end - tangent * 3.0 - normal * 2.0, stroke);
      case RadioGlyph.stop:
        final RRect square = RRect.fromRectAndRadius(
          const Rect.fromLTWH(6.0, 6.0, 12.0, 12.0),
          const Radius.circular(1.6),
        );
        canvas.drawRRect(square, filled ? fill : stroke);
      case RadioGlyph.check:
        final Path path = Path()
          ..moveTo(4.8, 12.6)
          ..lineTo(9.6, 17.4)
          ..lineTo(19.2, 6.8);
        canvas.drawPath(path, stroke);
      case RadioGlyph.chevronDown:
        final Path path = Path()
          ..moveTo(6, 9.2)
          ..lineTo(12, 15.2)
          ..lineTo(18, 9.2);
        canvas.drawPath(path, stroke);
      case RadioGlyph.more:
        canvas.drawCircle(const Offset(5.5, 12), 1.3, fill);
        canvas.drawCircle(const Offset(12, 12), 1.3, fill);
        canvas.drawCircle(const Offset(18.5, 12), 1.3, fill);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RadioGlyphPainter oldDelegate) {
    return oldDelegate.glyph != glyph ||
        oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.filled != filled;
  }
}
