import "package:flutter/material.dart";
import "../motion/motion.dart";
import "../motion/tactile_press.dart";
import "../session/login_prompts.dart";
import "../theme/app_colors.dart";

/// A tap target that paints a gray or white wash on top of [child] while
/// the finger is down.
///
/// Material's splash is drawn behind the child, so it disappears on the
/// solid cards, chips, and rows this app is built from. This wash sits in
/// front. Pass [selected] for a chip, tab, meal, or exercise that should
/// stay lit until it is unchosen. A press on a selected target still
/// flashes, then settles back to the held wash.
class TapHighlight extends StatefulWidget {
  const TapHighlight({
    super.key,
    required this.child,
    this.onTap,
    this.onTapFrom,
    this.onLongPress,
    this.onLongPressStart,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
    this.behavior = HitTestBehavior.opaque,
    this.selected = false,
    this.haptic = false,
    this.scaleOnPress = true,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Same tap as [onTap], with this highlight's own context so a morph can
  /// start from the control that was pressed.
  final void Function(BuildContext context)? onTapFrom;
  final VoidCallback? onLongPress;

  /// Same hold as [onLongPress], with the press position so a menu can
  /// open next to the finger.
  final GestureLongPressStartCallback? onLongPressStart;
  final BorderRadius? borderRadius;
  final BoxShape shape;
  final HitTestBehavior behavior;

  /// Stays highlighted after the finger lifts, until this becomes false.
  final bool selected;

  /// A light tap through the phone's haptic engine. Used for buttons.
  final bool haptic;

  /// When false, the confirm pulse still plays but the control does not
  /// compress. Nested cards that already scale can turn this off.
  final bool scaleOnPress;

  bool get _enabled =>
      onTap != null ||
      onTapFrom != null ||
      onLongPress != null ||
      onLongPressStart != null;

  @override
  State<TapHighlight> createState() => _TapHighlightState();
}

class _TapHighlightState extends State<TapHighlight> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget._enabled;
    final show = enabled && (_pressed || widget.selected);
    final color = _pressed ? AppColors.pressOverlay : AppColors.selectedOverlay;
    // Keep the wash mounted while it is clear. Inserting it on
    // finger-down rebuilds the card and drops a button's press.
    final highlighted = Listener(
      onPointerDown: enabled ? (_) => _setPressed(true) : null,
      onPointerUp: enabled ? (_) => _setPressed(false) : null,
      onPointerCancel: enabled ? (_) => _setPressed(false) : null,
      child: GestureDetector(
        onTap: widget.onTap == null && widget.onTapFrom == null
            ? null
            : () {
                if (LoginPrompts.claim()) return;
                if (widget.haptic) motionHapticLight(context);
                widget.onTapFrom?.call(context);
                widget.onTap?.call();
              },
        onLongPress: widget.onLongPress,
        onLongPressStart: widget.onLongPressStart,
        behavior: widget.behavior,
        child: TapWash(
          color: show ? color : Colors.transparent,
          borderRadius: widget.shape == BoxShape.circle
              ? null
              : widget.borderRadius,
          shape: widget.shape,
          child: widget.child,
        ),
      ),
    );
    // A parent [TactilePress] already owns scale and the confirm pulse
    // (shop cards, calendar cells). Adding another would double-compress.
    if (context.findAncestorWidgetOfExactType<TactilePress>() != null) {
      return highlighted;
    }
    return TactilePress(
      enabled: enabled,
      haptic: enabled,
      confirmPulse: enabled,
      scale: widget.scaleOnPress ? motionPressScaleCard : 1.0,
      pulseRadius: widget.shape == BoxShape.circle ? null : widget.borderRadius,
      pulseShape: widget.shape,
      child: highlighted,
    );
  }
}

/// The wash painted over a [TapHighlight].
///
/// It stays mounted when [color] is clear, so the child is not rebuilt on
/// finger-down. Tests read [color] for the press and the held selection.
class TapWash extends StatelessWidget {
  const TapWash({
    super.key,
    required this.color,
    required this.child,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
  });

  final Color color;
  final Widget child;
  final BorderRadius? borderRadius;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        color: color,
        borderRadius: shape == BoxShape.circle ? null : borderRadius,
        shape: shape,
      ),
      child: child,
    );
  }
}
