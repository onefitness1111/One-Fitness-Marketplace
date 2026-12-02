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
    required this.background,
    required this.opacity,
  });

  final double scaleX;
  final double scaleY;
  final double rotation;
  final Color color;
  final Color background;
  final double opacity;
}

double _mix(double a, double b, double t) => a + (b - a) * t.clamp(0.0, 1.0);

/// Pop, overshoot, wobble, hold white, then a gray flash and squash.
/// Black, gray, and white only. The same curve is used for 5, 4, 3, 2, and ONE.
CountdownPose countdownPoseAt(double t) {
  final u = t.clamp(0.0, 1.0);
  if (u < 0.18) {
    final p = Curves.easeOut.transform((u / 0.18).clamp(0.0, 1.0));
    final colorT = (u / 0.20).clamp(0.0, 1.0);
    return CountdownPose(
      scaleX: _mix(0.60, 1.15, p),
      scaleY: _mix(0.60, 1.15, p),
      rotation: _mix(-0.10, 0.07, p),
      color: Color.lerp(countdownLightGray, countdownOneText, colorT)!,
      background: Color.lerp(countdownDarkGray, countdownBackdrop, colorT)!,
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
      background: countdownBackdrop,
      opacity: 1,
    );
  }
  if (u < 0.82) {
    return const CountdownPose(
      scaleX: 1,
      scaleY: 1,
      rotation: 0,
      color: countdownOneText,
      background: countdownBackdrop,
      opacity: 1,
    );
  }
  final p = Curves.easeIn.transform(((u - 0.82) / 0.18).clamp(0.0, 1.0));
  return CountdownPose(
    scaleX: _mix(1, 1.22, p),
    scaleY: _mix(1, 0.08, p),
    rotation: _mix(0, -0.08, p),
    color: Color.lerp(countdownOneText, countdownLightGray, p)!,
    background: Color.lerp(countdownBackdrop, countdownDarkGray, p)!,
    opacity: (1 - p).clamp(0.0, 1.0),
  );
}

/// Settled size is a quarter of the full-bleed numeral. The pop still
/// runs from 0.6 to 1.15 of this smaller size.
const countdownNumeralScale = 0.25;

/// The big countdown numeral. Restarts on each new label so the pop lines
/// up with the beep. A frozen frame shows the settled white pose.
class CountdownPop extends StatefulWidget {
  const CountdownPop({
    super.key,
    required this.label,
    this.paused = false,
    this.frozen = false,
    this.previewT,
    this.onBackdrop,
  });

  final String label;
  final bool paused;
  final bool frozen;

  /// The screen behind the numeral, so it can pulse black to dark gray
  /// with the same beat. Not used once the round colors take over.
  final ValueChanged<Color>? onBackdrop;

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

  bool _backdropQueued = false;

  void _emitBackdrop() {
    final tell = widget.onBackdrop;
    if (tell == null || _backdropQueued) return;
    _backdropQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _backdropQueued = false;
      if (!mounted) return;
      tell(countdownPoseAt(_still ? (widget.previewT ?? 0.55) : _beat.value).background);
    });
  }

  @override
  void initState() {
    super.initState();
    _beat.addListener(_emitBackdrop);
    if (_still) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _emitBackdrop());
      return;
    }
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
          ..scaleByDouble(pose.scaleX * countdownNumeralScale, pose.scaleY * countdownNumeralScale, 1, 1),
        child: FittedBox(
          fit: BoxFit.contain,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: "BebasNeue",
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
