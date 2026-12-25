import "package:flutter/material.dart";

import "../theme/app_colors.dart";
import "motion.dart";

/// Page-level loading bar used while a screen waits on its first read.
///
/// Matches the thin gold track from [ButtonToProgressBar]: 8px tall,
/// [AppColors.line] behind a [AppColors.gold] fill. The fill sweeps because
/// the wait has no step count. Reduce Motion holds a still partial fill.
class AppLoadingBar extends StatefulWidget {
  const AppLoadingBar({
    super.key,
    this.label,
    this.width = 220,
  });

  final String? label;
  final double width;

  static const barHeight = 8.0;

  @override
  State<AppLoadingBar> createState() => _AppLoadingBarState();
}

class _AppLoadingBarState extends State<AppLoadingBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _syncTicker() {
    if (reduceMotionOf(context)) {
      _c.stop();
      _c.value = 0;
      return;
    }
    if (!_c.isAnimating) _c.repeat();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = reduceMotionOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          key: const Key("app-loading-bar"),
          width: widget.width,
          height: AppLoadingBar.barHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: ColoredBox(
              color: AppColors.line,
              child: reduce
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        key: const Key("app-loading-bar-fill"),
                        widthFactor: 0.42,
                        heightFactor: 1,
                        child: ColoredBox(color: AppColors.gold),
                      ),
                    )
                  : AnimatedBuilder(
                      animation: _c,
                      builder: (context, _) {
                        return CustomPaint(
                          key: const Key("app-loading-bar-fill"),
                          painter: _SweepPainter(
                            t: motionLuxuryCurve.transform(_c.value),
                            fill: AppColors.gold,
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
        if (widget.label != null && widget.label!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            widget.label!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: AppColors.txt),
          ),
        ],
      ],
    );
  }
}

class _SweepPainter extends CustomPainter {
  const _SweepPainter({required this.t, required this.fill});

  final double t;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    const segment = 0.38;
    final start = (t * (1 + segment)) - segment;
    final left = (start.clamp(0.0, 1.0)) * size.width;
    final right = ((start + segment).clamp(0.0, 1.0)) * size.width;
    if (right <= left) return;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTRB(left, 0, right, size.height),
      const Radius.circular(99),
    );
    canvas.drawRRect(rect, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(covariant _SweepPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.fill != fill;
}

/// Centered chat wait: the shared loading bar plus the chats label.
class ChatLoading extends StatelessWidget {
  const ChatLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: AppLoadingBar(label: "Loading your chats…"),
    );
  }
}
