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

bool reduceMotionOf(BuildContext context) => MediaQuery.disableAnimationsOf(context);
