import "package:flutter/gestures.dart";
import "package:flutter/widgets.dart";

import "../motion/swipe_to_confirm_slider.dart";
import "../widgets/signature_pad.dart";
import "../widgets/slide_to_confirm_tile.dart";
import "../widgets/swipeable_tab_view.dart";

/// Right-swipe to go back, shared by the trainer and client shells.
///
/// The top-bar arrow, system back, and this drag all call the same
/// [onBack]. A drag that starts in the drawer's left edge is left for the
/// drawer. A drag a tab row already owns is not back. Neither is a
/// same-as-last-set slide: that rightward drag used to reach this listener
/// and open "Save this workout?" in the middle of logging a set.
class BackSwipeListener extends StatefulWidget {
  const BackSwipeListener({
    super.key,
    required this.onBack,
    required this.child,
    this.ignored,
  });

  final VoidCallback onBack;
  final Widget child;

  /// When this returns true, the drag is not back. The client shell uses it
  /// for screens that page sideways.
  final bool Function()? ignored;

  @override
  State<BackSwipeListener> createState() => _BackSwipeListenerState();
}

class _BackSwipeListenerState extends State<BackSwipeListener> {
  Offset? _dragStart;

  void _onPointerDown(PointerDownEvent e) {
    // A touch drawing a signature is never a swipe-back.
    if (SignaturePad.drawingPointers.contains(e.pointer)) {
      _dragStart = null;
      return;
    }
    if (e.buttons == kPrimaryButton || e.kind != PointerDeviceKind.mouse) {
      _dragStart = e.position;
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    final start = _dragStart;
    _dragStart = null;
    if (start == null) return;
    if (widget.ignored?.call() ?? false) return;
    if (SwipeableTabView.ownsHorizontalSwipe) return;
    // Still true on this pointer-up. The tile releases the claim on a
    // microtask, after this listener has decided.
    if (SlideToConfirmTile.ownsHorizontalSwipe) return;
    if (SwipeToConfirmSlider.ownsHorizontalSwipe) return;
    final delta = e.position - start;
    // Ignore drags starting inside the Drawer's own left-edge-swipe-to-
    // open hitbox (Scaffold's default drawerEdgeDragWidth) so the two
    // gestures never fight over the same swipe; require a deliberate,
    // mostly-horizontal, rightward motion.
    if (start.dx > 24 &&
        delta.dx > 80 &&
        delta.dx.abs() > delta.dy.abs() * 1.5) {
      widget.onBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      child: widget.child,
    );
  }
}
