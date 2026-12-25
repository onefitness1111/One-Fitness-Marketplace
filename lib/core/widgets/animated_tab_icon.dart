import "package:flutter/material.dart";
import "../chat/unread_dot.dart";
import "../motion/motion.dart";
import "../theme/app_colors.dart";
import "../theme/text_scale.dart";

/// Icon + label pair for a bottom nav tab, with color and a gentle scale pop
/// animated in on selection — shared by ClientShell and TrainerShell so both
/// bottom bars feel identical.
class AnimatedTabIcon extends StatelessWidget {
  const AnimatedTabIcon({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    this.size = 21,
    this.showDot = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final double size;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.gold : AppColors.mute;
    final duration = motionDurationOf(context, motionLuxury);
    return clampChromeMediaQuery(
      context,
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: selected ? 1.12 : 1.0),
            duration: duration,
            curve: motionLuxuryCurve,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: color),
              duration: duration,
              curve: motionLuxuryCurve,
              builder: (context, c, _) => Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: size, color: c),
                  if (showDot)
                    const Positioned(right: -3, top: -2, child: UnreadDot()),
                ],
              ),
            ),
          ),
          const SizedBox(height: 3),
          AnimatedDefaultTextStyle(
            duration: duration,
            curve: motionLuxuryCurve,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
