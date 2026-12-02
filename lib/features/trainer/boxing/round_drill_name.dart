import "package:flutter/material.dart";

/// Bundled in pubspec. The countdown and the drill name share this face.
const bebasNeueFamily = "BebasNeue";

/// Largest size in the 40–48 range at which "Power Punches" stays on one
/// line in the 335px content width of a 375-wide phone. At 48 it is about
/// 241px wide, so it fits with room to spare.
const roundDrillNameSize = 48.0;

/// Pure black during a round. The break screen passes white instead.
const roundDrillNameColor = Color(0xFF000000);

/// A line break near the middle, on a word, so two lines stay even.
String balanceDrillName(String name) {
  final words = name.trim().split(RegExp(r"\s+")).where((word) => word.isNotEmpty).toList();
  if (words.length < 2) return name.trim();
  var best = 1;
  var bestDiff = 1 << 30;
  for (var i = 1; i < words.length; i++) {
    final left = words.take(i).join(" ").length;
    final right = words.skip(i).join(" ").length;
    final diff = (left - right).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      best = i;
    }
  }
  return "${words.take(best).join(" ")}\n${words.skip(best).join(" ")}";
}

bool _nameFits(String text, double maxWidth, double size, {required int maxLines}) {
  if (!maxWidth.isFinite || maxWidth <= 0) return true;
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontFamily: bebasNeueFamily, fontSize: size, height: 1),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
    maxLines: maxLines,
  )..layout(maxWidth: maxWidth);
  if (painter.didExceedMaxLines) return false;
  for (final line in painter.computeLineMetrics()) {
    if (line.width > maxWidth + 0.5) return false;
  }
  return true;
}

/// Full size when two lines fit. Otherwise the largest size that does.
double fitDrillNameSize(String text, double maxWidth) {
  if (_nameFits(text, maxWidth, roundDrillNameSize, maxLines: 2)) return roundDrillNameSize;
  var low = 12.0;
  var high = roundDrillNameSize;
  for (var i = 0; i < 12; i++) {
    final mid = (low + high) / 2;
    if (_nameFits(text, maxWidth, mid, maxLines: 2)) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return low;
}

/// The drill being worked, under the clock and above the buttons.
class RoundDrillName extends StatelessWidget {
  const RoundDrillName({super.key, required this.name, this.color = roundDrillNameColor});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final oneLine = _nameFits(name, width, roundDrillNameSize, maxLines: 1);
      final shown = oneLine ? name : balanceDrillName(name);
      final size = oneLine ? roundDrillNameSize : fitDrillNameSize(shown, width);
      return Text(
        shown,
        key: const Key("round-drill-name"),
        textAlign: TextAlign.center,
        maxLines: 2,
        style: TextStyle(
          fontFamily: bebasNeueFamily,
          color: color,
          fontSize: size,
          height: 1,
        ),
      );
    });
  }
}
