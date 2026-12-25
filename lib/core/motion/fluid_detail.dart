import "package:flutter/material.dart";

import "morph_detail.dart";
import "morph_origin.dart";
import "motion.dart";

/// Card-to-detail expansion using the crisp ~440ms curve.
///
/// Same contract as [MorphDetailSwitch]: the list stays mounted, reduced
/// motion shows the detail immediately, and closing shrinks back into the
/// captured rectangle.
class FluidDetailSwitch extends StatelessWidget {
  const FluidDetailSwitch({
    super.key,
    required this.child,
    this.detail,
    this.origin,
    this.background,
    this.token,
  });

  final Widget child;
  final Widget? detail;
  final MorphOrigin? origin;
  final Color? background;
  final Object? token;

  @override
  Widget build(BuildContext context) {
    return MorphDetailSwitch(
      origin: origin,
      detail: detail,
      background: background,
      token: token,
      duration: motionCrisp,
      curve: motionCrispCurve,
      child: child,
    );
  }
}
