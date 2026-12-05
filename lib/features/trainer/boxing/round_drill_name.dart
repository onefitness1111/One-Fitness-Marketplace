import "package:flutter/material.dart";

import "../../../core/theme/app_colors.dart";

/// Bundled in pubspec. The countdown and the drill name share this face.
const bebasNeueFamily = "BebasNeue";

/// Largest the drill name may grow. A 3-letter name stays here instead of
/// filling the screen. Chosen so about [idealDrillNameCharacters] of a
/// normal name ("Heavy bag") fill the 335px content width of a 375-wide
/// phone at this size, in Bebas Neue.
const drillNameMaxSize = 72.0;

/// A comfortable small size. A longer name is allowed to go under this so
/// the whole word stays on one line instead of being cut.
const drillNameMinSize = 22.0;

/// 375 phone, 20px of padding on each side. The timer uses this width.
const timerNameContentWidth = 335.0;

/// How many characters fill [timerNameContentWidth] at [drillNameMaxSize].
///
/// Measured with Bebas Neue on the sample "Heavy bag " (a realistic mix of
/// wide and narrow letters, including the space). 13 of those fill the 335px
/// row at 72px, the largest the name is allowed to grow. A shorter name,
/// such as 3 letters, stays at 72 instead of filling the screen. A 20-letter
/// name drops to the mid-40s, and anything longer keeps shrinking so it
/// stays on one line. The builder's counter uses this number.
const idealDrillNameCharacters = 13;

/// Older name for the max size. The drill name is one line now.
const roundDrillNameSize = drillNameMaxSize;

/// White on the black timer. Kept so older call sites still compile.
const roundDrillNameColor = Color(0xFFFFFFFF);

double _textWidth(String text, double fontSize) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontFamily: bebasNeueFamily, fontSize: fontSize, height: 1),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  return painter.width;
}

/// Size that fills [maxWidth] on one line, capped at [maxFontSize].
///
/// Short names stop at the cap. Long names shrink, even under
/// [minFontSize], so the text is never wrapped and never cut mid-word.
double fitOneLineSize(
  String text,
  double maxWidth, {
  double maxFontSize = drillNameMaxSize,
  double minFontSize = drillNameMinSize,
}) {
  final clean = text.trim().isEmpty ? workWordForMeasure : text;
  if (!maxWidth.isFinite || maxWidth <= 0) return maxFontSize;
  final target = maxWidth > 16 ? maxWidth - 8 : maxWidth;
  final atMax = _textWidth(clean, maxFontSize);
  if (atMax <= 0 || atMax <= target) return maxFontSize;
  final scaled = maxFontSize * target / atMax;
  if (scaled >= minFontSize) return scaled;
  return scaled < 8 ? 8 : scaled;
}

/// Placeholder so an empty measurement still has a width. Not shown.
const workWordForMeasure = "WORK";

/// Characters of a typical name ("Heavy bag ") that fill [width] at [fontSize].
int measureIdealDrillNameCharacters({
  double width = timerNameContentWidth,
  double fontSize = drillNameMaxSize,
}) {
  const unit = "Heavy bag ";
  final unitWidth = _textWidth(unit, fontSize);
  if (unitWidth <= 0) return idealDrillNameCharacters;
  final per = unitWidth / unit.length;
  if (per <= 0) return idealDrillNameCharacters;
  return (width / per).floor();
}

/// The drill name, or REST, on exactly one line.
class OneLinePhaseWord extends StatelessWidget {
  const OneLinePhaseWord({
    super.key,
    required this.text,
    this.color = roundDrillNameColor,
    this.maxFontSize = drillNameMaxSize,
    this.minFontSize = drillNameMinSize,
    this.textAlign = TextAlign.center,
    this.textKey,
  });

  final String text;
  final Color color;
  final double maxFontSize;
  final double minFontSize;
  final TextAlign textAlign;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = fitOneLineSize(
        text,
        constraints.maxWidth,
        maxFontSize: maxFontSize,
        minFontSize: minFontSize,
      );
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: textAlign == TextAlign.left ? Alignment.centerLeft : Alignment.center,
        child: Text(
          text,
          key: textKey,
          textAlign: textAlign,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.visible,
          style: TextStyle(
            fontFamily: bebasNeueFamily,
            color: color,
            fontSize: size,
            height: 1,
          ),
        ),
      );
    });
  }
}

/// The line under a drill-name field: "Heavy bag  9 / 13".
class DrillNameCounter extends StatelessWidget {
  const DrillNameCounter({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final trimmed = text.trim();
    final count = trimmed.length;
    final over = count > idealDrillNameCharacters;
    final countLine = trimmed.isEmpty
        ? "$count / $idealDrillNameCharacters"
        : "$trimmed  $count / $idealDrillNameCharacters";
    final style = TextStyle(
      color: over ? AppColors.warning : AppColors.mute,
      fontSize: 12,
      fontWeight: FontWeight.w700,
      height: 1.3,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text(countLine, style: style),
        if (over)
          Text(
            "A bit long for the timer. It still shows, on one smaller line.",
            style: style.copyWith(fontWeight: FontWeight.w600),
          ),
      ],
    );
  }
}
