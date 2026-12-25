import "package:flutter/animation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/motion/elastic_glide.dart";
import "package:onefitness/core/motion/motion.dart";

void _expectMsInRange(Duration duration, int minMs, int maxMs) {
  expect(
    duration.inMilliseconds,
    inInclusiveRange(minMs, maxMs),
    reason: "${duration.inMilliseconds}ms should sit in $minMs–${maxMs}ms",
  );
}

void _expectNoOvershoot(Curve curve) {
  expect(curve.transform(0), 0);
  expect(curve.transform(1), 1);
  for (var i = 0; i <= 200; i++) {
    final t = i / 200;
    final value = curve.transform(t);
    expect(
      value,
      inInclusiveRange(0.0, 1.0),
      reason: "curve value $value at t=$t overshoots the 0–1 rest band",
    );
  }
}

void main() {
  test("transition, toggle, and morph tokens sit in the 300–500ms band", () {
    for (final duration in [
      motionEnter,
      motionExpand,
      motionMorph,
      motionMenu,
      motionPillGlide,
      motionButtonMorph,
      motionSkeletonHandoff,
      motionLuxury,
      motionLuxuryFast,
      motionAthletic,
      motionRoll,
      motionProgressFill,
      motionCrisp,
      motionFluidButton,
      motionSwipeSnap,
    ]) {
      _expectMsInRange(duration, 300, 500);
    }
  });

  test("pill and tab glides sit near 340–380ms", () {
    _expectMsInRange(motionPillGlide, 340, 380);
    _expectMsInRange(motionSwipeSnap, 340, 380);
  });

  test("button morphs and card state changes sit near 350–420ms", () {
    _expectMsInRange(motionButtonMorph, 350, 420);
    _expectMsInRange(motionFluidButton, 350, 420);
    _expectMsInRange(motionLuxury, 350, 420);
    _expectMsInRange(motionSkeletonHandoff, 350, 420);
  });

  test("screen, sheet, drawer, and menu transitions sit near 400–480ms", () {
    _expectMsInRange(motionEnter, 400, 480);
    _expectMsInRange(motionExpand, 400, 480);
    _expectMsInRange(motionMorph, 400, 480);
    _expectMsInRange(motionMenu, 400, 480);
    _expectMsInRange(motionCrisp, 400, 480);
  });

  test("rolling numbers and progress fills sit near 420–500ms", () {
    _expectMsInRange(motionRoll, 420, 500);
    _expectMsInRange(motionProgressFill, 420, 500);
    _expectMsInRange(motionAthletic, 420, 500);
  });

  test("tactile press stays immediate and release stays calm", () {
    _expectMsInRange(motionTactilePress, 120, 160);
    _expectMsInRange(motionPress, 120, 160);
    _expectMsInRange(motionTactileRelease, 260, 320);
    _expectMsInRange(motionDragSettle, 260, 320);
  });

  test("shared easing curves never overshoot 1.0", () {
    _expectNoOvershoot(motionLuxuryCurve);
    _expectNoOvershoot(motionAthleticCurve);
    _expectNoOvershoot(motionCrispCurve);
    _expectNoOvershoot(Curves.easeOutCubic);
    _expectNoOvershoot(Curves.easeOutQuart);
  });

  test("pill glide progress stays inside 0–1 with no bounce", () {
    for (var i = 0; i <= 100; i++) {
      final t = i / 100;
      expect(ElasticGlide.leadProgress(t), inInclusiveRange(0.0, 1.0));
      expect(ElasticGlide.trailProgress(t), inInclusiveRange(0.0, 1.0));
    }
    expect(ElasticGlide.leadProgress(1), 1);
    expect(ElasticGlide.trailProgress(1), 1);
  });
}
