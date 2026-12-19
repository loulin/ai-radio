import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'radio_tokens.dart';

/// Procedural atmosphere motifs for the five Midnight FM screens.
///
/// These are deliberately quiet standalone illustrations (no reference
/// artwork, no network photos): a night skyline, paper leaf shadows, a warm
/// room window and night branches. They are painted below the scrim.
enum AtmosphereMotif {
  /// On Air — late-night skyline with a sparse warm horizon.
  cityNight,

  /// Request — paper with soft window light and leaf shadows.
  paperLeaves,

  /// Live — dark interior with a warm window.
  warmRoom,

  /// Queue — paper with fine, pale branch shadows.
  paperBranches,

  /// Library — night branches / tree silhouettes.
  nightTrees,
}

/// Full-bleed atmospheric background with a contrast scrim.
///
/// Use one of the screen constructors ([AtmosphereBackdrop.onAir],
/// [AtmosphereBackdrop.request], [AtmosphereBackdrop.live],
/// [AtmosphereBackdrop.queue], [AtmosphereBackdrop.library]) for a ready-made
/// scene, or the default constructor with a [surface] and optional [motif].
/// [child] is laid over the background and receives the full viewport size.
///
/// An [image] / [imageAsset] may be supplied to use a photographic layer; it
/// is decoded at the screen's physical width (capped at 4096) and covered by
/// the surface's 40–65% scrim. If the image is missing, the procedural motif
/// underneath remains as the graceful fallback.
class AtmosphereBackdrop extends StatelessWidget {
  const AtmosphereBackdrop({
    super.key,
    this.surface = RadioSurface.night,
    this.motif,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
    this.child,
  }) : assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  /// On Air: night city skyline, bottom dark.
  const AtmosphereBackdrop.onAir({
    super.key,
    this.child,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
  }) : surface = RadioSurface.night,
       motif = AtmosphereMotif.cityNight,
       assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  /// Request: warm paper with leaf/window shadows and soft light.
  const AtmosphereBackdrop.request({
    super.key,
    this.child,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
  }) : surface = RadioSurface.paper,
       motif = AtmosphereMotif.paperLeaves,
       assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  /// Live: dark interior with a warm window.
  const AtmosphereBackdrop.live({
    super.key,
    this.child,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
  }) : surface = RadioSurface.night,
       motif = AtmosphereMotif.warmRoom,
       assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  /// Queue: warm paper with fine, pale branch shadows.
  const AtmosphereBackdrop.queue({
    super.key,
    this.child,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
  }) : surface = RadioSurface.paper,
       motif = AtmosphereMotif.paperBranches,
       assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  /// Library: night branches / tree silhouettes.
  const AtmosphereBackdrop.library({
    super.key,
    this.child,
    this.image,
    this.imageAsset,
    this.imageAlignment = Alignment.center,
    this.imageFit = BoxFit.cover,
    this.scrimOpacity = RadioTokens.scrimOpacity,
  }) : surface = RadioSurface.night,
       motif = AtmosphereMotif.nightTrees,
       assert(
         image == null || imageAsset == null,
         'Pass either image or imageAsset, not both.',
       );

  final RadioSurface surface;
  final AtmosphereMotif? motif;
  final ImageProvider<Object>? image;
  final String? imageAsset;
  final AlignmentGeometry imageAlignment;
  final BoxFit imageFit;

  /// 0.40–0.65 as set by the design system. Values outside are clamped.
  final double scrimOpacity;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final RadioPalette palette = surface.palette;
    final MediaQueryData? media = MediaQuery.maybeOf(context);
    final double logicalWidth = (media?.size.width ?? 393).clamp(1, 4096);
    final double dpr = (media?.devicePixelRatio ?? 1).clamp(1, 4);
    final int cacheWidth = (logicalWidth * dpr).round().clamp(1, 4096);

    final AtmosphereMotif effectiveMotif =
        motif ??
        (surface == RadioSurface.night
            ? AtmosphereMotif.cityNight
            : AtmosphereMotif.paperLeaves);

    final ImageProvider<Object>? provider =
        image ??
        (imageAsset == null ? null : AssetImage(imageAsset!, bundle: null));

    final double opacity = scrimOpacity.clamp(
      RadioTokens.minScrimOpacity,
      RadioTokens.maxScrimOpacity,
    );

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: palette.base),
        RepaintBoundary(
          child: CustomPaint(
            isComplex: true,
            willChange: false,
            painter: _AtmospherePainter(
              motif: effectiveMotif,
              palette: palette,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        if (provider != null)
          Positioned.fill(
            child: ExcludeSemantics(
              child: Image(
                image: ResizeImage(
                  provider,
                  width: cacheWidth,
                  allowUpscaling: false,
                ),
                fit: imageFit,
                alignment: imageAlignment,
                width: double.infinity,
                height: double.infinity,
                excludeFromSemantics: true,
                errorBuilder:
                    (
                      BuildContext context,
                      Object error,
                      StackTrace? stackTrace,
                    ) => const SizedBox.shrink(),
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(decoration: _scrimDecoration(palette, opacity)),
          ),
        ),
        ?child,
      ],
    );
  }
}

BoxDecoration _scrimDecoration(RadioPalette palette, double opacity) {
  const double min = RadioTokens.minScrimOpacity;
  const double max = RadioTokens.maxScrimOpacity;
  final double top = (opacity * 0.82).clamp(min, max);
  final double middle = (opacity * 0.94).clamp(min, max);
  final double bottom = (opacity * 1.12).clamp(min, max);
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const <double>[0, 0.55, 1],
      colors: <Color>[
        palette.base.withValues(alpha: top),
        palette.base.withValues(alpha: middle),
        palette.base.withValues(alpha: bottom),
      ],
    ),
  );
}

class _AtmospherePainter extends CustomPainter {
  const _AtmospherePainter({required this.motif, required this.palette});

  final AtmosphereMotif motif;
  final RadioPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    _paintBase(canvas, rect);
    switch (motif) {
      case AtmosphereMotif.cityNight:
        _paintCityNight(canvas, size);
      case AtmosphereMotif.paperLeaves:
        _paintPaperLeaves(canvas, size);
      case AtmosphereMotif.warmRoom:
        _paintWarmRoom(canvas, size);
      case AtmosphereMotif.paperBranches:
        _paintPaperBranches(canvas, size);
      case AtmosphereMotif.nightTrees:
        _paintNightTrees(canvas, size);
    }
    _paintGrain(canvas, size);
  }

  void _paintBase(Canvas canvas, Rect rect) {
    final Color top;
    if (palette.surface == RadioSurface.night) {
      top = Color.lerp(palette.base, palette.raised, 0.92)!;
    } else {
      top = Color.lerp(palette.base, RadioTokens.ivory, 0.42)!;
    }
    final Paint paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const <double>[0, 0.92],
        colors: <Color>[top, palette.base],
      ).createShader(rect);
    canvas.drawRect(rect, paint);
  }

  void _paintCityNight(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final RadioPalette p = palette;

    // A low, warm band where the city meets the sky.
    final Offset glowCenter = Offset(w * 0.66, h * 0.60);
    final double glowRadius = w * 0.86;
    canvas.drawCircle(
      glowCenter,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Color.lerp(p.base, p.signal, 0.26)!.withValues(alpha: 0.34),
            p.base.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: glowCenter, radius: glowRadius)),
    );

    final math.Random farRandom = math.Random(104);
    final Path farSkyline = Path();
    final double horizon = h * 0.76;
    double x = -14;
    while (x < w + 12) {
      final double bw = 10 + farRandom.nextDouble() * 28;
      final double bh = 20 + farRandom.nextDouble() * 58;
      farSkyline.addRect(Rect.fromLTWH(x, horizon - bh, bw, bh + 110));
      if (farRandom.nextDouble() < 0.25) {
        // A small roof water tank / parapet.
        farSkyline.addRect(
          Rect.fromLTWH(x + bw * 0.25, horizon - bh - 6, bw * 0.3, 6),
        );
      }
      x += bw + 1 + farRandom.nextDouble() * 4;
    }
    canvas.drawPath(
      farSkyline,
      Paint()..color = Color.lerp(p.base, p.raised, 0.92)!,
    );

    // Near skyline, darker and a little irregular.
    final math.Random nearRandom = math.Random(37);
    final Paint nearPaint = Paint()
      ..color = Color.lerp(p.base, Colors.black, 0.36)!;
    final Paint roofPaint = Paint()
      ..color = Color.lerp(p.base, Colors.black, 0.36)!
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.square;
    x = -24;
    while (x < w + 20) {
      final double bw = 26 + nearRandom.nextDouble() * 54;
      final double bh = h * (0.10 + nearRandom.nextDouble() * 0.16);
      final double top = h - bh;
      canvas.drawRect(Rect.fromLTWH(x, top, bw, bh + 4), nearPaint);

      if (nearRandom.nextDouble() < 0.55) {
        canvas.drawRect(
          Rect.fromLTWH(x + bw * 0.18, top - 5, bw * 0.42, 5),
          nearPaint,
        );
      }
      if (nearRandom.nextDouble() < 0.4) {
        final double ax = x + bw * (0.25 + nearRandom.nextDouble() * 0.5);
        canvas.drawLine(Offset(ax, top - 4), Offset(ax, top - 18), roofPaint);
        canvas.drawLine(
          Offset(ax - 4, top - 11),
          Offset(ax + 4, top - 11),
          roofPaint,
        );
      }

      // Sparse warm windows, never a grid of lamps.
      final int cols = math.max(1, (bw / 13).floor());
      final int rows = math.max(1, ((bh - 18) / 22).floor());
      for (int row = 0; row < rows; row++) {
        for (int col = 0; col < cols; col++) {
          final double roll = nearRandom.nextDouble();
          if (roll > 0.14) continue;
          final double wx = x + 7 + col * 13;
          final double wy = top + 13 + row * 22;
          if (wx + 3 > x + bw) continue;
          canvas.drawRect(
            Rect.fromLTWH(wx, wy, 2.4, 4.6),
            Paint()
              ..color = p.signal.withValues(
                alpha: 0.18 + nearRandom.nextDouble() * 0.26,
              ),
          );
        }
      }
      x += bw + 3 + nearRandom.nextDouble() * 10;
    }

    // Very faint low mist to soften the skyline edge.
    final Rect mist = Rect.fromLTWH(0, h * 0.66, w, h * 0.22);
    canvas.drawRect(
      mist,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            p.base.withValues(alpha: 0),
            p.base.withValues(alpha: 0.34),
            p.base.withValues(alpha: 0),
          ],
        ).createShader(mist),
    );
  }

  void _paintPaperLeaves(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final RadioPalette p = palette;

    // A soft shaft of window light from the upper right.
    canvas.save();
    canvas.translate(w * 0.73, h * 0.19);
    canvas.rotate(-0.44);
    final Rect light = Rect.fromCenter(
      center: Offset.zero,
      width: w * 0.82,
      height: h * 0.30,
    );
    canvas.drawRect(
      light,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            RadioTokens.ivory.withValues(alpha: 0.50),
            RadioTokens.ivory.withValues(alpha: 0),
          ],
        ).createShader(light),
    );
    final Paint bar = Paint()
      ..color = p.text.withValues(alpha: 0.035)
      ..strokeWidth = 3;
    canvas.drawLine(
      Offset(0, light.top - 30),
      Offset(0, light.bottom + 30),
      bar,
    );
    canvas.drawLine(Offset(light.left, 12), Offset(light.right, 12), bar);
    canvas.restore();

    // Leaf shadows with a soft, printed-edge blur.
    final Paint leafShadow = Paint()
      ..color = p.text.withValues(alpha: 0.065)
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 10);
    _drawLeaf(
      canvas,
      Offset(w * 0.99, h * 0.35),
      h * 0.21,
      w * 0.085,
      2.49,
      leafShadow,
    );
    _drawLeaf(
      canvas,
      Offset(w * 0.89, h * 0.43),
      h * 0.18,
      w * 0.07,
      2.08,
      leafShadow,
    );
    _drawLeaf(
      canvas,
      Offset(w * 1.01, h * 0.52),
      h * 0.16,
      w * 0.065,
      2.78,
      leafShadow,
    );
    _drawLeaf(
      canvas,
      Offset(w * 0.06, h * 0.92),
      h * 0.15,
      w * 0.058,
      -0.72,
      leafShadow..color = p.text.withValues(alpha: 0.045),
    );

    // A small branch line that anchors the shadow.
    final Paint twig = Paint()
      ..color = p.text.withValues(alpha: 0.045)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 2.5);
    final Path branch = Path()
      ..moveTo(w * 0.94, h * 0.18)
      ..cubicTo(w * 1.02, h * 0.30, w * 0.92, h * 0.43, w * 0.88, h * 0.50);
    canvas.drawPath(branch, twig);
  }

  void _paintPaperBranches(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final RadioPalette p = palette;

    // Lighter than request: the paper stays quiet, a pale shadow falls in
    // from the top left.
    final Paint wash = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.75, -0.72),
        radius: 1.2,
        colors: <Color>[
          RadioTokens.ivory.withValues(alpha: 0.42),
          RadioTokens.ivory.withValues(alpha: 0),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, wash);

    final math.Random rng = math.Random(23);
    final Paint twig = Paint()
      ..color = p.text.withValues(alpha: 0.055)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 1.2);
    Offset cursor = Offset(w * 0.06, -10);
    Offset cursor2 = cursor + Offset(w * 0.12, h * 0.12);
    final Path branch = Path()..moveTo(cursor.dx, cursor.dy);
    branch.cubicTo(w * 0.18, h * 0.16, w * 0.36, h * 0.09, w * 0.48, h * 0.20);
    branch.cubicTo(
      w * 0.34,
      h * 0.21,
      w * 0.20,
      h * 0.18,
      cursor2.dx,
      cursor2.dy,
    );
    canvas.drawPath(branch, twig);

    final Paint leafPaint = Paint()
      ..color = p.text.withValues(alpha: 0.052)
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 7);
    final List<Offset> origins = <Offset>[
      Offset(w * 0.28, h * 0.105),
      Offset(w * 0.38, h * 0.135),
      Offset(w * 0.44, h * 0.20),
      Offset(w * 0.16, h * 0.13),
      Offset(w * 0.09, h * 0.24),
      Offset(w * 0.55, h * 0.25),
    ];
    for (int i = 0; i < origins.length; i++) {
      final double length = h * (0.085 + rng.nextDouble() * 0.045);
      final double angle = 0.42 + rng.nextDouble() * 2.25;
      _drawLeaf(canvas, origins[i], length, length * 0.30, angle, leafPaint);
    }
  }

  void _paintWarmRoom(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final RadioPalette p = palette;

    // A tall arched window on the right, warm light pooling on the floor.
    final Rect windowRect = Rect.fromLTWH(
      w * 0.57,
      h * 0.075,
      w * 0.32,
      h * 0.47,
    );
    final RRect window = RRect.fromRectAndCorners(
      windowRect,
      topLeft: Radius.circular(w * 0.16),
      topRight: Radius.circular(w * 0.16),
    );

    final Offset windowCenter = Offset(w * 0.73, h * 0.30);
    final double glowRadius = w * 0.78;
    canvas.drawCircle(
      windowCenter,
      glowRadius,
      Paint()
        ..shader =
            RadialGradient(
              colors: <Color>[
                p.signal.withValues(alpha: 0.17),
                p.signal.withValues(alpha: 0),
              ],
            ).createShader(
              Rect.fromCircle(center: windowCenter, radius: glowRadius),
            ),
    );

    canvas.drawRRect(
      window,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color.lerp(p.base, p.signal, 0.34)!.withValues(alpha: 0.66),
            Color.lerp(p.base, p.signal, 0.16)!.withValues(alpha: 0.34),
          ],
        ).createShader(windowRect),
    );

    final Paint mullion = Paint()
      ..color = p.base.withValues(alpha: 0.72)
      ..strokeWidth = 1.6;
    canvas.drawLine(
      Offset(windowRect.center.dx, windowRect.top + 16),
      Offset(windowRect.center.dx, windowRect.bottom),
      mullion,
    );
    canvas.drawLine(
      Offset(windowRect.left, windowRect.top + windowRect.height * 0.52),
      Offset(windowRect.right, windowRect.top + windowRect.height * 0.52),
      mullion,
    );

    final Offset poolCenter = Offset(w * 0.72, h * 0.70);
    canvas.drawOval(
      Rect.fromCenter(center: poolCenter, width: w * 0.72, height: h * 0.17),
      Paint()
        ..shader =
            RadialGradient(
              colors: <Color>[
                p.signal.withValues(alpha: 0.15),
                p.signal.withValues(alpha: 0),
              ],
            ).createShader(
              Rect.fromCenter(
                center: poolCenter,
                width: w * 0.72,
                height: h * 0.17,
              ),
            ),
    );

    // A quiet table/lamp light in the lower left.
    final Offset lamp = Offset(w * 0.21, h * 0.69);
    final double lampRadius = w * 0.33;
    canvas.drawCircle(
      lamp,
      lampRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Color.lerp(p.base, p.signal, 0.42)!.withValues(alpha: 0.25),
            p.base.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: lamp, radius: lampRadius)),
    );
    canvas.drawLine(
      Offset(lamp.dx - w * 0.075, lamp.dy + h * 0.045),
      Offset(lamp.dx + w * 0.075, lamp.dy + h * 0.045),
      Paint()
        ..color = p.raised.withValues(alpha: 0.72)
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Dark foreground plane.
    final Rect floor = Rect.fromLTWH(0, h * 0.80, w, h * 0.20);
    canvas.drawRect(
      floor,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            p.base.withValues(alpha: 0),
            p.base.withValues(alpha: 0.55),
          ],
        ).createShader(floor),
    );
  }

  void _paintNightTrees(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final RadioPalette p = palette;

    final Offset moon = Offset(w * 0.84, h * 0.12);
    final double moonRadius = w * 0.52;
    canvas.drawCircle(
      moon,
      moonRadius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Color.lerp(p.base, p.text, 0.16)!.withValues(alpha: 0.20),
            p.base.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: moon, radius: moonRadius)),
    );

    // Branching silhouettes grown deterministically from the lower left.
    final math.Random rng = math.Random(71);
    final Paint branchPaint = Paint()
      ..color = Color.lerp(p.base, Colors.black, 0.42)!
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    _growBranch(
      canvas,
      Offset(w * 0.04, h * 0.96),
      -math.pi * 0.46,
      h * 0.27,
      w * 0.032,
      4,
      rng,
      branchPaint,
    );

    // A second, softer mass at the top right.
    final Paint leaf = Paint()
      ..color = Color.lerp(p.base, p.text, 0.055)!
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 11);
    for (int i = 0; i < 7; i++) {
      final double lx = w * (0.45 + rng.nextDouble() * 0.55);
      final double ly = h * (0.03 + rng.nextDouble() * 0.25);
      _drawLeaf(
        canvas,
        Offset(lx, ly),
        h * (0.09 + rng.nextDouble() * 0.06),
        w * 0.035,
        0.7 + rng.nextDouble() * 2.1,
        leaf,
      );
    }
  }

  void _growBranch(
    Canvas canvas,
    Offset start,
    double angle,
    double length,
    double width,
    int depth,
    math.Random rng,
    Paint paint,
  ) {
    if (depth <= 0 || length < 5) return;
    final double bend = (rng.nextDouble() - 0.5) * 0.36;
    final Offset end =
        start + Offset(math.cos(angle + bend), math.sin(angle + bend)) * length;
    final Offset control =
        start +
        Offset(math.cos(angle), math.sin(angle)) * length * 0.55 +
        Offset(-math.sin(angle), math.cos(angle)) * length * 0.08;

    final Path path = Path()
      ..moveTo(start.dx, start.dy)
      ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    canvas.drawPath(path, paint..strokeWidth = math.max(0.8, width));

    final double leftAngle = angle - 0.32 - rng.nextDouble() * 0.22;
    final double rightAngle = angle + 0.26 + rng.nextDouble() * 0.28;
    _growBranch(
      canvas,
      end,
      leftAngle,
      length * 0.70,
      width * 0.6,
      depth - 1,
      rng,
      paint,
    );
    _growBranch(
      canvas,
      end,
      rightAngle,
      length * 0.64,
      width * 0.58,
      depth - 1,
      rng,
      paint,
    );
    if (depth <= 2) {
      // A few small leaf strokes at the twig ends.
      final Paint leafStroke = Paint()
        ..color = paint.color.withValues(alpha: paint.color.a * 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 2; i++) {
        final Offset tip =
            end +
            Offset(
                  math.cos(angle + (i == 0 ? -0.5 : 0.5)),
                  math.sin(angle + (i == 0 ? -0.5 : 0.5)),
                ) *
                (length * 0.33);
        canvas.drawLine(end, tip, leafStroke);
      }
    }
  }

  void _drawLeaf(
    Canvas canvas,
    Offset base,
    double length,
    double halfWidth,
    double angle,
    Paint paint,
  ) {
    canvas.save();
    canvas.translate(base.dx, base.dy);
    canvas.rotate(angle);
    final Path leaf = Path()
      ..moveTo(0, 0)
      ..cubicTo(length * 0.24, -halfWidth, length * 0.70, -halfWidth, length, 0)
      ..cubicTo(length * 0.70, halfWidth, length * 0.24, halfWidth, 0, 0)
      ..close();
    canvas.drawPath(leaf, paint);
    canvas.restore();
  }

  void _paintGrain(Canvas canvas, Size size) {
    final math.Random rng = math.Random(9);
    final int count = (size.width * size.height / 6200).round().clamp(24, 180);
    final List<Offset> points = <Offset>[
      for (int i = 0; i < count; i++)
        Offset(rng.nextDouble() * size.width, rng.nextDouble() * size.height),
    ];
    final Paint grain = Paint()
      ..color = palette.text.withValues(
        alpha: palette.surface == RadioSurface.night ? 0.034 : 0.026,
      )
      ..strokeWidth = 1;
    canvas.drawPoints(ui.PointMode.points, points, grain);
  }

  @override
  bool shouldRepaint(covariant _AtmospherePainter oldDelegate) =>
      oldDelegate.motif != motif || oldDelegate.palette != palette;
}
