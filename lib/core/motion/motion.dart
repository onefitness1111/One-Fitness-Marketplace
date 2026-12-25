import "package:flutter/services.dart";
import "package:flutter/widgets.dart";

/// Shared timing. Effects stay unhurried so the eye can follow every glide.
const motionPress = Duration(milliseconds: 140);
const motionEnter = Duration(milliseconds: 420);
const motionExpand = Duration(milliseconds: 440);

/// Card-to-page expansion and the matching shrink.
const motionMorph = Duration(milliseconds: 440);

/// Menus and popovers growing out of the control that opened them.
const motionMenu = Duration(milliseconds: 440);

/// Tap-pill glide: leading edge races ahead, trailing edge catches up, then
/// a calm ease-out settle. Long enough to read as a glide, with no bounce.
const motionPillGlide = Duration(milliseconds: 360);

/// Pill button shrinking into a progress track.
const motionButtonMorph = Duration(milliseconds: 380);

/// Skeleton blocks crossfading into the loaded program card.
const motionSkeletonHandoff = Duration(milliseconds: 400);

/// How long a program build is expected to take. Progress eases toward 92%
/// across this window, then finishes when the backend returns.
const programBuildExpected = Duration(minutes: 2);

/// Crisp luxury baseline — Apple Fitness+ ease, zero bounce.
const motionLuxuryCurve = Cubic(0.22, 1.0, 0.36, 1.0);
const motionLuxury = Duration(milliseconds: 380);
const motionLuxuryFast = Duration(milliseconds: 360);

/// Workout / fast-tracking moments. Same calm ease-out as luxury.
const motionAthleticCurve = motionLuxuryCurve;
const motionAthletic = Duration(milliseconds: 420);

/// Rolling numbers. Smooth and unhurried.
const motionRoll = Duration(milliseconds: 460);

/// Progress fills easing to a precise rest.
const motionProgressFill = Duration(milliseconds: 460);

/// Loading-bar sweep. One calm pass across the track.
const motionLoadingSweep = Duration(milliseconds: 1600);

/// Press feedback. Buttons compress a little more than cards.
/// Press-in stays immediate; release is a gentler ease back to rest.
const motionTactilePress = Duration(milliseconds: 140);
const motionTactileRelease = Duration(milliseconds: 280);
const motionPressScaleButton = 0.95;
const motionPressScaleCard = 0.97;

/// Confirm pulse after a clean tap. Long enough to read, short enough
/// that a following navigation never waits on it.
const motionConfirmPulse = Duration(milliseconds: 280);

/// Light and selection ticks that land inside this window count as one
/// pulse, so a nested button's own tap haptic never doubles the confirm.
const motionHapticDebounce = Duration(milliseconds: 50);

/// PR 2 fluid card and screen transitions. Same Apple Fitness+ cubic as
/// [motionLuxuryCurve], ~440ms, zero bounce.
const motionCrispCurve = motionLuxuryCurve;
const motionCrisp = Duration(milliseconds: 440);

/// Detail-screen content glide. Inside the 12–16px band.
const motionCrispReveal = 14.0;

/// Stagger between revealed blocks. Capped so a long page never feels slow.
const motionCrispStagger = Duration(milliseconds: 48);
const motionCrispStaggerCap = Duration(milliseconds: 192);

/// Pill button morphing into a compact loading / success state.
const motionFluidButton = Duration(milliseconds: 380);

/// How long a success check stays visible before the control settles.
const motionFluidSuccessHold = Duration(milliseconds: 720);

/// Swipe thumb gliding home after a short drag. Crisp ease-out, zero bounce.
const motionSwipeSnap = Duration(milliseconds: 360);

/// Edge-drag settle back onto a fully open page or sheet.
const motionDragSettle = Duration(milliseconds: 280);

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

DateTime? _lastConfirmHapticAt;
int? _lastConfirmPulsePointer;
DateTime? _lastConfirmPulseAt;

bool _hapticsAllowed(BuildContext? context) {
  if (context == null) return true;
  return context.mounted;
}

void _runHaptic(Future<void> Function() haptic) {
  try {
    haptic();
  } catch (_) {
    // Tests and platforms without a haptic engine should stay silent.
  }
}

/// True when this light/selection tick should actually fire. Nested tap
/// handlers that also request a light pulse inside [motionHapticDebounce]
/// share the first tick.
bool _claimConfirmHaptic() {
  final now = DateTime.now();
  final last = _lastConfirmHapticAt;
  if (last != null && now.difference(last) < motionHapticDebounce) {
    return false;
  }
  _lastConfirmHapticAt = now;
  return true;
}

/// Nested [TactilePress] widgets (a button inside a card) both see the
/// same pointer-up. The first claimant paints the visual pulse.
bool claimConfirmPulse(int pointer) {
  final now = DateTime.now();
  final last = _lastConfirmPulseAt;
  if (_lastConfirmPulsePointer == pointer &&
      last != null &&
      now.difference(last) < motionHapticDebounce) {
    return false;
  }
  _lastConfirmPulsePointer = pointer;
  _lastConfirmPulseAt = now;
  return true;
}

/// Clears haptic and pulse coalescing. Tests call this between cases.
@visibleForTesting
void resetMotionConfirmGuards() {
  _lastConfirmHapticAt = null;
  _lastConfirmPulsePointer = null;
  _lastConfirmPulseAt = null;
}

/// Light selection tick. No-ops in tests that have no haptic engine.
/// Reduce Motion skips animation, not this confirmation tick.
void motionHapticSelection([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  if (!_claimConfirmHaptic()) return;
  _runHaptic(HapticFeedback.selectionClick);
}

/// Light impact. No-ops in tests that have no haptic engine.
/// Reduce Motion skips animation, not this confirmation tick.
void motionHapticLight([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  if (!_claimConfirmHaptic()) return;
  _runHaptic(HapticFeedback.lightImpact);
}

/// Medium impact for a pickup or a drop. No-ops when [context] is gone.
void motionHapticMedium([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.mediumImpact);
}

/// Success confirmation. No-ops in tests that have no haptic engine.
void motionHapticSuccess([BuildContext? context]) {
  if (!_hapticsAllowed(context)) return;
  _runHaptic(HapticFeedback.lightImpact);
}
