import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

/// Shared timing. Effects stay short so the app never feels like it is waiting.
const motionPress = Duration(milliseconds: 150);
const motionEnter = Duration(milliseconds: 220);
const motionExpand = Duration(milliseconds: 280);

/// Card-to-page expansion and the matching shrink. Inside the 220–280ms band.
const motionMorph = Duration(milliseconds: 260);

/// Menus and popovers growing out of the control that opened them.
const motionMenu = Duration(milliseconds: 240);

/// Tap-pill glide: leading edge races ahead, trailing edge catches up, then
/// a short spring settle. Long enough to read as elastic, short enough to
/// stay native.
const motionPillGlide = Duration(milliseconds: 360);

/// Pill button shrinking into a progress track. Inside the 200–300ms band.
const motionButtonMorph = Duration(milliseconds: 260);

/// Skeleton blocks crossfading into the loaded program card.
const motionSkeletonHandoff = Duration(milliseconds: 360);

/// How long a program build is expected to take. Progress eases toward 92%
/// across this window, then finishes when the backend returns.
const programBuildExpected = Duration(minutes: 2);

/// Crisp luxury baseline — Apple Fitness+ ease, zero bounce.
const motionLuxuryCurve = Cubic(0.22, 1.0, 0.36, 1.0);
const motionLuxury = Duration(milliseconds: 320);
const motionLuxuryFast = Duration(milliseconds: 220);

/// Snappy athletic punch for workout and fast-tracking moments.
const motionAthleticCurve = Cubic(0.2, 0.9, 0.25, 1.0);
const motionAthletic = Duration(milliseconds: 160);

/// Press feedback. Buttons compress a little more than cards.
const motionTactilePress = Duration(milliseconds: 110);
const motionPressScaleButton = 0.95;
const motionPressScaleCard = 0.97;

/// PR 2 fluid card and screen transitions. Same Apple Fitness+ cubic as
/// [motionLuxuryCurve], ~320ms, zero bounce.
const motionCrispCurve = motionLuxuryCurve;
const motionCrisp = motionLuxury;

/// Detail-screen content glide. Inside the 12–16px band.
const motionCrispReveal = 14.0;

/// Stagger between revealed blocks. Capped so a long page never feels slow.
const motionCrispStagger = Duration(milliseconds: 36);
const motionCrispStaggerCap = Duration(milliseconds: 144);

/// Pill button morphing into a compact loading / success state.
const motionFluidButton = Duration(milliseconds: 280);

/// How long a success check stays visible before the control settles.
const motionFluidSuccessHold = Duration(milliseconds: 720);

/// Swipe thumb gliding home after a short drag. Crisp ease-out, zero bounce.
const motionSwipeSnap = Duration(milliseconds: 240);

/// Fraction of the track the thumb must cross before a release confirms.
const swipeConfirmThreshold = 0.82;

bool reduceMotionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

/// Reduce Motion or a screen reader. Instant transitions, and swipe
/// sliders expose a tap-to-confirm fallback so nobody is blocked.
bool reduceMotionOrAccessibleOf(BuildContext context) =>
    reduceMotionOf(context) || MediaQuery.accessibleNavigationOf(context);

/// Instant when Reduce Motion is on; otherwise [duration].
Duration motionDurationOf(BuildContext context, Duration duration) =>
    reduceMotionOf(context) ? Duration.zero : duration;

bool _hapticsAllowed(BuildContext? context) {
  if (context == null) return true;
  if (!context.mounted) return false;
  return !reduceMotionOf(context);
}

void _runHaptic(Future<void> Function() haptic) {
  try {
    haptic();
  } catch (_) {
    // Tests and platforms without a haptic engine should stay silent.
  }
}

/// Light selection tick. No-ops under Reduce Motion and in tests that
/// have no haptic engine.
void motionHapticSelection([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.selectionClick);
}

/// Light impact. No-ops under Reduce Motion and in tests that have no
/// haptic engine.
void motionHapticLight([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.lightImpact);
}

/// Medium impact for a pickup or a drop. No-ops under Reduce Motion.
void motionHapticMedium([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.mediumImpact);
}

/// Success confirmation. No-ops under Reduce Motion and in tests that
/// have no haptic engine.
void motionHapticSuccess([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.lightImpact);
}
