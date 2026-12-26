import "dart:async";

import "package:flutter/material.dart";

import "../../core/motion/motion.dart";
import "../../core/theme/app_colors.dart";
import "../../core/utils/rest_clock.dart";

/// Between-set rest countdown. Uses the prescribed rest, a calm gold
/// warning when time is up, and the shared motion kit.
class RestCountdownBanner extends StatefulWidget {
  const RestCountdownBanner({
    super.key,
    required this.seconds,
    this.onFinished,
    this.onSkip,
  });

  final int seconds;
  final VoidCallback? onFinished;
  final VoidCallback? onSkip;

  @override
  State<RestCountdownBanner> createState() => _RestCountdownBannerState();
}

class _RestCountdownBannerState extends State<RestCountdownBanner> {
  Timer? _tick;
  late int _left;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _left = widget.seconds;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  @override
  void didUpdateWidget(covariant RestCountdownBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seconds != widget.seconds) {
      _tick?.cancel();
      _done = false;
      _left = widget.seconds;
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    if (_left <= 1) {
      _tick?.cancel();
      setState(() {
        _left = 0;
        _done = true;
      });
      motionHapticMedium(context);
      widget.onFinished?.call();
      return;
    }
    setState(() => _left -= 1);
    if (_left <= 3) motionHapticLight(context);
  }

  @override
  Widget build(BuildContext context) {
    final gold = AppColors.statusYellow;
    return AnimatedContainer(
      key: const Key("rest-countdown-banner"),
      duration: motionDurationOf(context, motionLuxury),
      curve: motionLuxuryCurve,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: gold.withValues(alpha: _done ? 0.85 : 0.45)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.timer_outlined, size: 16, color: gold),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _done ? "Rest complete" : "Rest ${formatRestClock(_left)}",
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: gold,
              ),
            ),
          ),
          TextButton(
            key: const Key("rest-countdown-skip"),
            onPressed: widget.onSkip,
            child: Text("Skip", style: TextStyle(color: AppColors.txt, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
