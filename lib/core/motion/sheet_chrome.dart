import "dart:math" as math;

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../theme/app_colors.dart";
import "tactile_press.dart";

/// Space reserved for the drag handle and close button.
const kSheetChromeHeight = 48.0;

/// Gap kept between the sheet and the status bar / Dynamic Island.
const kSheetTopGap = 24.0;

/// Bottom inset a sheet must leave clear: the home indicator, or the
/// keyboard when it is taller. The sheet stays pinned to the bottom of the
/// screen, so this padding is what keeps fields and options above the keys.
double sheetBottomInset(BuildContext context) {
  return math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.viewInsetsOf(context).bottom,
  );
}

/// Tallest a sheet may grow: below the top safe area, and never more than
/// 90% of the screen. With the keyboard open the cap is 88% so the sheet
/// stays a sheet and still leaves room for several options above the keys.
double sheetMaxHeight(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final padding = MediaQuery.paddingOf(context);
  final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
  final belowSafeArea = size.height - padding.top - kSheetTopGap;
  final cap = size.height * (keyboardOpen ? 0.88 : 0.90);
  return math.max(0.0, math.min(belowSafeArea, cap));
}

/// Height for a picker that wants a preferred size, clamped to [sheetMaxHeight]
/// after the shared handle, close button, and keyboard / home-indicator inset.
double sheetFillHeight(BuildContext context, {double fraction = 0.78, double? preferred}) {
  final chrome = kSheetChromeHeight + sheetBottomInset(context);
  final maxBody = math.max(0.0, sheetMaxHeight(context) - chrome);
  final wanted = preferred ?? MediaQuery.sizeOf(context).height * fraction;
  return math.min(wanted, maxBody);
}

/// Drag handle, close button, and bottom safe-area padding wrapped around
/// every shared sheet body.
class SheetChrome extends StatefulWidget {
  const SheetChrome({
    super.key,
    required this.child,
    required this.dismissible,
    required this.onClose,
  });

  final Widget child;
  final bool dismissible;
  final VoidCallback onClose;

  @override
  State<SheetChrome> createState() => _SheetChromeState();
}

class _SheetChromeState extends State<SheetChrome> {
  double _drag = 0;

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.dismissible) return;
    _drag += details.delta.dy;
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.dismissible) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_drag > 80 || velocity > 700) {
      widget.onClose();
    }
    _drag = 0;
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = sheetBottomInset(context);
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: widget.dismissible ? _onDragUpdate : null,
            onVerticalDragEnd: widget.dismissible ? _onDragEnd : null,
            child: SizedBox(
              height: kSheetChromeHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    key: const Key("sheet-drag-handle"),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  if (widget.dismissible)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TactilePress.button(
                        child: IconButton(
                          key: const Key("sheet-close-button"),
                          tooltip: "Close",
                          onPressed: widget.onClose,
                          icon: Icon(LucideIcons.x, size: 18, color: AppColors.mute),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(
                0.0,
                sheetMaxHeight(context) - kSheetChromeHeight - bottomInset,
              ),
            ),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
