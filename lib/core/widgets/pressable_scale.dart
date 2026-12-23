import "package:flutter/material.dart";

import "../motion/motion.dart";
import "../motion/tactile_press.dart";

/// Wraps [child] with a subtle scale-down-on-press effect. Uses a [Listener]
/// rather than a [GestureDetector] so it never competes in the gesture arena
/// — whatever tap handling [child] already does (InkWell, ElevatedButton,
/// AppCard's own GestureDetector, ...) keeps working exactly as before; this
/// widget only ever observes pointer events, it never claims them.
class PressableScale extends StatelessWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.scale = motionPressScaleCard,
  });

  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return TactilePress(
      scale: scale,
      confirmPulse: true,
      haptic: true,
      child: child,
    );
  }
}
