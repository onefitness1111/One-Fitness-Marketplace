import "dart:async";


import "package:flutter/material.dart";
import "package:lucide_flutter/lucide_flutter.dart";

import "../session/login_prompts.dart";
import "../theme/app_colors.dart";
import "../theme/app_theme.dart";
import "../widgets/app_buttons.dart";
import "motion.dart";
import "tactile_press.dart";

/// Visual phases for [FluidActionButton].
enum FluidActionPhase { idle, loading, success, error }

/// Gold (or ghost) pill that morphs through idle → loading → success.
///
/// Idle matches [BtnGold] / [BtnGhost], including [TactilePress]. Loading
/// shrinks the pill into a compact spinner. Success holds a check, fires a
/// light haptic, then settles. Failure returns to idle with gold warning
/// styling — never red.
class FluidActionButton extends StatefulWidget {
  const FluidActionButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.full = false,
    this.ghost = false,
    this.busy = false,
    this.failed = false,
    this.successHold = motionFluidSuccessHold,
  });

  /// Sync or async. A thrown error, or [failed] flipping true after [busy],
  /// returns the control to idle.
  final FutureOr<void> Function()? onPressed;
  final Widget child;
  final bool full;
  final bool ghost;

  /// Parent-driven busy flag, for screens that already track `_saving`.
  final bool busy;
  final bool failed;
  final Duration successHold;

  @override
  State<FluidActionButton> createState() => FluidActionButtonState();
}

class FluidActionButtonState extends State<FluidActionButton>
    with TickerProviderStateMixin {
  static const idleHeight = 44.0;
  static const compactSize = 44.0;

  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: motionFluidButton,
  );
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: motionFluidSuccessHold,
  );

  FluidActionPhase _phase = FluidActionPhase.idle;
  bool _internalBusy = false;
  bool _holdSuccess = false;
  int _runId = 0;

  FluidActionPhase get phase => _phase;

  bool get _busy => widget.busy || _internalBusy;

  @override
  void initState() {
    super.initState();
    if (widget.busy) {
      _phase = FluidActionPhase.loading;
      _morph.value = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _morph.duration = motionDurationOf(context, motionFluidButton);
    _hold.duration = motionDurationOf(context, widget.successHold);
  }

  @override
  void didUpdateWidget(covariant FluidActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _morph.duration = motionDurationOf(context, motionFluidButton);
    _hold.duration = motionDurationOf(context, widget.successHold);

    if (widget.busy && !oldWidget.busy) {
      _enterLoading();
    } else if (!widget.busy && oldWidget.busy && !_internalBusy) {
      if (widget.failed) {
        _enterError();
      } else {
        _enterSuccess();
      }
    } else if (widget.failed && !oldWidget.failed && !_busy) {
      _enterError();
    }
  }

  @override
  void dispose() {
    _runId++;
    _morph.dispose();
    _hold.dispose();
    super.dispose();
  }

  Future<void> _handleTap() async {
    if (widget.onPressed == null || _busy || _holdSuccess) return;
    if (_phase == FluidActionPhase.loading || _phase == FluidActionPhase.success) {
      return;
    }
    // Idle gold/ghost buttons already claim the login prompt and tick.
    // The gold warning outline does not, so claim here as well.
    if (_phase == FluidActionPhase.error && LoginPrompts.claim()) return;

    final result = widget.onPressed!.call();
    // Sync taps (validation, navigation) stay idle. Morph only when the
    // action is actually in flight.
    if (result is! Future) {
      if (_phase == FluidActionPhase.error && mounted) {
        setState(() => _phase = FluidActionPhase.idle);
      }
      return;
    }

    final run = ++_runId;
    setState(() => _internalBusy = true);
    _enterLoading();
    try {
      await result;
      if (!mounted || run != _runId) return;
      if (mounted && run == _runId) {
        setState(() => _internalBusy = false);
      }
      if (widget.failed) {
        _enterError();
      } else if (!widget.busy) {
        await _enterSuccess();
      }
    } catch (_) {
      if (!mounted || run != _runId) return;
      setState(() => _internalBusy = false);
      _enterError();
    } finally {
      if (mounted && run == _runId && _internalBusy) {
        setState(() => _internalBusy = false);
      }
    }
  }

  void _enterLoading() {
    if (!mounted) return;
    setState(() {
      _phase = FluidActionPhase.loading;
      _holdSuccess = false;
    });
    if (reduceMotionOf(context)) {
      _morph.value = 1;
    } else {
      _morph.forward();
    }
  }

  Future<void> _enterSuccess() async {
    if (!mounted) return;
    final run = _runId;
    setState(() {
      _phase = FluidActionPhase.success;
      _holdSuccess = true;
    });
    motionHapticSuccess(context);
    if (reduceMotionOf(context)) {
      _morph.value = 1;
    } else {
      await _morph.forward();
    }
    if (!mounted || run != _runId) return;
    final hold = reduceMotionOf(context) ? Duration.zero : widget.successHold;
    if (hold > Duration.zero) {
      await _hold.forward(from: 0);
    }
    if (!mounted || run != _runId || _busy) return;
    await _settleIdle();
  }

  void _enterError() {
    if (!mounted) return;
    setState(() {
      _phase = FluidActionPhase.error;
      _holdSuccess = false;
    });
    _settleIdle();
  }

  Future<void> _settleIdle() async {
    if (!mounted) return;
    if (reduceMotionOf(context)) {
      _morph.value = 0;
    } else {
      await _morph.reverse();
    }
    if (!mounted) return;
    setState(() {
      _phase = (_phase == FluidActionPhase.error || widget.failed)
          ? FluidActionPhase.error
          : FluidActionPhase.idle;
      _holdSuccess = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    return AnimatedBuilder(
      animation: _morph,
      builder: (context, _) {
        final t = reduce
            ? (_phase == FluidActionPhase.idle || _phase == FluidActionPhase.error
                  ? 0.0
                  : 1.0)
            : motionLuxuryCurve.transform(_morph.value);
        final idle = t < 0.02 &&
            (_phase == FluidActionPhase.idle || _phase == FluidActionPhase.error);
        if (idle) {
          return _IdleButton(
            full: widget.full,
            ghost: widget.ghost,
            warning: _phase == FluidActionPhase.error || widget.failed,
            onPressed: widget.onPressed == null ? null : _handleTap,
            child: widget.child,
          );
        }
        return _MorphingPill(
          t: t.clamp(0.0, 1.0),
          full: widget.full,
          ghost: widget.ghost,
          phase: _phase,
          child: widget.child,
        );
      },
    );
  }
}

class _IdleButton extends StatelessWidget {
  const _IdleButton({
    required this.full,
    required this.ghost,
    required this.warning,
    required this.onPressed,
    required this.child,
  });

  final bool full;
  final bool ghost;
  final bool warning;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!warning) {
      return ghost
          ? BtnGhost(onPressed: onPressed, full: full, child: child)
          : BtnGold(onPressed: onPressed, full: full, child: child);
    }

    final font = DefaultTextStyle.of(context).style.fontFamily;
    final button = OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.txt,
        backgroundColor: AppColors.gold.withValues(alpha: 0.16),
        side: BorderSide(color: AppColors.gold),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: TextStyle(
          fontFamily: font,
          fontWeight: FontWeight.w700,
          fontSize: 14,
        ),
      ).copyWith(overlayColor: AppTheme.pressedOverlay(AppColors.pressOverlay)),
      child: child,
    );
    final scaled = TactilePress.button(child: button);
    return full ? SizedBox(width: double.infinity, child: scaled) : scaled;
  }
}

class _MorphingPill extends StatelessWidget {
  const _MorphingPill({
    required this.t,
    required this.full,
    required this.ghost,
    required this.phase,
    required this.child,
  });

  final double t;
  final bool full;
  final bool ghost;
  final FluidActionPhase phase;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 220.0;
        final idleW = full || constraints.maxWidth.isFinite ? maxW : 160.0;
        final width = idleW + (FluidActionButtonState.compactSize - idleW) * t;
        final radius = 10.0 + 12.0 * t;
        final labelOpacity = (1.0 - t * 1.8).clamp(0.0, 1.0);
        final markOpacity = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
        final fill = ghost && t < 0.45
            ? Colors.transparent
            : AppColors.gold;
        final fg = ghost && t < 0.45 ? AppColors.mute : AppColors.onGold;

        return Align(
          alignment: Alignment.center,
          child: SizedBox(
            key: const Key("fluid-action-button"),
            width: width,
            height: FluidActionButtonState.idleHeight,
            child: Material(
              color: fill,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius),
                side: BorderSide(
                  color: ghost && t < 0.45 ? AppColors.line : AppColors.gold,
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (labelOpacity > 0.02)
                    Opacity(
                      opacity: labelOpacity,
                      child: Center(
                        child: DefaultTextStyle(
                          style: TextStyle(
                            fontFamily: DefaultTextStyle.of(context)
                                .style
                                .fontFamily,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: fg,
                          ),
                          child: IconTheme(
                            data: IconThemeData(color: fg, size: 16),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  if (markOpacity > 0)
                    Opacity(
                      opacity: markOpacity,
                      child: Center(
                        child: phase == FluidActionPhase.success
                            ? Icon(
                                LucideIcons.check,
                                key: const Key("fluid-action-success"),
                                size: 20,
                                color: AppColors.onGold,
                              )
                            : SizedBox(
                                key: const Key("fluid-action-spinner"),
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.onGold,
                                ),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
