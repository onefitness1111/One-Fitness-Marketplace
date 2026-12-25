import "package:flutter/material.dart";

import "../motion/motion.dart";
import "../theme/app_colors.dart";
import "swipe_action_layer.dart";

/// How long the Undo snackbar stays up after a swipe delete.
const deleteUndoDuration = Duration(seconds: 5);

/// Shows "Removed …" with Undo for [deleteUndoDuration].
void showDeleteUndo(
  BuildContext context, {
  required String label,
  required VoidCallback onUndo,
  String? message,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: deleteUndoDuration,
      behavior: SnackBarBehavior.floating,
      content: Text(message ?? "Removed $label"),
      action: SnackBarAction(
        label: "Undo",
        textColor: AppColors.gold,
        onPressed: onUndo,
      ),
    ),
  );
}

/// iOS Messages style delete: drag the row left to reveal a red trash
/// button. A short drag snaps open. A long drag deletes immediately.
/// Swipe back, or tap the row, to close. Opening one closes any other.
///
/// [borderRadius] and [actionMargin] must match the card this wraps. The
/// trash button is not built while the row sits still, and while it is
/// open it is clipped to that card so it cannot peek past a rounded corner
/// or into the gap under the card.
class SwipeToDelete extends StatefulWidget {
  const SwipeToDelete({
    super.key,
    required this.child,
    required this.onDelete,
    this.enabled = true,
    this.borderRadius = BorderRadius.zero,
    this.actionMargin = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback onDelete;
  final bool enabled;
  final BorderRadius borderRadius;
  final EdgeInsets actionMargin;

  static void closeAny() => _SwipeToDeleteState.closeAny();

  @override
  State<SwipeToDelete> createState() => _SwipeToDeleteState();
}

class _SwipeToDeleteState extends State<SwipeToDelete> with SingleTickerProviderStateMixin {
  static const _reveal = 76.0;
  static _SwipeToDeleteState? _open;

  late final AnimationController _snap;
  double _offset = 0;
  double _from = 0;
  double _width = 1;
  bool _dragging = false;

  static void closeAny() => _open?.close();

  @override
  void initState() {
    super.initState();
    _snap = AnimationController(vsync: this, duration: motionSwipeSnap)
      ..addListener(() {
        if (_dragging) return;
        setState(() => _offset = _from + (_target - _from) * motionLuxuryCurve.transform(_snap.value));
      });
  }

  double _target = 0;

  @override
  void dispose() {
    if (_open == this) _open = null;
    _snap.dispose();
    super.dispose();
  }

  void close() {
    if (_offset == 0 && !_dragging) return;
    _claim(false);
    _animateTo(0);
  }

  void _claim(bool open) {
    if (open) {
      if (_open != null && _open != this) _open!.close();
      _open = this;
    } else if (_open == this) {
      _open = null;
    }
  }

  void _animateTo(double target) {
    _from = _offset;
    _target = target;
    _snap.forward(from: 0);
  }

  void _settle(double velocity) {
    final full = _width * 0.55;
    if (_offset <= -full || (velocity < -1400 && _offset < -_reveal)) {
      _claim(false);
      _offset = 0;
      widget.onDelete();
      return;
    }
    final open = _offset <= -_reveal * 0.45;
    _claim(open);
    _animateTo(open ? -_reveal : 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth <= 0 ? 1 : constraints.maxWidth;
        return GestureDetector(
          onHorizontalDragStart: (_) {
            _dragging = true;
            _snap.stop();
          },
          onHorizontalDragUpdate: (details) {
            setState(() => _offset = (_offset + details.delta.dx).clamp(-_width, 0));
          },
          onHorizontalDragEnd: (details) {
            _dragging = false;
            _settle(details.primaryVelocity ?? 0);
          },
          onTap: () {
            if (_offset < -1) close();
          },
          child: ClipRect(
            child: Stack(
              children: [
                swipeActionLayer(
                  offset: _offset,
                  borderRadius: widget.borderRadius,
                  margin: widget.actionMargin,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: Material(
                        color: AppColors.danger,
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: const Key("swipe-delete-trash"),
                          customBorder: const CircleBorder(),
                          onTap: widget.onDelete,
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(Icons.delete_outline, color: Colors.white, size: 22),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(_offset, 0),
                  child: ColoredBox(color: AppColors.bg, child: widget.child),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
