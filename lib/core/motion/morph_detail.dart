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
  });

  final Widget child;
  final Widget? detail;
  final MorphOrigin? origin;
  final Color? background;

  @override
  State<MorphDetailSwitch> createState() => _MorphDetailSwitchState();
}

class _MorphDetailSwitchState extends State<MorphDetailSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: motionMorph,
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
      _detail = widget.detail;
      _origin = widget.origin;
      _closing = false;
      _generation++;
      if (reduce || _origin == null) {
        _controller.value = 1;
      } else if (wasClosed) {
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
            final t = Curves.easeOutCubic.transform(_controller.value);
            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: TickerMode(enabled: false, child: widget.child),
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
