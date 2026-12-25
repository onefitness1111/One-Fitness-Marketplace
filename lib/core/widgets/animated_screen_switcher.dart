import "package:flutter/material.dart";

import "../motion/morph_clip.dart";
import "../motion/morph_origin.dart";
import "../motion/motion.dart";
import "../theme/app_colors.dart";

/// Wraps a shell's content area so switching between destinations gets a
/// short fade, unless a card armed a [MorphFlights] rect — then the new
/// screen expands out of that card and shrinks back into it on the way home.
///
/// Bottom-bar taps mark a tab switch and cut straight to the page. Drawer
/// taps do not arm a flight, so those stay on the short fade. Reduced
/// motion skips both and cuts straight to the page.
class AnimatedScreenSwitcher extends StatefulWidget {
  const AnimatedScreenSwitcher({
    super.key,
    required this.screenKey,
    required this.child,
  });

  /// Identifies "which screen this is" — changing it (e.g. the shell's
  /// current `screen`/`mode` string) is what triggers the transition.
  final Object screenKey;
  final Widget child;

  @override
  State<AnimatedScreenSwitcher> createState() => _AnimatedScreenSwitcherState();
}

enum _SwitchMode { settle, fade, expand, shrink }

class _AnimatedScreenSwitcherState extends State<AnimatedScreenSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: motionEnter,
    value: 1,
  );
  final Map<Object, GlobalKey> _keys = {};
  late Object _currentId = widget.screenKey;
  Object? _previousId;
  Widget? _previousChild;
  MorphOrigin? _origin;
  _SwitchMode _mode = _SwitchMode.settle;
  bool _checkedEntrance = false;

  GlobalKey _keyFor(Object id) => _keys.putIfAbsent(id, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          _previousChild != null &&
          mounted) {
        setState(() {
          _previousChild = null;
          _previousId = null;
          _mode = _SwitchMode.settle;
          _origin = null;
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_checkedEntrance) return;
    _checkedEntrance = true;
    final from = MorphFlights.consumeHandoff();
    if (MediaQuery.disableAnimationsOf(context)) {
      MorphFlights.takeArmed();
      return;
    }
    final armed = MorphFlights.takeArmed();
    if (armed == null) return;
    if (from != null) MorphFlights.remember(_currentId, armed, from: from);
    _origin = armed;
    _mode = _SwitchMode.expand;
    _controller.duration = motionCrisp;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant AnimatedScreenSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.screenKey == _currentId) return;
    final fromId = _currentId;
    final toId = widget.screenKey;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final tabSwitch = MorphFlights.takeTabSwitch();
    if (tabSwitch) {
      MorphFlights.takeArmed();
      MorphFlights.forget(fromId);
      MorphFlights.forgetAllReturns();
      _previousChild = null;
      _previousId = null;
      _currentId = toId;
      _origin = null;
      _mode = _SwitchMode.settle;
      _controller.value = 1;
      return;
    }
    final armed = reduce ? null : MorphFlights.takeArmed();
    final back = reduce
        ? null
        : MorphFlights.matchReturn(from: fromId, to: toId);
    _previousId = fromId;
    _previousChild = oldWidget.child;
    _currentId = toId;
    if (armed != null) {
      MorphFlights.forget(fromId);
      MorphFlights.remember(toId, armed, from: fromId);
      _origin = armed;
      _mode = _SwitchMode.expand;
      _controller.duration = motionCrisp;
    _controller.forward(from: 0);
    return;
    }
    if (back != null) {
      MorphFlights.forget(fromId);
      _origin = back;
      _mode = _SwitchMode.shrink;
      _controller.duration = motionCrisp;
      _controller.forward(from: 0);
      return;
    }
    MorphFlights.forget(fromId);
    _origin = null;
    if (reduce) {
      _previousChild = null;
      _previousId = null;
      _mode = _SwitchMode.settle;
      _controller.value = 1;
      return;
    }
    _mode = _SwitchMode.fade;
    _controller.duration = motionEnter;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = KeyedSubtree(key: _keyFor(_currentId), child: widget.child);
    final previous = _previousChild == null || _previousId == null
        ? null
        : KeyedSubtree(key: _keyFor(_previousId!), child: _previousChild!);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final raw = _controller.value;
        if (previous == null || _mode == _SwitchMode.settle || raw >= 1) {
          return current;
        }
        if (_mode == _SwitchMode.expand && _origin != null) {
          final t = motionCrispCurve.transform(raw);
          return Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(child: previous),
              MorphingClip(
                t: t,
                origin: _origin!,
                background: AppColors.bg,
                child: current,
              ),
            ],
          );
        }
        if (_mode == _SwitchMode.shrink && _origin != null) {
          final t = motionCrispCurve.transform(raw);
          return Stack(
            fit: StackFit.expand,
            children: [
              current,
              MorphingClip(
                t: 1 - t,
                origin: _origin!,
                background: AppColors.bg,
                child: previous,
              ),
            ],
          );
        }
        final inT = motionLuxuryCurve.transform(raw);
        final outT = motionLuxuryCurve.transform(raw);
        return Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: Opacity(
                opacity: (1 - outT).clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, 12 * outT),
                  child: previous,
                ),
              ),
            ),
            Opacity(
              opacity: inT.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, 12 * (1 - inT)),
                child: current,
              ),
            ),
          ],
        );
      },
    );
  }
}
