import 'package:flutter/material.dart';

import 'radio_theme.dart';
import 'radio_tokens.dart';

/// The single orange presence dot.
///
/// It breathes slowly (2.8s in / out) and becomes a static dot when
/// [animate] is false or when the platform requests reduced motion
/// ([MediaQueryData.disableAnimations]).
///
/// The dot is decorative by default (excluded from semantics). When it stands
/// alone, pass [semanticLabel] so the state is still exposed — the design
/// language also asks for a nearby text shape whenever the dot signals state.
class SignalDot extends StatefulWidget {
  const SignalDot({
    super.key,
    this.size = 7,
    this.color,
    this.animate = true,
    this.semanticLabel,
  });

  final double size;
  final Color? color;
  final bool animate;
  final String? semanticLabel;

  @override
  State<SignalDot> createState() => _SignalDotState();
}

class _SignalDotState extends State<SignalDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: RadioMotion.signalPulse,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant SignalDot oldWidget) {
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

  Widget _dot(Color color) {
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color dotColor = widget.color ?? context.radioPalette.signal;
    final Widget staticDot = SizedBox.square(
      dimension: widget.size,
      child: _dot(dotColor),
    );

    final Widget content = _animating
        ? AnimatedBuilder(
            animation: _controller,
            builder: (BuildContext context, Widget? child) {
              final double t = Curves.easeInOut.transform(_controller.value);
              return Opacity(
                opacity: 0.62 + 0.38 * t,
                child: Transform.scale(scale: 0.82 + 0.18 * t, child: child),
              );
            },
            child: staticDot,
          )
        : staticDot;

    if (widget.semanticLabel != null) {
      return Semantics(
        label: widget.semanticLabel,
        child: ExcludeSemantics(child: content),
      );
    }
    return ExcludeSemantics(child: content);
  }
}
