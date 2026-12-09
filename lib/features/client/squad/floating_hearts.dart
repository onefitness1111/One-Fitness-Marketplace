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
  int _slot = 0;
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
    final slot = _slot;
    _salt++;
    _slot = (_slot + 1) % 4;
    // Spread across the right quarter. The jitter is stable per burst so a
    // test can still watch one heart rise, and two likes do not share a spot.
    final jitter = (((burst * 37) % 29) - 14).toDouble();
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
        slot: slot,
        jitter: jitter,
        // Trail hearts sit to the right of the name (a smaller right inset)
        // and a little above it, so they never cross the letters.
        satellite: i == 0 ? 0 : -(20.0 + (i * 16)),
        lift: i == 0 ? 0 : 34.0 + ((i % 3) * 20),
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
    final width = MediaQuery.sizeOf(context).width;
    final band = width * 0.25;
    final column = floater.slot % 2;
    final wobble = floater.reduce
        ? 0.0
        : math.sin((t * math.pi * 2) + floater.slot) * 6;
    final rise = floater.reduce ? 64.0 : 210.0;
    final scale = floater.reduce ? 1.0 : 0.92 + (0.14 * math.sin(t * math.pi));
    final opacity = t < 0.12
        ? 0.55 + (0.45 * (t / 0.12))
        : (1 - ((t - 0.12) / 0.88)).clamp(0.0, 1.0);
    // Right quarter of the chat, plus a vertical step per heart already
    // on screen, so two names never share the same spot.
    final right = (20.0 + (column * 54) + (floater.jitter * 0.35) + floater.satellite + wobble)
        .clamp(16.0, band);
    final bottom =
        20.0 + (floater.slot * (floater.reduce ? 48.0 : 108.0)) + floater.lift + (t * rise);
    return Positioned(
      right: right,
      bottom: bottom,
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomCenter,
            child: floater.showLabel
                ? _labeled(floater.label)
                : _glowHeart(15),
          ),
        ),
      ),
    );
  }

  Widget _labeled(String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _glowHeart(22),
        const SizedBox(width: 6),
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
      ],
    );
  }

  Widget _glowHeart(double size) {
    return Icon(
      Icons.favorite,
      color: Colors.white,
      size: size,
      shadows: size < 20
          ? null
          : [Shadow(color: Colors.white.withValues(alpha: 0.55), blurRadius: 4)],
    );
  }
}

class _Floater {
  _Floater({
    required this.label,
    required this.showLabel,
    required this.slot,
    required this.jitter,
    required this.satellite,
    required this.lift,
    required this.reduce,
    required this.controller,
  });

  final String label;
  final bool showLabel;
  final int slot;
  final double jitter;
  final double satellite;
  final double lift;
  final bool reduce;
  final AnimationController controller;
}
