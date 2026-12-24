import "package:flutter/material.dart";
import "../motion/motion.dart";
import "../session/login_prompts.dart";
import "../theme/app_colors.dart";
import "../theme/app_theme.dart";
import "../motion/tactile_press.dart";

/// Mirrors FormPrimitives.jsx `BtnGold` — solid gold pill button.
class BtnGold extends StatelessWidget {
  const BtnGold({
    super.key,
    required this.onPressed,
    required this.child,
    this.full = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style.fontFamily;
    final button = ElevatedButton(
      onPressed: onPressed == null
          ? null
          : () {
              if (LoginPrompts.claim()) return;
              motionHapticLight(context);
              onPressed!();
            },
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.onGold,
        disabledBackgroundColor: AppColors.gold.withValues(alpha: 0.5),
        disabledForegroundColor: AppColors.onGold.withValues(alpha: 0.6),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: TextStyle(
          fontFamily: font,
          fontWeight: FontWeight.w700,
          fontSize: 14,
        ),
      ).copyWith(overlayColor: AppTheme.pressedOverlay(AppColors.pressOverlay)),
      child: _buttonLabel(child),
    );
    final scaled = TactilePress.button(child: button);
    return full ? SizedBox(width: double.infinity, child: scaled) : scaled;
  }
}

/// Mirrors FormPrimitives.jsx `BtnGhost` — outlined muted button.
class BtnGhost extends StatelessWidget {
  const BtnGhost({
    super.key,
    required this.onPressed,
    required this.child,
    this.full = false,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final font = DefaultTextStyle.of(context).style.fontFamily;
    final button = OutlinedButton(
      onPressed: onPressed == null
          ? null
          : () {
              if (LoginPrompts.claim()) return;
              motionHapticLight(context);
              onPressed!();
            },
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.mute,
        side: BorderSide(color: AppColors.line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: TextStyle(
          fontFamily: font,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ).copyWith(overlayColor: AppTheme.pressedOverlay(AppColors.pressOverlay)),
      child: _buttonLabel(child),
    );
    final scaled = TactilePress.button(child: button);
    return full ? SizedBox(width: double.infinity, child: scaled) : scaled;
  }
}

/// Lets a long label wrap onto a second line at large text sizes instead of
/// overflowing the button's width.
Widget _buttonLabel(Widget child) {
  return DefaultTextStyle.merge(
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.center,
    child: child,
  );
}
