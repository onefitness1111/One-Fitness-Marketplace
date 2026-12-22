import "package:flutter/material.dart";
import "../theme/app_colors.dart";
import "../motion/tactile_press.dart";
import "tap_highlight.dart";

/// Mirrors the web app's `card()` style helper (lib/helpers.js):
/// CARD background, LINE border, 12px radius, 14px padding, 12px bottom margin.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.borderColor,
    this.margin = defaultMargin,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.onTapFrom,
  });

  /// Outer corner. A swipe action behind this card clips to the same radius.
  static const radius = BorderRadius.all(Radius.circular(12));

  /// Gap under the card. A swipe action behind this card is inset by the
  /// same amount so it is not taller than the painted card.
  static const defaultMargin = EdgeInsets.only(bottom: 12);

  final Widget child;
  final Color? borderColor;
  final EdgeInsets margin;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  /// Card tap that receives this card's context, for a morph that has to
  /// start from the card's rectangle.
  final void Function(BuildContext context)? onTapFrom;

  @override
  Widget build(BuildContext context) {
    final content = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: borderColor ?? AppColors.line),
        borderRadius: radius,
      ),
      child: child,
    );
    if (onTap == null && onTapFrom == null) return content;
    return TactilePress.card(
      child: TapHighlight(
        onTap: onTap,
        onTapFrom: onTapFrom,
        behavior: HitTestBehavior.opaque,
        borderRadius: radius,
        scaleOnPress: false,
        child: content,
      ),
    );
  }
}
