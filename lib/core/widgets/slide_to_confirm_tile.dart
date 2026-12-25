import "dart:async";

import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter/physics.dart";
import "package:flutter/semantics.dart";
import "package:flutter/services.dart";

import "../motion/motion.dart";
import "../theme/app_colors.dart";

/// How far a finger has to travel, as a fraction of the tile width, before a
/// release counts. A fling that would cover the rest of that distance counts
/// too. Anything shorter springs back.
const slideConfirmThreshold = 0.9;

/// Seconds of release speed credited toward the threshold. Long enough to
/// finish a slide that was already nearly across, not a short flick.
const _flingCredit = 0.15;

/// 1 when a rightward slide should confirm, -1 for left, 0 to spring back.
int slideConfirmDirection({
  required double offset,
  required double velocity,
  required double width,
  double threshold = slideConfirmThreshold,
}) {
  if (!(width > 0)) return 0;
  final line = threshold * width;
  if (offset >= line) return 1;
  if (offset <= -line) return -1;
  final projected = offset + velocity * _flingCredit;
  if (velocity > 0 && projected >= line) return 1;
  if (velocity < 0 && projected <= -line) return -1;
  return 0;
}

/// Dark green at the start of a right swipe, brighter light green as the
/// finger crosses the tile. This confirm bar is the one green in the
/// black, gray, and white palette.
Color sameSetSlideColor(double progress) {
  final t = progress.clamp(0.0, 1.0);
  return Color.lerp(const Color(0xFF0C3B22), const Color(0xFFC6FFD9), t)!;
}

/// Neutral gray at the start of a left swipe, the app's accent at the end.
Color swapSlideColor(double progress) {
  final t = progress.clamp(0.0, 1.0);
  final start = AppColors.palette.isDark
      ? const Color(0xFF3A3A3C)
      : const Color(0xFFE4E4E8);
  return Color.lerp(start, AppColors.gold, t)!;
}

/// One full-width slide that confirms only when the finger goes the distance.
class SlideConfirmAction {
  const SlideConfirmAction({
    required this.label,
    required this.colorFor,
    required this.onConfirmed,
  });

  final String label;

  /// [progress] is 0 at rest and 1 when the tile has moved its own width.
  final Color Function(double progress) colorFor;
  final VoidCallback onConfirmed;
}

/// A tile that slides sideways to confirm one of two actions.
///
/// A right drag reveals [right]. A left drag reveals [left]. The bar behind
/// the tile is the full height of the tile, and its color follows the drag.
/// Releasing before [slideConfirmThreshold] of the width — and without a fling
/// that would have crossed it — springs the tile back and does nothing.
///
/// Horizontal movement wins only after it is clearly sideways, so a vertical
/// scroll owning this tile keeps the gesture. A drag that starts on a focused
/// text field is left to that field.
class SlideToConfirmTile extends StatefulWidget {
  const SlideToConfirmTile({
    super.key,
    required this.child,
    this.right,
    this.left,
  });

  final Widget child;
  final SlideConfirmAction? right;
  final SlideConfirmAction? left;

  /// True while a finger is sliding any tile. Shell swipe-to-go-back reads
  /// this so that drag is not also treated as back.
  static bool get ownsHorizontalSwipe => _slideOwners > 0;
  static int _slideOwners = 0;

  @override
  State<SlideToConfirmTile> createState() => _SlideToConfirmTileState();
}

class _SlideToConfirmTileState extends State<SlideToConfirmTile>
    with TickerProviderStateMixin {
  double _offset = 0;
  double _width = 1;
  bool _crossed = false;
  bool _slideClaimed = false;
  AnimationController? _spring;

  void _claimSlide() {
    if (_slideClaimed) return;
    _slideClaimed = true;
    SlideToConfirmTile._slideOwners++;
  }

  void _releaseSlide() {
    if (!_slideClaimed) return;
    _slideClaimed = false;
    SlideToConfirmTile._slideOwners--;
  }

  /// The shell's pointer-up listener runs in this same event. Releasing
  /// now would let that listener treat the slide as back.
  void _releaseSlideAfterEvent() {
    scheduleMicrotask(_releaseSlide);
  }

  @override
  void initState() {
    super.initState();
    // Created while the element is active. A late field would build this
    // controller on the first read, which is often dispose().
    _spring = AnimationController.unbounded(vsync: this)..addListener(_followSpring);
  }

  void _followSpring() {
    final spring = _spring;
    if (!mounted || spring == null) return;
    setState(() => _offset = spring.value);
  }

  @override
  void dispose() {
    _releaseSlide();
    final spring = _spring;
    _spring = null;
    if (spring != null) {
      spring.removeListener(_followSpring);
      spring.stop();
      spring.dispose();
    }
    super.dispose();
  }

  /// A focused text box owns drags that start inside it. The surrounding
  /// focus scope does not, or the whole screen would refuse to slide.
  bool _onFocusedField(Offset global) {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (focus == null || !focus.hasFocus || ctx == null) return false;
    final EditableTextState? editable =
        ctx is StatefulElement && ctx.state is EditableTextState
        ? ctx.state as EditableTextState
        : ctx.findAncestorStateOfType<EditableTextState>();
    if (editable == null) return false;
    final target = editable.context.findRenderObject();
    if (target is! RenderBox || !target.attached || !target.hasSize) {
      return false;
    }
    final rect = target.localToGlobal(Offset.zero) & target.size;
    return rect.contains(global);
  }

  void _onStart(DragStartDetails details) {
    if (!mounted) return;
    _claimSlide();
    _spring?.stop();
    _crossed = false;
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize && box.size.width > 0) {
      _width = box.size.width;
    }
  }

  double? _tileLeft() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero).dx;
  }

  /// True once the tile has moved almost its own width, or the finger has
  /// reached the far side. A drag that starts on the sets can still finish
  /// by going to the opposite edge.
  bool _armed(double fingerX) {
    final left = _tileLeft();
    if (left == null || _width <= 0) return false;
    final span = _width * slideConfirmThreshold;
    if (_offset > 0) {
      return fingerX >= left + span || _offset >= span;
    }
    if (_offset < 0) {
      return fingerX <= left + _width - span || _offset <= -span;
    }
    return false;
  }

  void _onUpdate(DragUpdateDetails details) {
    if (!mounted) return;
    final dx = details.primaryDelta ?? details.delta.dx;
    final maxRight = widget.right == null ? 0.0 : _width;
    final maxLeft = widget.left == null ? 0.0 : _width;
    setState(() => _offset = (_offset + dx).clamp(-maxLeft, maxRight));
    if (!_crossed && _armed(details.globalPosition.dx)) {
      _crossed = true;
      HapticFeedback.lightImpact();
    } else if (!_armed(details.globalPosition.dx)) {
      _crossed = false;
    }
  }

  void _onEnd(DragEndDetails details) {
    _releaseSlideAfterEvent();
    if (!mounted) return;
    final velocity = details.primaryVelocity ?? 0;
    var direction = slideConfirmDirection(
      offset: _offset,
      velocity: velocity,
      width: _width,
    );
    final projected = details.globalPosition.dx + velocity * _flingCredit;
    if (direction == 0 && _offset > 0 && _armed(projected)) direction = 1;
    if (direction == 0 && _offset < 0 && _armed(projected)) direction = -1;
    if (direction > 0 && widget.right != null) {
      HapticFeedback.successNotification();
      widget.right!.onConfirmed();
    } else if (direction < 0 && widget.left != null) {
      HapticFeedback.successNotification();
      widget.left!.onConfirmed();
    }
    _springHome();
  }

  void _onCancel() {
    _releaseSlideAfterEvent();
    _springHome();
  }

  void _springHome() {
    if (!mounted) return;
    final spring = _spring;
    if (spring == null) return;
    spring.stop();
    final from = _offset;
    if (from == 0) return;
    final simulation = SpringSimulation(
      SpringDescription.withDurationAndBounce(
        duration: motionLuxury,
        bounce: 0,
      ),
      from,
      0,
      0,
    );
    spring.animateWith(simulation).whenComplete(() {
      if (!mounted || _spring == null) return;
      setState(() => _offset = 0);
    });
  }

  Map<CustomSemanticsAction, VoidCallback> _actions() {
    return {
      if (widget.right != null)
        CustomSemanticsAction(label: widget.right!.label):
            widget.right!.onConfirmed,
      if (widget.left != null)
        CustomSemanticsAction(label: widget.left!.label):
            widget.left!.onConfirmed,
    };
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_offset.abs() / _width).clamp(0.0, 1.0);
    final action = _offset >= 0 ? widget.right : widget.left;
    final bar = action == null ? AppColors.line : action.colorFor(progress);
    final ink = bar.computeLuminance() > 0.55
        ? const Color(0xFF111113)
        : const Color(0xFFFFFFFF);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      customSemanticsActions: _actions(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
            _width = constraints.maxWidth;
          }
          return ClipRect(
            child: Stack(
              children: [
                if (_offset.abs() >= 1 && action != null)
                  Positioned.fill(
                    child: ColoredBox(
                      key: const Key("slide-confirm-bar"),
                      color: bar,
                      child: Align(
                        alignment: _offset >= 0
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          child: Text(
                            action.label,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Transform.translate(
                  offset: Offset(_offset, 0),
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.opaque,
                    gestures: {
                      _SlideRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            _SlideRecognizer
                          >(_SlideRecognizer.new, (instance) {
                            instance
                              ..ignoreDown = _onFocusedField
                              ..dragStartBehavior = DragStartBehavior.down
                              ..onStart = _onStart
                              ..onUpdate = _onUpdate
                              ..onEnd = _onEnd
                              ..onCancel = _onCancel;
                          }),
                    },
                    child: ColoredBox(color: AppColors.bg, child: widget.child),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Touch drags are left for an ancestor [SlideToConfirmTile]. A mouse or
/// trackpad can still scroll a wide child, such as a set table.
class SlideUnderScrollBehavior extends MaterialScrollBehavior {
  const SlideUnderScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}

class _SlideRecognizer extends HorizontalDragGestureRecognizer {
  bool Function(Offset globalPosition)? ignoreDown;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (event is PointerDownEvent &&
        (ignoreDown?.call(event.position) ?? false)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }
}
