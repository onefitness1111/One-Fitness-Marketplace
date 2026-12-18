import "package:flutter/material.dart";

import "motion.dart";

/// Tells the open drawer to grow from its top-left corner — the corner the
/// hamburger sits on — and to settle back toward that corner when it closes.
class DrawerMotion {
  DrawerMotion._();

  static final List<void Function(bool opening)> _listeners = [];

  static void add(void Function(bool opening) listener) =>
      _listeners.add(listener);

  static void remove(void Function(bool opening) listener) =>
      _listeners.remove(listener);

  static void opening() => _notify(true);

  static void closing() => _notify(false);

  static void _notify(bool opening) {
    for (final listener in List<void Function(bool)>.of(_listeners)) {
      listener(opening);
    }
  }
}

/// Scales the drawer's contents from the top-left while the scaffold slides
/// it in from that same edge, then back down on close.
///
/// The scaffold drawer stays the real [Drawer], so edge-swipe and the
/// existing menu tests keep working. At rest the scale is 1.
class DrawerFromButton extends StatefulWidget {
  const DrawerFromButton({super.key, required this.child});

  final Widget child;

  @override
  State<DrawerFromButton> createState() => _DrawerFromButtonState();
}

class _DrawerFromButtonState extends State<DrawerFromButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: motionMenu,
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    DrawerMotion.add(_onSignal);
  }

  void _onSignal(bool opening) {
    if (!mounted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      return;
    }
    if (opening) {
      _controller.forward(from: 0);
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    DrawerMotion.remove(_onSignal);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        return Transform.scale(
          alignment: Alignment.topLeft,
          scale: 0.9 + 0.1 * t,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
