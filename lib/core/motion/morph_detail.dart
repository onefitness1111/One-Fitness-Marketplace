import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "morph_clip.dart";
import "morph_origin.dart";
import "motion.dart";

/// Swaps [child] for [detail] by expanding [detail] out of [origin].
///
/// The list stays mounted underneath, so its scroll position survives the
/// trip and a duplicate row never needs a hero tag. Closing plays the same
/// motion backward into the rectangle captured when it opened. Reduced
/// motion, a missing rect, or an unbounded parent shows the detail directly.
class MorphDetailSwitch extends StatefulWidget {
  const MorphDetailSwitch({
    super.key,
    required this.child,
    this.detail,
    this.origin,
    this.background,
    this.token,
    this.duration,
    this.curve,
  });

  final Widget child;
  final Widget? detail;
  final MorphOrigin? origin;
  final Color? background;
  final Duration? duration;
  final Curve? curve;

  /// When this changes while [detail] stays open and a new [origin] is set,
  /// the detail plays again from that rectangle. Used when a chip or row
  /// swaps which client or thread is showing.
  final Object? token;

  @override
  State<MorphDetailSwitch> createState() => _MorphDetailSwitchState();
}

class _MorphDetailSwitchState extends State<MorphDetailSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration ?? motionMorph,
  );
  Widget? _detail;
  MorphOrigin? _origin;
  bool _closing = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.detail != null) {
      _detail = widget.detail;
      _origin = widget.origin;
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant MorphDetailSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (widget.detail != null) {
      final wasClosed = _detail == null || _closing;
      // A new rectangle replays the expand. The same rectangle with a new
      // token (a picker becoming a thread) stays full screen.
      final replay = !wasClosed &&
          widget.token != oldWidget.token &&
          widget.origin != null &&
          !identical(widget.origin, oldWidget.origin);
      _detail = widget.detail;
      _origin = widget.origin ?? _origin;
      _closing = false;
      _generation++;
      if (reduce || _origin == null) {
        _controller.value = 1;
      } else if (wasClosed || replay) {
        _controller.forward(from: 0);
      }
      return;
    }
    if (_detail == null || _closing) return;
    _closing = true;
    final generation = ++_generation;
    if (reduce || _origin == null) {
      _clear();
      return;
    }
    _controller.reverse().whenComplete(() {
      if (!mounted || generation != _generation) return;
      setState(_clear);
    });
  }

  void _clear() {
    _detail = null;
    _origin = null;
    _closing = false;
    _controller.value = 0;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded =
            constraints.hasBoundedWidth && constraints.hasBoundedHeight;
        if (detail == null) return widget.child;
        if (!bounded || _origin == null) return detail;
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = (widget.curve ?? Curves.easeOutCubic).transform(_controller.value);
            return Stack(
              fit: StackFit.expand,
              children: [
                // The list stays mounted so its scroll position survives, and
                // it stays visible while the detail is still growing. Once
                // the detail covers it, it leaves the hit-test and finder
                // tree so it is not a second copy of the same controls.
                // Heroes on the list turn off while the detail is open so a
                // matching tag on the detail cannot throw a duplicate-Hero
                // exception during the next route flight.
                Offstage(
                  offstage: t >= 0.999,
                  child: IgnorePointer(
                    child: TickerMode(
                      enabled: false,
                      child: HeroMode(enabled: false, child: widget.child),
                    ),
                  ),
                ),
                MorphingClip(
                  t: t,
                  origin: _origin!,
                  background: widget.background ?? AppColors.bg,
                  child: detail,
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Reveals [child] from [origin] whenever [token] changes.
///
/// The child itself is not rebuilt by this widget, so a workout logger kept
/// in an [IndexedStack] stays put. Only the clip moves. Reduced motion and a
/// missing rect show [child] immediately. Set logging inside [child] is not
/// animated.
class MorphFrom extends StatefulWidget {
  const MorphFrom({
    super.key,
    required this.child,
    required this.token,
    this.origin,
    this.background,
  });

  final Widget child;
  final Object? token;
  final MorphOrigin? origin;
  final Color? background;

  @override
  State<MorphFrom> createState() => _MorphFromState();
}

class _MorphFromState extends State<MorphFrom> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this, duration: motionMorph, value: 1);
  MorphOrigin? _origin;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant MorphFrom oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.token == oldWidget.token) return;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final origin = widget.origin;
    if (reduce || origin == null) {
      _origin = null;
      _controller.value = 1;
      return;
    }
    final generation = ++_generation;
    setState(() => _origin = origin);
    _controller.forward(from: 0).whenComplete(() {
      if (!mounted || generation != _generation) return;
      setState(() => _origin = null);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Always the same clip, so [child] is not reparented when the flight
    // ends. An idle flight uses a full-size rect and does not eat taps.
    final idle = MorphOrigin(rect: Offset.zero & MediaQuery.sizeOf(context));
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final origin = _origin;
        final t = origin == null ? 1.0 : Curves.easeOutCubic.transform(_controller.value);
        return MorphingClip(
          t: t,
          origin: origin ?? idle,
          background: widget.background ?? AppColors.bg,
          child: child!,
        );
      },
      child: widget.child,
    );
  }
}
