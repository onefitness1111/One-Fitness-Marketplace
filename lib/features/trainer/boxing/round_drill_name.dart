import "package:flutter/material.dart";

/// Was 26. Half again as big, and allowed to use two centered lines.
const roundDrillNameSize = 39.0;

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
  const RoundDrillName({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Text(
      balanceDrillName(name),
      key: const Key("round-drill-name"),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Colors.white,
        fontSize: roundDrillNameSize,
        height: 1.15,
        fontWeight: FontWeight.w900,
      ),
    );
  }
}
