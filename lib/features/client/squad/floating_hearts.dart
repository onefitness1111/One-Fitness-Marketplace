import "dart:math" as math;

import "package:flutter/material.dart";

import "../../../core/motion/motion.dart";
import "../../../core/theme/app_colors.dart";
import "../../../data/models/squad_chat_like.dart";

/// Hearts that rise from the bottom-right of a squad chat.
///
/// Several small hearts leave per like, with a name pill on the first
/// one ("Marcus ❤", "Coach Chris ❤"). Later likes keep their own hearts,
/// so a run of likes stacks the way a live video does. Reduce Motion
/// uses two hearts, no wobble, and a shorter rise.
class FloatingHeartOverlay extends StatefulWidget {
  const FloatingHeartOverlay({super.key});

  @override
  State<FloatingHeartOverlay> createState() => FloatingHeartOverlayState();
}

class FloatingHeartOverlayState extends State<FloatingHeartOverlay>
    with TickerProviderStateMixin {
  final List<_Floater> _floaters = [];
  int _salt = 0;
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = reduceMotionOf(context);
  }

  /// Starts one burst. [label] is passed through [safeLikeLabel].
  void spawn(String label) {
    if (!mounted) return;
    final safe = safeLikeLabel(label);
    final count = heartCountForLike(reduceMotion: _reduce, salt: _salt);
    final burst = _salt;
    _salt++;
    for (var i = 0; i < count; i++) {
      final salt = burst + i;
      final controller = AnimationController(
        vsync: this,
        duration: Duration(
          milliseconds: heartDurationMs(reduceMotion: _reduce, salt: salt),
        ),
      );
      final floater = _Floater(
        label: safe,
        showLabel: i == 0,
        lane: salt % 4,
        reduce: _reduce,
        controller: controller,
      );
      controller.addStatusListener((status) {
        if (status != AnimationStatus.completed || !mounted) return;
        setState(() => _floaters.remove(floater));
        controller.dispose();
      });
      controller.addListener(() {
        if (mounted) setState(() {});
      });
      _floaters.add(floater);
      final delay = _reduce ? Duration.zero : Duration(milliseconds: i * 90);
      if (delay == Duration.zero) {
        controller.forward();
      } else {
        Future<void>.delayed(delay, () {
          if (!mounted || !_floaters.contains(floater)) return;
          controller.forward();
        });
      }
    }
    while (_floaters.length > 36) {
      final dropped = _floaters.removeAt(0);
      dropped.controller.dispose();
    }
    setState(() {});
  }

  @override
  void dispose() {
    for (final floater in _floaters) {
      floater.controller.dispose();
    }
    _floaters.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [for (final floater in _floaters) _place(floater)]);
  }

  Widget _place(_Floater floater) {
    final t = floater.controller.value.clamp(0.0, 1.0);
    final wobble = floater.reduce
        ? 0.0
        : math.sin((t * math.pi * 3) + floater.lane) * 14;
    final rise = floater.reduce ? 72.0 : 250.0;
    final scale = floater.reduce ? 1.0 : 0.55 + (0.55 * math.sin(t * math.pi));
    final opacity = t < 0.12
        ? 0.4 + (0.6 * (t / 0.12))
        : (1 - ((t - 0.12) / 0.88)).clamp(0.0, 1.0);
    return Positioned(
      right: 16 + (floater.lane * 18) + wobble,
      bottom: 36 + (t * rise),
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomRight,
            child: floater.showLabel ? _labeled(floater.label) : _glowHeart(16),
          ),
        ),
      ),
    );
  }

  Widget _labeled(String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xF0161617),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.gold),
          ),
          child: Text(
            "$label \u2764",
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(width: 6),
        _glowHeart(20),
      ],
    );
  }

  Widget _glowHeart(double size) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.white.withValues(alpha: 0.55),
            blurRadius: 10,
            spreadRadius: 0.5,
          ),
        ],
      ),
      child: Icon(Icons.favorite, color: Colors.white, size: size),
    );
  }
}

class _Floater {
  _Floater({
    required this.label,
    required this.showLabel,
    required this.lane,
    required this.reduce,
    required this.controller,
  });

  final String label;
  final bool showLabel;
  final int lane;
  final bool reduce;
  final AnimationController controller;
}
