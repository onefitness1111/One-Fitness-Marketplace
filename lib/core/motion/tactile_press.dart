import "package:flutter/widgets.dart";

import "motion.dart";

/// Crisp scale-down on press, zero-bounce release. Uses a [Listener] so it
/// never competes in the gesture arena — the child's own tap handling keeps
/// working, and this widget only observes pointer events.
class TactilePress extends StatefulWidget {
  const TactilePress({
    super.key,
    required this.child,
    this.scale = motionPressScaleCard,
    this.haptic = false,
    this.enabled = true,
  });

  /// Shared buttons compress a little more than cards.
  const TactilePress.button({
    super.key,
    required this.child,
    this.haptic = false,
    this.enabled = true,
  }) : scale = motionPressScaleButton;

  /// Interactive cards keep the lighter 0.97 press.
  const TactilePress.card({
    super.key,
    required this.child,
    this.haptic = false,
    this.enabled = true,
  }) : scale = motionPressScaleCard;

  final Widget child;
  final double scale;

  /// Optional light tick on press-down. Off by default so existing tap
  /// haptics on buttons are not doubled.
  final bool haptic;
  final bool enabled;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _down = false;

  void _set(bool value) {
    // The up/cancel can arrive after this widget has gone. A [Listener]'s
    // render object stays in the pointer route for the whole gesture, so
    // when something swaps the subtree out mid-press the release still
    // lands here — on a State that is no longer in the tree.
    if (!mounted) return;
    if (_down != value) setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    final pressed = widget.enabled && _down && !reduce;
    return Listener(
      onPointerDown: widget.enabled
          ? (_) {
              _set(true);
              if (widget.haptic) motionHapticLight(context);
            }
          : null,
      onPointerUp: widget.enabled ? (_) => _set(false) : null,
      onPointerCancel: widget.enabled ? (_) => _set(false) : null,
      child: AnimatedScale(
        scale: pressed ? widget.scale : 1.0,
        duration: reduce ? Duration.zero : motionTactilePress,
        curve: motionLuxuryCurve,
        child: widget.child,
      ),
    );
  }
}
