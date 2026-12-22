import "dart:math" as math;

import "package:flutter/animation.dart";

/// Shared "Tap pill glide" math.
///
/// The leading edge (the side facing travel) races toward the destination.
/// The trailing edge waits a beat, so the indicator stretches, then the
/// trailing edge catches up and a small spring bounce settles the width.
class ElasticGlide {
  ElasticGlide._();

  /// How far the leading edge has travelled at timeline [t] (0–1).
  static double leadProgress(double t) {
    final x = (t / 0.56).clamp(0.0, 1.0);
    return Curves.easeOutCubic.transform(x);
  }

  /// How far the trailing edge has travelled at timeline [t] (0–1).
  static double trailProgress(double t) {
    if (t <= 0.18) return 0;
    final x = ((t - 0.18) / 0.82).clamp(0.0, 1.0);
    return Curves.easeOutCubic.transform(x);
  }

  /// Subtle overshoot near the end, as a fraction of travel distance.
  static double settleBounce(double t) {
    if (t < 0.74) return 0;
    final s = ((t - 0.74) / 0.26).clamp(0.0, 1.0);
    return math.sin(s * math.pi) * (1 - s) * 0.04;
  }

  /// Interpolate a pill from one rect to another with stretch-and-glide.
  static ({double left, double width}) pillRect({
    required double t,
    required double fromLeft,
    required double fromWidth,
    required double toLeft,
    required double toWidth,
  }) {
    final clamped = t.clamp(0.0, 1.0);
    if (clamped <= 0) return (left: fromLeft, width: fromWidth);
    if (clamped >= 1) return (left: toLeft, width: toWidth);

    final fromRight = fromLeft + fromWidth;
    final toRight = toLeft + toWidth;
    final movingRight = toLeft + toWidth / 2 >= fromLeft + fromWidth / 2;
    final leadT = leadProgress(clamped);
    final trailT = trailProgress(clamped);
    final travel = math.max((toLeft - fromLeft).abs(), (toRight - fromRight).abs());
    final bounce = settleBounce(clamped) * travel;

    late double left;
    late double right;
    if (movingRight) {
      right = fromRight + (toRight - fromRight) * leadT + bounce;
      left = fromLeft + (toLeft - fromLeft) * trailT;
    } else {
      left = fromLeft + (toLeft - fromLeft) * leadT - bounce;
      right = fromRight + (toRight - fromRight) * trailT;
    }
    if (right < left + 1) {
      final mid = (left + right) / 2;
      left = mid - 0.5;
      right = mid + 0.5;
    }
    return (left: left, width: right - left);
  }

  /// How much of [segmentLeft, segmentLeft+segmentWidth] the pill covers, 0–1.
  static double coverage({
    required double pillLeft,
    required double pillWidth,
    required double segmentLeft,
    required double segmentWidth,
  }) {
    if (segmentWidth <= 0) return 0;
    final pillRight = pillLeft + pillWidth;
    final segmentRight = segmentLeft + segmentWidth;
    final overlap = math.min(pillRight, segmentRight) - math.max(pillLeft, segmentLeft);
    return (overlap / segmentWidth).clamp(0.0, 1.0);
  }
}
