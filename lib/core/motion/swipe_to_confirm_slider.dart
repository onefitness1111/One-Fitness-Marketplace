import "dart:async";

import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../theme/app_colors.dart";
import "fluid_action_button.dart";
import "motion.dart";

/// Pill track with a draggable thumb. Crossing [swipeConfirmThreshold]
/// locks the control and morphs it through loading into a success check.
///
/// Under Reduce Motion or a screen reader the same label is a tap-to-confirm
/// button, so accessibility users are never blocked.
class SwipeToConfirmSlider extends StatefulWidget {
  const SwipeToConfirmSlider({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.enabled = true,
    this.busy = false,
    this.successLabel = "Confirmed",
  });

  final String label;
  final FutureOr<void> Function()? onConfirmed;
  final bool enabled;
  final bool busy;
  final String successLabel;

  /// True while a finger is sliding any confirm slider. Shell swipe-to-go-back
  /// reads this so that drag is not also treated as back.
  static bool get ownsHorizontalSwipe => _slideOwners > 0;
  static int _slideOwners = 0;

  @override
  State<SwipeToConfirmSlider> createState() => SwipeToConfirmSliderState();
}

class SwipeToConfirmSliderState extends State<SwipeToConfirmSlider>
    with TickerProviderStateMixin {
  static const trackHeight = 52.0;
  static const thumbSize = 44.0;
  static const inset = 4.0;
  static const labelGap = 8.0;
  static const pillRadius = BorderRadius.all(Radius.circular(99));

  late final AnimationController _snap = AnimationController(
    vsync: this,
    duration: motionSwipeSnap,
  );
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: motionFluidButton,
  );
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: motionFluidSuccessHold,
  );

  double _progress = 0;
  double _snapFrom = 0;
  bool _dragging = false;
  bool _locked = false;
  bool _ticked = false;
  bool _claimed = false;
  bool _success = false;
  bool _internalBusy = false;
  int _runId = 0;

  bool get _busy => widget.busy || _internalBusy;
  bool get _enabled =>
      widget.enabled && widget.onConfirmed != null && !_locked && !_busy;

  @override
  void initState() {
    super.initState();
    _snap.addListener(_followSnap);
    if (widget.busy) {
      _locked = true;
      _progress = 1;
      _morph.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _snap.duration = motionDurationOf(context, motionSwipeSnap);
    _morph.duration = motionDurationOf(context, motionFluidButton);
    _hold.duration = motionDurationOf(context, motionFluidSuccessHold);
  }

  @override
  void didUpdateWidget(covariant SwipeToConfirmSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    _snap.duration = motionDurationOf(context, motionSwipeSnap);
    _morph.duration = motionDurationOf(context, motionFluidButton);
    _hold.duration = motionDurationOf(context, motionFluidSuccessHold);

    if (widget.busy && !oldWidget.busy) {
      _lockAndLoad();
    } else if (!widget.busy && oldWidget.busy && !_internalBusy && _locked) {
      _finishSuccess();
    }
  }

  @override
  void dispose() {
    _runId++;
    _releaseClaim();
    _snap.dispose();
    _morph.dispose();
    _hold.dispose();
    super.dispose();
  }

  void _followSnap() {
    if (!mounted) return;
    final t = motionLuxuryCurve.transform(_snap.value);
    setState(() => _progress = _snapFrom * (1 - t));
  }

  void _claim() {
    if (_claimed) return;
    _claimed = true;
    SwipeToConfirmSlider._slideOwners++;
  }

  void _releaseClaim() {
    if (!_claimed) return;
    _claimed = false;
    SwipeToConfirmSlider._slideOwners--;
  }

  void _releaseClaimAfterEvent() {
    scheduleMicrotask(_releaseClaim);
  }

  double _maxTravel(double width) =>
      (width - thumbSize - inset * 2).clamp(1.0, width);

  void _onDragStart(DragStartDetails details) {
    if (!_enabled) return;
    _claim();
    _snap.stop();
    _dragging = true;
    _ticked = _progress >= swipeConfirmThreshold;
  }

  void _onDragUpdate(DragUpdateDetails details, double width) {
    if (!_enabled || !_dragging) return;
    final travel = _maxTravel(width);
    final next = (_progress + (details.primaryDelta ?? 0) / travel).clamp(0.0, 1.0);
    setState(() => _progress = next);
    if (!_ticked && next >= swipeConfirmThreshold) {
      _ticked = true;
      motionHapticSelection(context);
    } else if (next < swipeConfirmThreshold) {
      _ticked = false;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    _releaseClaimAfterEvent();
    if (!_dragging) return;
    _dragging = false;
    if (!_enabled && !_locked) return;
    if (_progress >= swipeConfirmThreshold) {
      _confirm();
    } else {
      _snapHome();
    }
  }

  void _onDragCancel() {
    _releaseClaimAfterEvent();
    _dragging = false;
    if (!_locked) _snapHome();
  }

  void _snapHome() {
    if (!mounted) return;
    if (reduceMotionOf(context) || _progress == 0) {
      setState(() {
        _progress = 0;
        _ticked = false;
      });
      return;
    }
    _snapFrom = _progress;
    _snap.forward(from: 0);
  }

  Future<void> _confirm() async {
    if (widget.onConfirmed == null || _locked) return;
    final run = ++_runId;
    setState(() {
      _locked = true;
      _progress = 1;
      _internalBusy = true;
    });
    motionHapticLight(context);
    final loading = _lockAndLoad();
    try {
      await widget.onConfirmed!.call();
      await loading;
      if (!mounted || run != _runId) return;
      setState(() => _internalBusy = false);
      if (!widget.busy) await _finishSuccess();
    } catch (_) {
      if (!mounted || run != _runId) return;
      setState(() => _internalBusy = false);
      await _resetAfterFailure();
    } finally {
      if (mounted && run == _runId && _internalBusy) {
        setState(() => _internalBusy = false);
      }
    }
  }

  Future<void> _lockAndLoad() async {
    if (!mounted) return;
    setState(() {
      _locked = true;
      _progress = 1;
      _success = false;
    });
    if (reduceMotionOf(context)) {
      _morph.value = 1;
    } else {
      await _morph.forward();
    }
  }

  Future<void> _finishSuccess() async {
    if (!mounted) return;
    final run = _runId;
    setState(() => _success = true);
    motionHapticSuccess(context);
    if (reduceMotionOf(context)) {
      _morph.value = 1;
    } else if (_morph.value < 1) {
      await _morph.forward();
    }
    if (!mounted || run != _runId) return;
    final hold = reduceMotionOf(context) ? Duration.zero : motionFluidSuccessHold;
    if (hold > Duration.zero) {
      await _hold.forward(from: 0);
    }
    if (!mounted || run != _runId || widget.busy) return;
    await _resetIdle();
  }

  Future<void> _resetAfterFailure() async {
    if (!mounted) return;
    await _resetIdle();
  }

  Future<void> _resetIdle() async {
    if (!mounted) return;
    if (reduceMotionOf(context)) {
      _morph.value = 0;
    } else {
      await _morph.reverse();
    }
    if (!mounted) return;
    setState(() {
      _locked = false;
      _success = false;
      _progress = 0;
      _ticked = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tapFallback = reduceMotionOrAccessibleOf(context);
    if (tapFallback) {
      return FluidActionButton(
        key: const Key("swipe-to-confirm-tap"),
        full: true,
        busy: _busy,
        onPressed: _enabled || _busy
            ? (widget.onConfirmed == null
                  ? null
                  : () async {
                      await widget.onConfirmed!.call();
                    })
            : null,
        child: Text(_success ? widget.successLabel : widget.label),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([_snap, _morph]),
      builder: (context, _) {
        final morph = reduceMotionOf(context)
            ? (_locked ? 1.0 : 0.0)
            : motionLuxuryCurve.transform(_morph.value);
        if (morph > 0.02) {
          return _ConfirmMorph(
            morph: morph.clamp(0.0, 1.0),
            success: _success,
            successLabel: widget.successLabel,
          );
        }
        return _Track(
          label: widget.label,
          progress: _progress,
          enabled: _enabled,
          onDragStart: _onDragStart,
          onDragUpdate: _onDragUpdate,
          onDragEnd: _onDragEnd,
          onDragCancel: _onDragCancel,
        );
      },
    );
  }
}

class _Track extends StatelessWidget {
  const _Track({
    required this.label,
    required this.progress,
    required this.enabled,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final String label;
  final double progress;
  final bool enabled;
  final GestureDragStartCallback onDragStart;
  final void Function(DragUpdateDetails details, double width) onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final VoidCallback onDragCancel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: "Swipe right to confirm",
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : 280.0;
          final travel =
              (width - SwipeToConfirmSliderState.thumbSize - SwipeToConfirmSliderState.inset * 2)
                  .clamp(1.0, width);
          final thumbLeft =
              SwipeToConfirmSliderState.inset + travel * progress;
          // Resting thumbs must not paint a trail. The fill used to span the
          // handle even at progress 0, which left a gray box around the circle.
          final fill = progress <= 0
              ? 0.0
              : (thumbLeft + SwipeToConfirmSliderState.thumbSize)
                  .clamp(0.0, width);
          final labelOpacity = (1.0 - progress * 1.15).clamp(0.0, 1.0);
          final labelLeft = (SwipeToConfirmSliderState.inset +
                  SwipeToConfirmSliderState.thumbSize +
                  SwipeToConfirmSliderState.labelGap)
              .clamp(0.0, width);
          final labelRight =
              (SwipeToConfirmSliderState.inset + SwipeToConfirmSliderState.labelGap)
                  .clamp(0.0, width);

          return Opacity(
            opacity: enabled ? 1 : 0.45,
            child: SizedBox(
              key: const Key("swipe-to-confirm"),
              height: SwipeToConfirmSliderState.trackHeight,
              width: width,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: enabled ? onDragStart : null,
                onHorizontalDragUpdate: enabled
                    ? (details) => onDragUpdate(details, width)
                    : null,
                onHorizontalDragEnd: enabled ? onDragEnd : null,
                onHorizontalDragCancel: enabled ? onDragCancel : null,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.card,
                    borderRadius: SwipeToConfirmSliderState.pillRadius,
                    border: Border.all(color: AppColors.goldDim),
                  ),
                  child: ClipRRect(
                    borderRadius: SwipeToConfirmSliderState.pillRadius,
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ClipRRect(
                            borderRadius: SwipeToConfirmSliderState.pillRadius,
                            child: SizedBox(
                              key: const Key("swipe-to-confirm-fill"),
                              width: fill,
                              height: SwipeToConfirmSliderState.trackHeight,
                              child: fill <= 0
                                  ? null
                                  : ColoredBox(
                                      color: AppColors.gold.withValues(alpha: 0.22),
                                    ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: labelLeft,
                          right: labelRight,
                          top: 0,
                          bottom: 0,
                          child: Opacity(
                            opacity: labelOpacity,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  label,
                                  key: const Key("swipe-to-confirm-label"),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: AppColors.txt,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: thumbLeft,
                          top: SwipeToConfirmSliderState.inset,
                          child: Container(
                            key: const Key("swipe-to-confirm-thumb"),
                            width: SwipeToConfirmSliderState.thumbSize,
                            height: SwipeToConfirmSliderState.thumbSize,
                            decoration: BoxDecoration(
                              color: AppColors.gold,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              LucideIcons.chevronRight,
                              size: 20,
                              color: AppColors.onGold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ConfirmMorph extends StatelessWidget {
  const _ConfirmMorph({
    required this.morph,
    required this.success,
    required this.successLabel,
  });

  final double morph;
  final bool success;
  final String successLabel;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 280.0;
        final width = maxW + (52.0 - maxW) * morph;
        return Align(
          alignment: Alignment.center,
          child: SizedBox(
            key: const Key("swipe-to-confirm-morph"),
            width: width,
            height: SwipeToConfirmSliderState.trackHeight,
            child: Material(
              color: AppColors.gold,
              shape: RoundedRectangleBorder(
                borderRadius: SwipeToConfirmSliderState.pillRadius,
              ),
              child: Center(
                child: success
                    ? Icon(
                        LucideIcons.check,
                        key: const Key("swipe-to-confirm-success"),
                        size: 22,
                        color: AppColors.onGold,
                      )
                    : SizedBox(
                        key: const Key("swipe-to-confirm-spinner"),
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.onGold,
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
