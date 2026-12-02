import "package:flutter/material.dart";

/// Was 39. Half again as big. A line that will not fit scales down on its own.
const roundDrillNameSize = 39.0 * 1.5;

/// Pure black, Coach Chris's choice for the name during a round.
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

/// The drill being worked, under the clock and above the buttons.
class RoundDrillName extends StatelessWidget {
  const RoundDrillName({super.key, required this.name, this.color = roundDrillNameColor});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final lines = balanceDrillName(name).split("\n");
    return Column(
      key: const Key("round-drill-name"),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in lines)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: Text(
              line,
              textAlign: TextAlign.center,
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: roundDrillNameSize,
                height: 1.15,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
      ],
    );
  }
}
