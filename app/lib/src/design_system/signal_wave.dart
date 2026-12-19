import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'radio_theme.dart';
import 'radio_tokens.dart';

/// A 1px, hand-drawn-feeling signal wave to be placed under the Now Playing
/// heading. Bars are laid out symmetrically around the centre line, taper at
/// both ends and drift slowly unless Reduce Motion is on.
///
/// The wave is purely decorative: it is always wrapped in [ExcludeSemantics],
/// and its meaning is carried by the adjacent time/progress text. [progress]
/// (0..1) brightens the already-played part and moves the single signal dot.
class SignalWave extends StatefulWidget {
  const SignalWave({
    super.key,
    this.progress = 0,
    this.color,
    this.progressColor,
    this.animate = true,
    this.height = 54,
    this.width,
    this.showProgressDot = true,
  });

  /// 0..1 listening progress.
  final double progress;

  /// Colour of the waveform lines. Defaults to the surface text colour at 85%.
  final Color? color;

  /// Colour of the progress dot. Defaults to the signal orange.
  final Color? progressColor;

  /// Slow amplitude drift; disabled automatically by Reduce Motion.
  final bool animate;

  /// Default matches the 260 × 54 spec block.
  final double height;

  /// Leave null to fill the available width (falls back to 260 when unbounded).
  final double? width;

  final bool showProgressDot;

  @override
  State<SignalWave> createState() => _SignalWaveState();
}

class _SignalWaveState extends State<SignalWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: RadioMotion.waveDrift,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant SignalWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final bool reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bool shouldAnimate = widget.animate && !reduceMotion;
    if (shouldAnimate && !_animating) {
      _animating = true;
      _controller.repeat(reverse: true);
    } else if (!shouldAnimate && _animating) {
      _animating = false;
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = context.radioPalette;
    final Color waveColor =
        widget.color ?? palette.text.withValues(alpha: 0.85);
    final Color dotColor = widget.progressColor ?? RadioTokens.signal;

    return ExcludeSemantics(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double width = constraints.hasBoundedWidth
                ? constraints.maxWidth
                : (widget.width ?? 260);
            return RepaintBoundary(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (BuildContext context, Widget? child) {
                  return CustomPaint(
                    size: Size(width, widget.height),
                    painter: SignalWavePainter(
                      progress: widget.progress.clamp(0.0, 1.0).toDouble(),
                      color: waveColor,
                      progressColor: dotColor,
                      phase: _animating ? _controller.value : 0,
                      animate: _animating,
                      showProgressDot: widget.showProgressDot,
                    ),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

/// [CustomPainter] behind [SignalWave]. Public so tests and design specimens
/// can inspect the exact inputs of the current frame.
class SignalWavePainter extends CustomPainter {
  const SignalWavePainter({
    required this.progress,
    required this.color,
    required this.progressColor,
    this.phase = 0,
    this.animate = false,
    this.showProgressDot = true,
  });

  final double progress;
  final Color color;
  final Color progressColor;
  final double phase;
  final bool animate;
  final bool showProgressDot;

  static const double _dotRadius = 3.2;

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    if (w <= 0 || h <= 0) return;

    final double centerY = h / 2;
    final int count = math.max(8, (w / 4.4).round());
    final double usableWidth = math.max(1, w - 1);
    final double maxHalfHeight = h * 0.42;

    final Paint unplayedPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: color.a * 0.42);
    final Paint playedPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round
      ..color = color;
    final Paint dotPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = progressColor;

    final double progressWidth = usableWidth * progress;

    for (int i = 0; i < count; i++) {
      final double t = count == 1 ? 0.5 : i / (count - 1);
      final double x = 0.5 + usableWidth * t;

      final double taper = 0.16 + 0.84 * math.sin(math.pi * t);
      final double undulation =
          0.55 * math.sin(i * 1.19 + 0.8).abs() +
          0.45 * math.sin(i * 0.43 + 2.1).abs();
      final double variation = 0.36 + 0.46 * undulation;
      final double drift = animate
          ? 1 + 0.120 * math.sin(phase * math.pi * 2 + i * 0.37)
          : 1.0;
      final double halfHeight = (maxHalfHeight * taper * variation * drift)
          .clamp(1.6, maxHalfHeight);

      canvas.drawLine(
        Offset(x, centerY - halfHeight),
        Offset(x, centerY + halfHeight),
        x <= progressWidth ? playedPaint : unplayedPaint,
      );
    }

    if (showProgressDot) {
      final double dotX = progressWidth.clamp(0.0, usableWidth).toDouble();
      final double clampedX = dotX.clamp(
        _dotRadius,
        math.max(_dotRadius, w - _dotRadius),
      );
      canvas.drawCircle(Offset(clampedX, centerY), _dotRadius, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant SignalWavePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.phase != phase ||
        oldDelegate.animate != animate ||
        oldDelegate.showProgressDot != showProgressDot;
  }
}
