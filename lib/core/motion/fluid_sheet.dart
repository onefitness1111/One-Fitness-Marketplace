import "package:flutter/material.dart";

import "morph_sheet.dart";
import "motion.dart";

/// Bottom sheet that grows out of the widget that opened it, using the
/// crisp ~320ms curve. Reduce Motion fades the sheet in.
Future<T?> showFluidSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  BorderRadius radius = const BorderRadius.all(Radius.circular(12)),
  Color? background,
}) {
  return showMorphSheet<T>(
    context: context,
    builder: builder,
    radius: radius,
    background: background,
    duration: motionCrisp,
    curve: motionCrispCurve,
  );
}
