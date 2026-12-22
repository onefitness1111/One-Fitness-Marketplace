import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "morph_origin.dart";
import "morph_page_route.dart";
import "motion.dart";
import "sheet_chrome.dart";

/// A bottom sheet that grows out of the widget that opened it.
///
/// The sheet still sits on the navigator, so the system back button and a
/// left-edge drag dismiss it. Reduced motion, or a source that is off
/// screen, fades the sheet in instead.
///
/// Height follows the child, capped so a tall form can still scroll. Compact
/// pickers such as "Add a client" stay short instead of stretching to a
/// fixed fraction of the screen. Every sheet stays below the status bar and
/// shows a drag handle plus a close button unless [dismissible] is false.
Future<T?> showMorphSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  Color? background,
  Duration? duration,
  Curve? curve,
  bool dismissible = true,
}) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  final origin = reduce ? null : MorphOrigin.capture(context, radius: radius);
  return Navigator.of(context).push<T>(_MorphSheetRoute<T>(
    builder: builder,
    origin: origin,
    background: background ?? AppColors.card,
    reducedMotion: reduce,
    duration: duration,
    curve: curve,
    dismissible: dismissible,
  ));
}

class _MorphSheetRoute<T> extends PopupRoute<T> implements MorphDragRoute {
  _MorphSheetRoute({
    required this.builder,
    required this.origin,
    required this.background,
    required this.reducedMotion,
    required this.dismissible,
    this.duration,
    this.curve,
  });

  final WidgetBuilder builder;
  final MorphOrigin? origin;
  final Color background;
  final bool reducedMotion;
  final bool dismissible;
  final Duration? duration;
  final Curve? curve;

  @override
  Duration get transitionDuration => reducedMotion
      ? Duration.zero
      : origin == null
          ? const Duration(milliseconds: 120)
          : (duration ?? motionMorph);

  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  bool get barrierDismissible => dismissible;

  @override
  Color get barrierColor => const Color(0x52000000);

  @override
  String get barrierLabel => "Dismiss";

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return _MorphSheetHost(
      animation: animation,
      origin: origin,
      background: background,
      reducedMotion: reducedMotion,
      curve: curve,
      dismissible: dismissible,
      onClose: () {
        if (isCurrent) navigator?.pop();
      },
      onEdgeDragEnd: (velocity) {
        if (dismissible && velocity > 500 && isCurrent) navigator?.pop();
      },
      child: builder(context),
    );
  }

  @override
  bool get canEdgeDrag {
    final animation = controller;
    return dismissible && isCurrent && animation != null && animation.value >= 0.99;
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
}

/// Lays the sheet out at the bottom, sized to its child, and morphs that
/// rectangle out of the tap origin.
class _MorphSheetHost extends StatefulWidget {
  const _MorphSheetHost({
    required this.animation,
    required this.origin,
    required this.background,
    required this.reducedMotion,
    required this.dismissible,
    required this.onClose,
    this.curve,
    required this.onEdgeDragEnd,
    required this.child,
  });

  final Animation<double> animation;
  final MorphOrigin? origin;
  final Color background;
  final bool reducedMotion;
  final bool dismissible;
  final VoidCallback onClose;
  final Curve? curve;
  final ValueChanged<double> onEdgeDragEnd;
  final Widget child;

  @override
  State<_MorphSheetHost> createState() => _MorphSheetHostState();
}

class _MorphSheetHostState extends State<_MorphSheetHost> {
  final _sheetKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final framed = _sheetFrame(context, widget.child);
    final reduce = widget.reducedMotion || MediaQuery.disableAnimationsOf(context);
    final source = widget.origin;
    final motionCurve = widget.curve ?? Curves.easeOutCubic;
    final curved = CurvedAnimation(parent: widget.animation, curve: motionCurve, reverseCurve: motionCurve);

    if (reduce || source == null) {
      return FadeTransition(opacity: curved, child: framed);
    }

    return AnimatedBuilder(
      animation: curved,
      builder: (context, sheet) {
        final dest = _sheetRect(context);
        if (dest == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() {});
          });
          return Opacity(opacity: 0, child: sheet);
        }

        final t = curved.value;
        if (t >= 0.999) return sheet!;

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
                  widget.onEdgeDragEnd(details.primaryVelocity ?? 0);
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
                  color: widget.background,
                  child: OverflowBox(
                    alignment: Alignment.bottomCenter,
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
      child: framed,
    );
  }

  Rect? _sheetRect(BuildContext context) {
    final box = _sheetKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final host = context.findRenderObject();
    if (host is! RenderBox || !host.hasSize) return null;
    // Size the destination from the laid-out sheet, pinned to the bottom.
    // Measuring global position during the morph would chase the animation.
    final height = box.size.height;
    final width = host.size.width;
    return Rect.fromLTWH(0, host.size.height - height, width, height);
  }

  Widget _sheetFrame(BuildContext context, Widget child) {
    final size = MediaQuery.sizeOf(context);
    final maxHeight = sheetMaxHeight(context);
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: size.width, maxHeight: maxHeight),
        child: Material(
          key: _sheetKey,
          color: widget.background,
          surfaceTintColor: Colors.transparent,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          clipBehavior: Clip.antiAlias,
          child: SheetChrome(
            dismissible: widget.dismissible,
            onClose: widget.onClose,
            child: child,
          ),
        ),
      ),
    );
  }
}
