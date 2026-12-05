import "dart:math" as math;

import "package:flutter/material.dart";

/// The only colors on the timer that are not black, gray, or white.
/// They are used on the progress bar, and the screen itself turns red
/// for the last second of an interval.
const intervalBarGreen = Color(0xFF00E05A);
const intervalBarYellow = Color(0xFFFFD400);
const intervalBarRed = Color(0xFFFF2D2D);

/// How many dashes the bar is split into. The look stays put; the fill
/// moves with the interval.
const intervalBarSegments = 10;

enum IntervalCueKind { green, yellow, flashYellow, flashRed, screenRed }

/// Color of the progress bar for one moment in a work round or a rest.
class IntervalCue {
  const IntervalCue({required this.kind, required this.barColor, required this.screenRed});

  final IntervalCueKind kind;
  final Color barColor;

  /// The whole screen turns red. Only for the last second.
  final bool screenRed;

  static const green = IntervalCue(kind: IntervalCueKind.green, barColor: intervalBarGreen, screenRed: false);
  static const yellow = IntervalCue(kind: IntervalCueKind.yellow, barColor: intervalBarYellow, screenRed: false);
  static const flashYellow = IntervalCue(kind: IntervalCueKind.flashYellow, barColor: intervalBarYellow, screenRed: false);
  static const flashRed = IntervalCue(kind: IntervalCueKind.flashRed, barColor: intervalBarRed, screenRed: false);
  static const screen = IntervalCue(kind: IntervalCueKind.screenRed, barColor: intervalBarRed, screenRed: true);
}

/// Bar color from the time still left in the interval.
///
/// 15% means 15% of the interval is still remaining, not 15% elapsed.
///
/// A long interval is green, then yellow once 15% remains, then the bar
/// flashes red and yellow every second for the last 15 seconds, and the
/// screen goes red for the last second.
///
/// Under about 100 seconds, 15 seconds left arrives while more than 15%
/// is still remaining. The flash is the urgent cue, so it starts at 15
/// seconds and the solid yellow band is skipped. The flash also never
/// covers more than half the interval, so a short round is not flashing
/// from the opening second.
IntervalCue intervalCue({required int totalMs, required int remainingMs}) {
  if (totalMs <= 0) return IntervalCue.screen;
  final left = remainingMs < 0 ? 0 : math.min(remainingMs, totalMs);
  if (left <= 1000) return IntervalCue.screen;
  if (left <= _flashWindowMs(totalMs)) {
    final red = (left ~/ 1000) % 2 == 0;
    return red ? IntervalCue.flashRed : IntervalCue.flashYellow;
  }
  final yellowAt = (totalMs * 0.15).round();
  if (left <= yellowAt) return IntervalCue.yellow;
  return IntervalCue.green;
}

/// Last 15 seconds, but never more than half of a short interval.
int _flashWindowMs(int totalMs) {
  final half = totalMs ~/ 2;
  if (half < 15000) return half;
  return 15000;
}

/// 0 at the start of the interval, 1 when it is over.
double intervalProgress({required int totalMs, required int remainingMs}) {
  if (totalMs <= 0) return 1;
  final left = remainingMs < 0 ? 0 : math.min(remainingMs, totalMs);
  return (1 - left / totalMs).clamp(0.0, 1.0);
}

/// How many dashes are lit for [progress] in a bar of [segments].
int filledIntervalSegments(double progress, {int segments = intervalBarSegments}) {
  if (segments < 1) return 0;
  if (progress <= 0) return 0;
  if (progress >= 1) return segments;
  return (progress * segments).ceil().clamp(1, segments);
}
