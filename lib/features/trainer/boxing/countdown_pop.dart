import "dart:math" as math;

import "package:flutter/material.dart";

import "../../../core/boxing/boxing_timer_engine.dart";

/// One frame of the pre-round pop. [t] runs 0 to 1 across the one-second beat.
class CountdownPose {
  const CountdownPose({
    required this.scaleX,
    required this.scaleY,
    required this.rotation,
    required this.color,
    required this.opacity,
  });

  final double scaleX;
  final double scaleY;
  final double rotation;
  final Color color;
  final double opacity;
}

double _mix(double a, double b, double t) => a + (b - a) * t.clamp(0.0, 1.0);

/// Pop, overshoot, wobble, hold white, then a green squash before the next beat.
/// The same curve is used for 5, 4, 3, 2, and ONE.
CountdownPose countdownPoseAt(double t) {
  final u = t.clamp(0.0, 1.0);
  if (u < 0.18) {
    final p = Curves.easeOut.transform(u / 0.18);
    final colorT = (u / 0.20).clamp(0.0, 1.0);
    return CountdownPose(
      scaleX: _mix(0.60, 1.15, p),
      scaleY: _mix(0.60, 1.15, p),
      rotation: _mix(-0.10, 0.07, p),
      color: Color.lerp(countdownPopGreen, countdownOneText, colorT)!,
      opacity: 1,
    );
  }
  if (u < 0.46) {
    final p = (u - 0.18) / 0.28;
    final decay = 1 - p;
    final wobble = math.sin(p * math.pi * 3) * decay;
    final scale = 1 + 0.15 * decay + wobble * 0.07;
    return CountdownPose(
      scaleX: scale,
      scaleY: scale,
      rotation: wobble * 0.08,
      color: countdownOneText,
      opacity: 1,
    );
  }
  if (u < 0.82) {
    return const CountdownPose(
      scaleX: 1,
      scaleY: 1,
      rotation: 0,
      color: countdownOneText,
      opacity: 1,
    );
  }
  final p = Curves.easeIn.transform((u - 0.82) / 0.18);
  return CountdownPose(
    scaleX: _mix(1, 1.22, p),
    scaleY: _mix(1, 0.08, p),
    rotation: _mix(0, -0.08, p),
    color: countdownPopGreen,
    opacity: (1 - p).clamp(0.0, 1.0),
  );
}

/// The big countdown numeral. Restarts on each new label so the pop lines
/// up with the beep. A frozen frame shows the settled white pose.
class CountdownPop extends StatefulWidget {
  const CountdownPop({
    super.key,
    required this.label,
    this.paused = false,
    this.frozen = false,
    this.previewT,
  });

  final String label;
  final bool paused;
  final bool frozen;

  /// Paint this point on the beat instead of running the clock. For tests.
  final double? previewT;

  @override
  State<CountdownPop> createState() => _CountdownPopState();
}

class _CountdownPopState extends State<CountdownPop> with SingleTickerProviderStateMixin {
  late final AnimationController _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  bool get _still => widget.frozen || widget.previewT != null;

  @override
  void initState() {
    super.initState();
    if (_still) return;
    if (!widget.paused) _beat.forward();
  }

  @override
  void didUpdateWidget(CountdownPop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_still) return;
    if (oldWidget.label != widget.label) {
      _beat.forward(from: 0);
    }
    if (widget.paused && _beat.isAnimating) {
      _beat.stop();
    } else if (!widget.paused && !_beat.isAnimating && _beat.value < 1) {
      _beat.forward();
    }
  }

  @override
  void dispose() {
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_still) {
      return _Numeral(label: widget.label, pose: countdownPoseAt(widget.previewT ?? 0.55));
    }
    return AnimatedBuilder(
      animation: _beat,
      builder: (context, _) => _Numeral(label: widget.label, pose: countdownPoseAt(_beat.value)),
    );
  }
}

class _Numeral extends StatelessWidget {
  const _Numeral({required this.label, required this.pose});

  final String label;
  final CountdownPose pose;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: pose.opacity,
      child: Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()
          ..rotateZ(pose.rotation)
          ..scaleByDouble(pose.scaleX, pose.scaleY, 1, 1),
        child: FittedBox(
          fit: BoxFit.contain,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: "CountdownDisplay",
              color: pose.color,
              fontSize: 280,
              height: 0.85,
              letterSpacing: label == boxingCountdownOne ? -2 : 0,
            ),
          ),
        ),
      ),
    );
  }
}
