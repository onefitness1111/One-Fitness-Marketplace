import "dart:math" as math;

import "package:flutter/material.dart";

import "../motion/fluid_sheet.dart";
import "../motion/sheet_chrome.dart";
import "../theme/app_colors.dart";

/// A bottom sheet that sits above the keyboard.
///
/// Small centered pop-ups stay put when the keyboard opens, so the field
/// and the Save button end up underneath it. This sheet adds the keyboard's
/// height as padding and scrolls, the same way the schedule sheets do.
Future<T?> showKeyboardSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  return showFluidSheet<T>(
    context: context,
    background: AppColors.card,
    dismissible: dismissible,
    builder: (ctx) {
      final keyboard = MediaQuery.viewInsetsOf(ctx).bottom;
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + keyboard),
        child: SingleChildScrollView(
          child: builder(ctx),
        ),
      );
    },
  );
}

/// How tall a picker sheet should be once the keyboard is open: never a
/// fixed 560 that runs under the keys, and never taller than the space left
/// below the status bar.
double keyboardSheetHeight(BuildContext context, {double preferred = 560}) {
  final available = sheetFillHeight(context, preferred: preferred);
  if (available < 280) return math.min(280, sheetMaxHeight(context));
  return available;
}
