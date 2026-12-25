import "plate_math.dart";
import "weight_logging_prefs.dart";

/// Copy for the tap-to-load sheet. Barbells always accumulate total bar
/// weight. Bilateral dumbbells show each bell and the pair total.
/// Single-dumbbell lifts show the one implement.
class LoadBreakdown {
  const LoadBreakdown({
    required this.title,
    required this.subtitle,
    required this.body,
  });

  final String title;
  final String subtitle;
  final String body;
}

LoadBreakdown? loadBreakdownFor({
  required LoadKind kind,
  required double? totalLbs,
  required WeightLoggingPrefs prefs,
}) {
  if (kind == LoadKind.barbell) {
    return barbellLoadBreakdown(totalLbs: totalLbs, kg: prefs.unit == WeightUnit.kg);
  }
  if (kind == LoadKind.bilateralDumbbell) {
    return dumbbellLoadBreakdown(totalLbs: totalLbs, kg: prefs.unit == WeightUnit.kg);
  }
  if (kind == LoadKind.singleDumbbell) {
    return singleDumbbellLoadBreakdown(totalLbs: totalLbs, kg: prefs.unit == WeightUnit.kg);
  }
  return null;
}

LoadBreakdown barbellLoadBreakdown({required double? totalLbs, required bool kg}) {
  final plan = totalLbs == null ? null : platesPerSide(totalLbs);
  final plateList = kg
      ? "45 lb bar (20.4 kg). Plates: 45 lb / 20.4 kg, 25 lb / 11.3 kg, 10 lb / 4.5 kg, 5 lb / 2.3 kg, 2.5 lb / 1.1 kg."
      : "45 lb bar. Plates: 45, 25, 10, 5, 2.5.";
  return LoadBreakdown(
    title: "Plates per side",
    subtitle: plateList,
    body: plan?.labelFor(kg: kg) ?? "Enter a weight first.",
  );
}

LoadBreakdown dumbbellLoadBreakdown({required double? totalLbs, required bool kg}) {
  if (totalLbs == null || totalLbs <= 0) {
    return const LoadBreakdown(
      title: "Dumbbells",
      subtitle: "Two dumbbells lifted together.",
      body: "Enter a weight first.",
    );
  }
  final eachLb = totalLbs / 2;
  final unit = kg ? WeightUnit.kg : WeightUnit.lbs;
  final each = formatLoggedWeight(kg ? lbsToKg(eachLb) : eachLb, unit: unit);
  final total = formatLoggedWeight(kg ? lbsToKg(totalLbs) : totalLbs, unit: unit);
  final suffix = kg ? "kg" : "lb";
  return LoadBreakdown(
    title: "Dumbbells",
    subtitle: "Two dumbbells lifted together.",
    body: "Per dumbbell: $each $suffix each ($total $suffix total)",
  );
}

LoadBreakdown singleDumbbellLoadBreakdown({required double? totalLbs, required bool kg}) {
  if (totalLbs == null || totalLbs <= 0) {
    return const LoadBreakdown(
      title: "Dumbbell",
      subtitle: "One dumbbell.",
      body: "Enter a weight first.",
    );
  }
  final unit = kg ? WeightUnit.kg : WeightUnit.lbs;
  final shown = formatLoggedWeight(kg ? lbsToKg(totalLbs) : totalLbs, unit: unit);
  final suffix = kg ? "kg" : "lb";
  return LoadBreakdown(
    title: "Dumbbell",
    subtitle: "One dumbbell.",
    body: "Dumbbell: $shown $suffix",
  );
}
