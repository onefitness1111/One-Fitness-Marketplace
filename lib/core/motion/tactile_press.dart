import "package:flutter/gestures.dart";
import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "motion.dart";

/// Crisp scale-down on press, zero-bounce release, and a confirm pulse
/// when a clean tap completes. Uses a [Listener] so it never competes in
/// the gesture arena — the child's own tap handling keeps working, and
/// this widget only observes pointer events.
///
/// The confirm pulse (light haptic + a short monochrome flash) fires on
/// pointer-up only when the finger stayed within [kTouchSlop] and the
/// gesture was not cancelled, so scrolling a list or dragging a slider
/// never ticks. Text fields are not wrapped.
class TactilePress extends StatefulWidget {
  const TactilePress({
    super.key,
    required this.child,
    this.scale = motionPressScaleCard,
    this.haptic = true,
    this.enabled = true,
    this.confirmPulse = true,
    this.pulseRadius,
    this.pulseShape = BoxShape.rectangle,
  });

  /// Shared buttons compress a little more than cards.
  const TactilePress.button({
    super.key,
    required this.child,
    this.haptic = true,
    this.enabled = true,
    this.confirmPulse = true,
    this.pulseRadius = const BorderRadius.all(Radius.circular(10)),
    this.pulseShape = BoxShape.rectangle,
  }) : scale = motionPressScaleButton;

  /// Interactive cards keep the lighter 0.97 press.
  const TactilePress.card({
    super.key,
    required this.child,
    this.haptic = true,
    this.enabled = true,
    this.confirmPulse = true,
    this.pulseRadius = const BorderRadius.all(Radius.circular(12)),
    this.pulseShape = BoxShape.rectangle,
  }) : scale = motionPressScaleCard;

  final Widget child;
  final double scale;

  /// Light tick when a clean tap completes. On by default so choices
  /// confirm; nested tap handlers that also haptic share one pulse
  /// through [motionHapticLight]'s debounce.
  final bool haptic;
  final bool enabled;

  /// Subtle visual confirm flash. On by default; set false to keep only
  /// the press scale (and haptic, if [haptic] stays true).
  final bool confirmPulse;

  /// Clip for the confirm overlay. Buttons and cards pass their own
  /// corner so the flash stays inside the control.
  final BorderRadius? pulseRadius;
  final BoxShape pulseShape;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress>
    with SingleTickerProviderStateMixin {
  bool _down = false;
  int? _pointer;
  Offset? _origin;
  bool _slopExceeded = false;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: motionConfirmPulse);
  }

  @override
  void didUpdateWidget(TactilePress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || !widget.confirmPulse) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _set(bool value) {
    // The up/cancel can arrive after this widget has gone. A [Listener]'s
    // render object stays in the pointer route for the whole gesture, so
    // when something swaps the subtree out mid-press the release still
    // lands here — on a State that is no longer in the tree.
    if (!mounted) return;
    if (_down != value) setState(() => _down = value);
  }

  void _clearPointer() {
    _pointer = null;
    _origin = null;
    _slopExceeded = false;
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _origin = event.position;
    _slopExceeded = false;
    _set(true);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || _origin == null || _slopExceeded) return;
    if ((event.position - _origin!).distance > kTouchSlop) {
      _slopExceeded = true;
      _set(false);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    final cleanTap = !_slopExceeded;
    _clearPointer();
    _set(false);
    if (cleanTap) _confirm(event.pointer);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _clearPointer();
    _set(false);
  }

  void _confirm(int pointer) {
    if (!mounted || !widget.enabled) return;
    if (!claimConfirmPulse(pointer)) return;
    if (widget.haptic) motionHapticLight(context);
    if (!widget.confirmPulse) return;
    if (reduceMotionOf(context)) return;
    _pulse.duration = motionConfirmPulse;
    _pulse.forward(from: 0);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    final pressed = widget.enabled && _down && !reduce;
    final scaled = AnimatedScale(
      scale: pressed ? widget.scale : 1.0,
      duration: reduce
          ? Duration.zero
          : (pressed ? motionTactilePress : motionTactileRelease),
      curve: motionLuxuryCurve,
      child: widget.child,
    );
    return Listener(
      onPointerDown: widget.enabled ? _onPointerDown : null,
      onPointerMove: widget.enabled ? _onPointerMove : null,
      onPointerUp: widget.enabled ? _onPointerUp : null,
      onPointerCancel: widget.enabled ? _onPointerCancel : null,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final showPulse =
              widget.enabled &&
              widget.confirmPulse &&
              _pulse.isAnimating &&
              _pulse.value < 1;
          return Stack(
            fit: StackFit.passthrough,
            children: [
              child!,
              if (showPulse)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ConfirmPulseOverlay(
                      progress: _pulse.value,
                      borderRadius: widget.pulseRadius,
                      shape: widget.pulseShape,
                    ),
                  ),
                ),
            ],
          );
        },
        child: scaled,
      ),
    );
  }
}

/// Hairline confirm flash painted over a tapped control. Tests read
/// [progress] to see that a clean tap started the pulse.
class ConfirmPulseOverlay extends StatelessWidget {
  const ConfirmPulseOverlay({
    super.key,
    required this.progress,
    this.borderRadius,
    this.shape = BoxShape.rectangle,
  });

  static const overlayKey = Key("confirm-pulse");

  final double progress;
  final BorderRadius? borderRadius;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    final painted = CustomPaint(
      key: overlayKey,
      painter: ConfirmPulsePainter(
        progress: progress,
        ink: AppColors.txt,
        accent: AppColors.gold,
        borderRadius: borderRadius ?? BorderRadius.zero,
        shape: shape,
      ),
    );
    if (shape == BoxShape.circle) {
      return ClipOval(child: painted);
    }
    return ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.zero,
      child: painted,
    );
  }
}

/// Low-opacity monochrome wash plus a hairline gold edge, fading out.
class ConfirmPulsePainter extends CustomPainter {
  const ConfirmPulsePainter({
    required this.progress,
    required this.ink,
    required this.accent,
    required this.borderRadius,
    required this.shape,
  });

  final double progress;
  final Color ink;
  final Color accent;
  final BorderRadius borderRadius;
  final BoxShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final fade = (1.0 - progress).clamp(0.0, 1.0);
    if (fade <= 0) return;

    final rect = Offset.zero & size;
    final fill = Paint()..color = ink.withValues(alpha: 0.15 * fade);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: 0.22 * fade);

    if (shape == BoxShape.circle) {
      final radius = size.shortestSide / 2;
      final center = rect.center;
      canvas.drawCircle(center, radius, fill);
      canvas.drawCircle(center, radius - 0.5, ring);
      return;
    }

    final rrect = borderRadius.toRRect(rect);
    canvas.drawRRect(rrect, fill);
    canvas.drawRRect(rrect.deflate(0.5), ring);
  }

  @override
  bool shouldRepaint(ConfirmPulsePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.ink != ink ||
        oldDelegate.accent != accent ||
        oldDelegate.borderRadius != borderRadius ||
        oldDelegate.shape != shape;
  }
}
