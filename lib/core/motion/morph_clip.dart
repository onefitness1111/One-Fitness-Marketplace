import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "morph_origin.dart";

/// Paints [child] inside a rectangle that moves from [origin] to the full
/// parent as [t] goes from 0 to 1.
///
/// The page is laid out at full size the whole time and clipped, which is
/// the container-transform look: the destination grows out of the card.
/// [t] is expected to already be eased.
class MorphingClip extends StatelessWidget {
  const MorphingClip({
    super.key,
    required this.t,
    required this.origin,
    required this.child,
    this.background,
  });

  final double t;
  final MorphOrigin origin;
  final Widget child;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final bg = background ?? AppColors.bg;
    final progress = t.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.hasBoundedWidth && constraints.hasBoundedHeight
            ? Size(constraints.maxWidth, constraints.maxHeight)
            : MediaQuery.sizeOf(context);
        final full = Offset.zero & size;
        final from = origin.toLocal(context);
        final rect = Rect.lerp(from, full, progress)!;
        final radius = BorderRadius.lerp(origin.radius, BorderRadius.zero, progress)!;
        // The child stays in this same slot at every t, including when the
        // morph finishes. Swapping wrappers would rebuild a workout logger
        // and drop the sets just entered.
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: AbsorbPointer(
                absorbing: progress < 0.999,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.28 * progress),
                ),
              ),
            ),
            Positioned(
              left: rect.left,
              top: rect.top,
              width: rect.width.clamp(0.0, size.width),
              height: rect.height.clamp(0.0, size.height),
              child: ClipRRect(
                borderRadius: radius,
                child: ColoredBox(
                  color: bg,
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: size.width,
                    maxWidth: size.width,
                    minHeight: size.height,
                    maxHeight: size.height,
                    child: child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
