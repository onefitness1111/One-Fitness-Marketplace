import "dart:async";

import "package:flutter/material.dart";

import "motion.dart";

/// Fade + 12–16px slide-up for detail content and section blocks.
///
/// Instant when [reduceMotionOf] is true. The child is hit-testable on the
/// first frame, so a tap never waits for the motion.
class CrispEntrance extends StatefulWidget {
  const CrispEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = motionCrispReveal,
  });

  final Widget child;
  final int index;
  final double offset;

  @override
  State<CrispEntrance> createState() => _CrispEntranceState();
}

class _CrispEntranceState extends State<CrispEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  Timer? _wait;
  bool _started = false;

  Duration get _delay {
    final ms = (widget.index * motionCrispStagger.inMilliseconds)
        .clamp(0, motionCrispStaggerCap.inMilliseconds);
    return Duration(milliseconds: ms);
  }

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: motionCrisp);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (reduceMotionOf(context)) {
      _c?.value = 1;
      return;
    }
    final delay = _delay;
    if (delay == Duration.zero) {
      _c?.forward();
      return;
    }
    _wait = Timer(delay, () {
      if (!mounted) return;
      _c?.forward();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _wait = null;
    final c = _c;
    _c = null;
    if (c != null) {
      c.stop();
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotionOf(context)) return widget.child;
    final c = _c;
    if (c == null) return widget.child;
    final t = CurvedAnimation(parent: c, curve: motionCrispCurve);
    return AnimatedBuilder(
      animation: t,
      builder: (context, child) {
        return Opacity(
          opacity: t.value,
          child: Transform.translate(
            offset: Offset(0, (1 - t.value) * widget.offset),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Staggers [children] with [CrispEntrance]. The delay is capped so a long
/// list finishes revealing quickly.
class CrispEntranceList extends StatelessWidget {
  const CrispEntranceList({
    super.key,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        for (var i = 0; i < children.length; i++)
          CrispEntrance(index: i, child: children[i]),
      ],
    );
  }
}
