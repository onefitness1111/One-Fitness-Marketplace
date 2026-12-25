import "package:flutter/material.dart";

import "morph_page_route.dart";
import "motion.dart";

/// Pushes [builder] so the page grows out of [context]'s rectangle with the
/// crisp ~440ms curve. Reduce Motion fades instead of expanding.
Future<T?> pushFluid<T>(
  BuildContext context,
  WidgetBuilder builder, {
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  Color? background,
}) {
  return pushMorph<T>(
    context,
    builder,
    radius: radius,
    background: background,
    duration: motionCrisp,
    curve: motionCrispCurve,
  );
}
