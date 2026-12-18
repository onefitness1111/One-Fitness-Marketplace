import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "morph_origin.dart";
import "morph_page_route.dart";
import "motion.dart";

/// A bottom sheet that grows out of the widget that opened it.
///
/// The sheet still sits on the navigator, so the system back button and a
/// left-edge drag dismiss it. Reduced motion, or a source that is off
/// screen, fades the sheet in instead.
Future<T?> showMorphSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  Color? background,
}) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  final origin = reduce ? null : MorphOrigin.capture(context, radius: radius);
  return Navigator.of(context).push<T>(_MorphSheetRoute<T>(
    builder: builder,
    origin: origin,
    background: background ?? AppColors.card,
    reducedMotion: reduce,
  ));
}

class _MorphSheetRoute<T> extends PopupRoute<T> implements MorphDragRoute {
  _MorphSheetRoute({
    required this.builder,
    required this.origin,
    required this.background,
    required this.reducedMotion,
  });

  final WidgetBuilder builder;
  final MorphOrigin? origin;
  final Color background;
  final bool reducedMotion;

  @override
  Duration get transitionDuration => reducedMotion || origin == null ? const Duration(milliseconds: 120) : motionMorph;

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  bool get barrierDismissible => true;

  @override
  Color get barrierColor => const Color(0x52000000);

  @override
  String get barrierLabel => "Dismiss";

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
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
      animation.animateTo(1, duration: const Duration(milliseconds: 180), curve: Curves.easeOutCubic);
    }
  }

  @override
  void cancelDrag() {
    controller?.animateTo(1, duration: const Duration(milliseconds: 180), curve: Curves.easeOutCubic);
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeOutCubic);
    final reduce = reducedMotion || MediaQuery.disableAnimationsOf(context);
    final source = origin;
    if (reduce || source == null) {
      return FadeTransition(opacity: curved, child: _sheetFrame(child));
    }
    return AnimatedBuilder(
      animation: curved,
      builder: (context, sheet) {
        final size = MediaQuery.sizeOf(context);
        final t = curved.value;
        final dest = Rect.fromLTWH(0, size.height * 0.08, size.width, size.height * 0.92);
        final from = source.toLocal(context);
        final rect = Rect.lerp(from, dest, t)!;
        final radius = BorderRadius.lerp(
          source.radius,
          const BorderRadius.vertical(top: Radius.circular(16)),
          t,
        )!;
        return Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 28,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 500 && isCurrent) navigator?.pop();
                },
              ),
            ),
            Positioned(
              left: rect.left,
              top: rect.top,
              width: rect.width,
              height: rect.height,
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(
                  color: background,
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minWidth: dest.width,
                    maxWidth: dest.width,
                    minHeight: dest.height,
                    maxHeight: dest.height,
                    child: sheet,
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: _sheetFrame(child),
    );
  }

  Widget _sheetFrame(Widget child) {
    return Material(
      color: background,
      surfaceTintColor: Colors.transparent,
      child: child,
    );
  }
}
