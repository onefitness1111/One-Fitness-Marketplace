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

bool reduceMotionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);
