import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/load_breakdown.dart";
import "package:onefitness/core/utils/plate_math.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
  });

  test("defaults stay lbs, total bar weight, and total dumbbell weight", () {
    const prefs = WeightLoggingPrefs();
    expect(prefs.unit, WeightUnit.lbs);
    expect(prefs.barbell, BarbellLogMode.totalIncludingBar);
    expect(prefs.dumbbell, DumbbellLogMode.totalWeight);
    expect(prefs.unitLabel, "lbs");
  });

  test("prefs persist locally until they change", () async {
    final store = WeightLoggingStore();
    await store.load();
    expect(store.prefs, const WeightLoggingPrefs());

    await store.save(
      const WeightLoggingPrefs(
        unit: WeightUnit.kg,
        barbell: BarbellLogMode.addedToBar,
        dumbbell: DumbbellLogMode.perDumbbell,
      ),
    );

    final again = WeightLoggingStore();
    await again.load();
    expect(again.prefs.unit, WeightUnit.kg);
    expect(again.prefs.barbell, BarbellLogMode.addedToBar);
    expect(again.prefs.dumbbell, DumbbellLogMode.perDumbbell);
  });

  test("kg entries convert to canonical pounds and back", () {
    const kg = WeightLoggingPrefs(unit: WeightUnit.kg);
    final stored = enteredToCanonicalLbs(entered: 60, prefs: kg, kind: LoadKind.other);
    expect(stored, closeTo(60 * lbsPerKg, 0.0001));
    expect(
      canonicalLbsToEntered(totalLbs: stored, prefs: kg, kind: LoadKind.other),
      closeTo(60, 0.0001),
    );
    expect(formatLoggedWeight(lbsToKg(135), unit: WeightUnit.kg), "61.2");
  });

  test("barbell added-to-bar stores total weight including the 45 lb bar", () {
    const added = WeightLoggingPrefs(barbell: BarbellLogMode.addedToBar);
    expect(
      enteredToCanonicalLbs(entered: 90, prefs: added, kind: LoadKind.barbell),
      135,
    );
    expect(
      canonicalLbsToEntered(totalLbs: 135, prefs: added, kind: LoadKind.barbell),
      90,
    );
    expect(
      canonicalLbsToEntered(totalLbs: 25, prefs: added, kind: LoadKind.barbell),
      0,
    );

    const addedKg = WeightLoggingPrefs(unit: WeightUnit.kg, barbell: BarbellLogMode.addedToBar);
    final stored = enteredToCanonicalLbs(entered: 40.8, prefs: addedKg, kind: LoadKind.barbell);
    expect(stored, closeTo(40.8 * lbsPerKg + barWeightLb, 0.001));
  });

  test("bilateral dumbbells double per-bell entries; unilateral bells do not", () {
    const per = WeightLoggingPrefs(dumbbell: DumbbellLogMode.perDumbbell);
    expect(
      loadKindFor(equipment: ["Dumbbell"], name: "Dumbbell bench press", laterality: "bilateral"),
      LoadKind.bilateralDumbbell,
    );
    expect(
      loadKindFor(equipment: ["Dumbbell"], name: "Single-arm row", laterality: "unilateral"),
      LoadKind.other,
    );
    expect(
      enteredToCanonicalLbs(entered: 35, prefs: per, kind: LoadKind.bilateralDumbbell),
      70,
    );
    expect(
      canonicalLbsToEntered(totalLbs: 70, prefs: per, kind: LoadKind.bilateralDumbbell),
      35,
    );
    expect(
      enteredToCanonicalLbs(entered: 35, prefs: per, kind: LoadKind.other),
      35,
    );
  });

  test("combined kg, added-to-bar, and display stay canonical pounds", () {
    const prefs = WeightLoggingPrefs(
      unit: WeightUnit.kg,
      barbell: BarbellLogMode.addedToBar,
    );
    final stored = enteredToCanonicalLbs(entered: 20.4, prefs: prefs, kind: LoadKind.barbell);
    expect(stored, closeTo(20.4 * lbsPerKg + 45, 0.001));
    expect(
      displayLoggedWeight(totalLbs: 135, prefs: const WeightLoggingPrefs(), kind: LoadKind.barbell),
      "135",
    );
  });

  test("dumbbell tap breakdown shows each bell and the pair total", () {
    final lbs = dumbbellLoadBreakdown(totalLbs: 70, kg: false);
    expect(lbs.body, "Per dumbbell: 35 lb each (70 lb total)");
    final kg = dumbbellLoadBreakdown(totalLbs: 70, kg: true);
    expect(kg.body, "Per dumbbell: 15.9 kg each (31.8 kg total)");
  });

  test("barbell tap breakdown never lists a 35 lb plate", () {
    final lbs = barbellLoadBreakdown(totalLbs: 115, kg: false);
    expect(lbs.subtitle.contains("35"), isFalse);
    expect(lbs.body, "Per side: 25 + 10");
    final kg = barbellLoadBreakdown(totalLbs: 135, kg: true);
    expect(kg.subtitle.contains("20.4 kg"), isTrue);
    expect(kg.subtitle.contains("11.3 kg"), isTrue);
    expect(kg.subtitle.contains("35"), isFalse);
    expect(kg.body, "Per side: 45 lb / 20.4 kg");
  });
}
