import "dart:math" as math;

import "package:flutter/material.dart";
import "package:flutter/scheduler.dart";

import "../session/login_prompts.dart";
import "../theme/app_colors.dart";
import "../theme/app_theme.dart";
import "motion.dart";
import "tactile_press.dart";

/// Smooth 0 → ~92% curve used when the backend does not report steps.
///
/// [elapsed] is time since the build started. The value stays under [cap]
/// until the caller drives it to 1.
double programBuildAsymptoticProgress(
  Duration elapsed, {
  double cap = 0.92,
  Duration expected = programBuildExpected,
}) {
  if (elapsed <= Duration.zero) return 0;
  final tauMs = math.max(1.0, expected.inMilliseconds * 0.38);
  final t = elapsed.inMilliseconds / tauMs;
  return (cap * (1 - math.exp(-t))).clamp(0.0, cap);
}

/// Gold pill that morphs into a thin progress track while work runs.
///
/// Idle, it matches [BtnGold] / [BtnGhost]. On [running], the label fades
/// and the pill shrinks in height and grows into a track. A percentage
/// sits on the leading edge of the fill. Failure morphs the track back
/// into a tappable button in gold warning styling.
class ButtonToProgressBar extends StatefulWidget {
  const ButtonToProgressBar({
    super.key,
    required this.onPressed,
    required this.child,
    this.running = false,
    this.failed = false,
    this.progress,
    this.startedAt,
    this.full = false,
    this.ghost = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool running;
  final bool failed;

  /// Real 0–1 progress when the caller has steps. Null uses the asymptotic curve.
  final double? progress;
  final DateTime? startedAt;
  final bool full;
  final bool ghost;

  @override
  State<ButtonToProgressBar> createState() => ButtonToProgressBarState();
}

class ButtonToProgressBarState extends State<ButtonToProgressBar>
    with TickerProviderStateMixin {
  static const buttonHeight = 44.0;
  static const barHeight = 8.0;
  static const labelSlot = 18.0;

  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: motionButtonMorph,
  );
  late final AnimationController _finish = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  Ticker? _ticker;
  Duration _tick = Duration.zero;
  Duration _elapsedAtMount = Duration.zero;
  double _heldProgress = 0;
  bool _finishing = false;
  bool _settled = false;

  /// True while the control is a track, including the finish-to-100% beat.
  bool get showingProgress =>
      widget.running || _finishing || (_morph.value > 0.5 && !_settled);

  @override
  void initState() {
    super.initState();
    _captureElapsed();
    if (widget.running) {
      _morph.value = 1;
      _startTicker();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _morph.duration = reduceMotionOf(context)
        ? Duration.zero
        : motionButtonMorph;
    _finish.duration = reduceMotionOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320);
  }

  @override
  void didUpdateWidget(covariant ButtonToProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduce = reduceMotionOf(context);
    _morph.duration = reduce ? Duration.zero : motionButtonMorph;
    _finish.duration = reduce
        ? Duration.zero
        : const Duration(milliseconds: 320);

    if (widget.running && !oldWidget.running) {
      _settled = false;
      _finishing = false;
      _finish.value = 0;
      _heldProgress = 0;
      _captureElapsed();
      _startTicker();
      if (reduce) {
        _morph.value = 1;
      } else {
        _morph.forward(from: 0);
      }
    } else if (!widget.running && oldWidget.running) {
      if (widget.failed) {
        _recover(reduce);
      } else {
        _beginFinish(reduce);
      }
    } else if (widget.failed && !oldWidget.failed && !widget.running) {
      _recover(reduce);
    }

    if (widget.startedAt != oldWidget.startedAt && widget.running) {
      _captureElapsed();
    }
  }

  @override
  void dispose() {
    _stopTicker();
    _morph.dispose();
    _finish.dispose();
    super.dispose();
  }

  void _captureElapsed() {
    final started = widget.startedAt;
    if (started == null) {
      _elapsedAtMount = Duration.zero;
    } else {
      final delta = DateTime.now().difference(started);
      _elapsedAtMount = delta.isNegative ? Duration.zero : delta;
    }
    _tick = Duration.zero;
  }

  void _startTicker() {
    _ticker ??= createTicker((elapsed) {
      _tick = elapsed;
      if (mounted) setState(() {});
    });
    if (!_ticker!.isActive) _ticker!.start();
  }

  void _stopTicker() {
    _ticker?.stop();
  }

  void _recover(bool reduce) {
    _stopTicker();
    _finishing = false;
    _settled = true;
    _finish.value = 0;
    if (reduce) {
      _morph.value = 0;
    } else {
      _morph.reverse();
    }
  }

  Future<void> _beginFinish(bool reduce) async {
    _heldProgress = _liveProgress();
    _finishing = true;
    _stopTicker();
    if (reduce) {
      _finish.value = 1;
    } else {
      await _finish.forward(from: 0);
    }
    if (!mounted) return;
    setState(() {
      _finishing = false;
      _settled = true;
    });
    if (!reduce) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }
    if (!mounted || widget.running || widget.failed) return;
    if (reduce) {
      _morph.value = 0;
    } else {
      await _morph.reverse();
    }
  }

  double _liveProgress() {
    if (widget.progress != null) return widget.progress!.clamp(0.0, 1.0);
    return programBuildAsymptoticProgress(_elapsedAtMount + _tick);
  }

  double _currentProgress() {
    if (_finishing ||
        (_settled &&
            !widget.failed &&
            _finish.value >= 1 &&
            _morph.value > 0)) {
      if (_finish.value >= 1) return 1;
      return _heldProgress +
          (1 - _heldProgress) * Curves.easeOutCubic.transform(_finish.value);
    }
    if (!widget.running && _morph.value == 0) return 0;
    return _liveProgress();
  }

  double _morphT(bool reduce) {
    if (reduce) {
      if (widget.running || _finishing) return 1;
      if (_settled &&
          !widget.failed &&
          _finish.value >= 1 &&
          widget.running == false &&
          _morph.value > 0) {
        return _morph.value;
      }
      return _morph.value;
    }
    final t = _morph.value;
    // easeOutBack overshoot, kept in a spring-like band.
    return Curves.easeOutBack.transform(t).clamp(0.0, 1.08);
  }

  void _tap() {
    if (widget.onPressed == null ||
        widget.running ||
        _finishing ||
        _morph.value > 0.5) {
      return;
    }
    if (LoginPrompts.claim()) return;
    motionHapticLight(context);
    widget.onPressed!();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_morph, _finish]),
      builder: (context, _) {
        final progress = _currentProgress();
        final percent = (progress * 100).round().clamp(0, 100);
        final raw = _morphT(reduce);
        final morph = raw.clamp(0.0, 1.0);
        final warning = widget.failed && morph < 0.85;
        final height = buttonHeight + (barHeight - buttonHeight) * morph;
        final radius = 10.0 + 89.0 * morph;
        final labelOpacity = (1.0 - morph * 1.8).clamp(0.0, 1.0);
        final barOpacity = ((morph - 0.28) / 0.72).clamp(0.0, 1.0);
        final trackVisible = widget.running || _finishing || morph > 0.02;

        final fill = warning
            ? AppColors.gold.withValues(alpha: 0.16)
            : (widget.ghost && morph < 0.5
                  ? Colors.transparent
                  : AppColors.gold);
        final border = warning || morph >= 0.5
            ? AppColors.gold
            : (widget.ghost ? AppColors.line : AppColors.gold);
        final fg = warning
            ? AppColors.txt
            : (widget.ghost && morph < 0.5 ? AppColors.mute : AppColors.onGold);

        return LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 280.0;
            return SizedBox(
              width: widget.full || trackVisible ? maxW : null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: trackVisible ? labelSlot : 0,
                    child: barOpacity <= 0
                        ? const SizedBox.shrink()
                        : _PercentLabel(
                            percent: percent,
                            progress: progress,
                            opacity: barOpacity,
                          ),
                  ),
                  Align(
                    alignment: Alignment.center,
                    child: SizedBox(
                      width: trackVisible ? maxW : null,
                      height: height,
                      child: TactilePress.button(
                        enabled:
                            !(widget.running ||
                                _finishing ||
                                morph > 0.5 ||
                                widget.onPressed == null),
                        pulseRadius: BorderRadius.circular(radius),
                        child: Material(
                          key: const Key("button-to-progress"),
                          color: trackVisible && morph >= 0.5
                              ? AppColors.line
                              : fill,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(radius),
                            side: BorderSide(color: border),
                          ),
                          child: InkWell(
                            onTap: widget.running || _finishing || morph > 0.5
                                ? null
                                : (widget.onPressed == null ? null : _tap),
                            customBorder: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(radius),
                            ),
                            overlayColor: AppTheme.pressedOverlay(
                              AppColors.pressOverlay,
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (barOpacity > 0)
                                  Opacity(
                                    opacity: barOpacity,
                                    child: _TrackFill(progress: progress),
                                  ),
                                if (labelOpacity > 0.02)
                                  Opacity(
                                    opacity: labelOpacity,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      child: Center(
                                        child: DefaultTextStyle(
                                          style: TextStyle(
                                            fontFamily: DefaultTextStyle.of(
                                              context,
                                            ).style.fontFamily,
                                            fontWeight: widget.ghost
                                                ? FontWeight.w600
                                                : FontWeight.w700,
                                            fontSize: 14,
                                            color: fg,
                                          ),
                                          child: IconTheme(
                                            data: IconThemeData(
                                              color: fg,
                                              size: 16,
                                            ),
                                            child: widget.child,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _PercentLabel extends StatelessWidget {
  const _PercentLabel({
    required this.percent,
    required this.progress,
    required this.opacity,
  });

  final int percent;
  final double progress;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const labelW = 40.0;
          final width = constraints.maxWidth;
          final leading = (width * progress).clamp(0.0, width);
          final left = (leading - labelW / 2)
              .clamp(0.0, math.max(0.0, width - labelW))
              .toDouble();
          return Stack(
            children: [
              Positioned(
                left: left,
                top: 0,
                width: labelW,
                child: Text(
                  "$percent%",
                  key: const Key("button-to-progress-percent"),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.gold,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TrackFill extends StatelessWidget {
  const _TrackFill({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: ColoredBox(
        color: AppColors.line,
        child: Align(
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            key: const Key("button-to-progress-fill"),
            widthFactor: progress.clamp(0.0, 1.0),
            heightFactor: 1,
            child: ColoredBox(color: AppColors.gold),
          ),
        ),
      ),
    );
  }
}
