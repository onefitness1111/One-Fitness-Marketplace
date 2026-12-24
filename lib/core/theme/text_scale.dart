import "package:flutter/material.dart";

/// Body text still grows for low-vision readers. iOS Accessibility sizes
/// (about 2.0x–3.0x) are capped so phone layouts stay usable.
const double kAppMinTextScale = 1.0;
const double kAppMaxTextScale = 1.35;

/// Bottom tabs, pills, and other tight chrome stay closer to the designed size.
const double kChromeMaxTextScale = 1.1;

/// True when body text is meaningfully larger than the default 1.0x size.
bool isLargeText(BuildContext context) {
  return MediaQuery.textScalerOf(context).scale(14) / 14 > 1.15;
}

/// Clamps the ambient scaler into the range the app layouts are built for.
TextScaler clampAppTextScaler(TextScaler scaler) {
  return scaler.clamp(
    minScaleFactor: kAppMinTextScale,
    maxScaleFactor: kAppMaxTextScale,
  );
}

/// Compact chrome scaler: never larger than [kChromeMaxTextScale].
TextScaler clampChromeTextScaler(BuildContext context) {
  return MediaQuery.textScalerOf(context).clamp(
    maxScaleFactor: kChromeMaxTextScale,
  );
}

/// Rebuilds [child] with the app-wide text-scale clamp.
Widget clampAppMediaQuery(BuildContext context, Widget child) {
  final media = MediaQuery.of(context);
  return MediaQuery(
    data: media.copyWith(textScaler: clampAppTextScaler(media.textScaler)),
    child: child,
  );
}

/// Rebuilds [child] with compact-chrome text scaling.
Widget clampChromeMediaQuery(BuildContext context, Widget child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: clampChromeTextScaler(context)),
    child: child,
  );
}

/// Title on the left, badge or status on the right. At large text sizes the
/// trailing piece stacks under the title so the name can wrap on word
/// boundaries instead of truncating.
class AdaptiveTitleTrail extends StatelessWidget {
  const AdaptiveTitleTrail({
    super.key,
    required this.title,
    required this.trail,
    this.gap = 8,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final Widget title;
  final Widget trail;
  final double gap;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          SizedBox(height: gap),
          trail,
        ],
      );
    }
    return Row(
      crossAxisAlignment: crossAxisAlignment,
      children: [
        Expanded(child: title),
        SizedBox(width: gap),
        trail,
      ],
    );
  }
}
