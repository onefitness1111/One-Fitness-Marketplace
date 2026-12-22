import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "morph_clip.dart";
import "morph_origin.dart";
import "motion.dart";

/// Pushes [builder] so it grows out of [context]'s rectangle.
///
/// A missing, off-screen, or reduced-motion source fades instead. The route
/// stays on the navigator, so Android back and a left-edge drag both pop it.
Future<T?> pushMorph<T>(
  BuildContext context,
  WidgetBuilder builder, {
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  Color? background,
  Duration? duration,
  Curve? curve,
}) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  final origin = reduce ? null : MorphOrigin.capture(context, radius: radius);
  return Navigator.of(context).push<T>(
    MorphPageRoute<T>(
      builder: builder,
      origin: origin,
      background: background ?? AppColors.bg,
      reducedMotion: reduce,
      duration: duration,
      curve: curve,
    ),
  );
}

/// Edge-drag hooks implemented by [MorphPageRoute] so the gesture widget
/// does not touch [TransitionRoute.controller] itself.
abstract class MorphDragRoute {
  bool get canEdgeDrag;
  void dragBy(double delta, double width);
  void settleDrag(double velocity);
  void cancelDrag();
}

/// Full-screen route that expands from a captured rectangle.
///
/// [opaque] stays false so the screen underneath shows around the growing
/// card. The page itself is filled with [background], so the expansion never
/// flashes the default white canvas.
class MorphPageRoute<T> extends PageRoute<T> implements MorphDragRoute {
  MorphPageRoute({
    required this.builder,
    this.origin,
    required this.background,
    this.reducedMotion = false,
    this.duration,
    this.curve,
    super.settings,
  });

  final WidgetBuilder builder;
  final MorphOrigin? origin;
  final Color background;
  final bool reducedMotion;
  final Duration? duration;
  final Curve? curve;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => reducedMotion
      ? Duration.zero
      : origin == null
          ? const Duration(milliseconds: 120)
          : (duration ?? motionMorph);

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  @override
  bool get canEdgeDrag {
    final animation = controller;
    return isCurrent && animation != null && animation.value >= 0.99;
  }

  @override
  void dragBy(double delta, double width) {
    final animation = controller;
    if (animation == null || width <= 0) return;
    animation.value = (animation.value - delta / width).clamp(0.0, 1.0);
  }

  @override
  void settleDrag(double velocity) {
    final animation = controller;
    if (animation == null) return;
    if (animation.value < 0.75 || velocity > 700) {
      if (isCurrent) navigator?.pop();
    } else {
      animation.animateTo(
        1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void cancelDrag() {
    controller?.animateTo(
      1,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduce = reducedMotion || MediaQuery.disableAnimationsOf(context);
    final size = MediaQuery.sizeOf(context);
    final source = origin;
    final canMorph = !reduce && source != null && source.usableWithin(size);
    final motionCurve = curve ?? Curves.easeOutCubic;
    final curved = CurvedAnimation(
      parent: animation,
      curve: motionCurve,
      reverseCurve: motionCurve,
    );
    final page = ColoredBox(color: background, child: child);
    final Widget body;
    if (canMorph) {
      final from = source;
      body = AnimatedBuilder(
        animation: curved,
        builder: (context, child) => MorphingClip(
          t: curved.value,
          origin: from,
          background: background,
          child: child!,
        ),
        child: page,
      );
    } else {
      body = FadeTransition(opacity: curved, child: page);
    }
    return _EdgePop(child: body);
  }
}

/// Left-edge drag that drives this route backward, then pops or settles.
///
/// The shell's own back swipe sits under the route and does not see the
/// gesture. Android's system back still pops the route on its own.
class _EdgePop extends StatefulWidget {
  const _EdgePop({required this.child});

  final Widget child;

  @override
  State<_EdgePop> createState() => _EdgePopState();
}

class _EdgePopState extends State<_EdgePop> {
  bool _dragging = false;

  MorphDragRoute? _drag(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is MorphDragRoute ? route as MorphDragRoute : null;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 28,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) {
              _dragging = _drag(context)?.canEdgeDrag ?? false;
            },
            onHorizontalDragUpdate: (details) {
              if (!_dragging) return;
              _drag(
                context,
              )?.dragBy(details.delta.dx, MediaQuery.sizeOf(context).width);
            },
            onHorizontalDragEnd: (details) {
              if (!_dragging) return;
              _dragging = false;
              _drag(context)?.settleDrag(details.primaryVelocity ?? 0);
            },
            onHorizontalDragCancel: () {
              if (!_dragging) return;
              _dragging = false;
              _drag(context)?.cancelDrag();
            },
          ),
        ),
      ],
    );
  }
}
