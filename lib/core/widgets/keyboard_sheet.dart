import "package:flutter/material.dart";

import "../motion/fluid_sheet.dart";
import "../motion/sheet_chrome.dart";
import "../theme/app_colors.dart";

/// A bottom sheet that sits above the keyboard.
///
/// Small centered pop-ups stay put when the keyboard opens, so the field
/// and the Save button end up underneath it. Shared sheet chrome already
/// lifts the body by the keyboard height; this sheet also scrolls so a
/// drag dismisses the keys.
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
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: builder(ctx),
        ),
      );
    },
  );
}

/// How tall a picker sheet should be. With the keyboard closed it keeps
/// [preferred]. With the keyboard open it fills the sheet so several
/// options stay visible above the keys, without covering the status bar.
double keyboardSheetHeight(BuildContext context, {double preferred = 560}) {
  final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
  if (keyboardOpen) {
    return sheetFillHeight(context, fraction: 0.88);
  }
  return sheetFillHeight(context, preferred: preferred);
}
