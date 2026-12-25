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
      LoadKind.singleDumbbell,
    );
    expect(
      loadKindFor(equipment: ["Dumbbell"], name: "Goblet squat", laterality: "bilateral"),
      LoadKind.singleDumbbell,
    );
    expect(
      loadKindFor(equipment: ["Dumbbell"], name: "Bulgarian split squat", laterality: "bilateral"),
      LoadKind.singleDumbbell,
    );
    expect(
      loadKindFor(equipment: ["Dumbbell"], name: "One-arm dumbbell row", laterality: "bilateral"),
      LoadKind.singleDumbbell,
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
    expect(
      enteredToCanonicalLbs(entered: 35, prefs: per, kind: LoadKind.singleDumbbell),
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

  test("displayLoggedWeight always returns the canonical stored weight", () {
    const combinations = [
      WeightLoggingPrefs(),
      WeightLoggingPrefs(barbell: BarbellLogMode.addedToBar),
      WeightLoggingPrefs(dumbbell: DumbbellLogMode.perDumbbell),
      WeightLoggingPrefs(
        barbell: BarbellLogMode.addedToBar,
        dumbbell: DumbbellLogMode.perDumbbell,
      ),
      WeightLoggingPrefs(unit: WeightUnit.kg),
      WeightLoggingPrefs(
        unit: WeightUnit.kg,
        barbell: BarbellLogMode.addedToBar,
        dumbbell: DumbbellLogMode.perDumbbell,
      ),
    ];
    const cases = <(double, LoadKind, String)>[
      (8, LoadKind.other, "8"),
      (12, LoadKind.other, "12"),
      (35, LoadKind.other, "35"),
      (40, LoadKind.other, "40"),
      (135, LoadKind.barbell, "135"),
      (20, LoadKind.bilateralDumbbell, "20"),
    ];
    for (final prefs in combinations) {
      for (final (total, kind, shown) in cases) {
        expect(
          displayLoggedWeight(totalLbs: total, prefs: prefs, kind: kind),
          shown,
          reason: "prefs=$prefs kind=$kind total=$total",
        );
      }
    }
  });

  test("loadKindFor treats mats, kettlebells, and unknown kit as other", () {
    expect(
      loadKindFor(equipment: ["Mat"], name: "Dead bug", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      isBarbellLoad(equipment: ["Mat"], name: "Dead bug"),
      isFalse,
    );
    expect(
      loadKindFor(equipment: ["Kettlebell"], name: "Goblet squat", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      isBarbellLoad(equipment: ["Kettlebell"], name: "Goblet squat"),
      isFalse,
    );
    expect(
      loadKindFor(equipment: ["Bodyweight"], name: "Push-up", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      loadKindFor(equipment: ["Resistance Band"], name: "Band pull-apart", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      loadKindFor(equipment: ["Sled"], name: "Sled push", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      loadKindFor(equipment: ["Medicine Ball"], name: "Med ball slam", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      loadKindFor(equipment: const [], name: "Dead bug", laterality: "bilateral"),
      LoadKind.other,
    );
    expect(
      loadKindFor(equipment: const [], name: "Bench Press", laterality: "bilateral"),
      LoadKind.other,
    );
  });

  test("loadKindFor classifies actual barbell, EZ bar, trap/hex bar, and landmine lifts", () {
    expect(
      loadKindFor(equipment: ["Barbell"], name: "Barbell bench press", laterality: "bilateral"),
      LoadKind.barbell,
    );
    expect(
      isBarbellLoad(equipment: ["Barbell"], name: "Barbell bench press"),
      isTrue,
    );
    expect(
      loadKindFor(equipment: const [], name: "Barbell bench press", laterality: "bilateral"),
      LoadKind.barbell,
    );
    expect(
      loadKindFor(equipment: ["EZ Bar"], name: "EZ-bar curl", laterality: "bilateral"),
      LoadKind.barbell,
    );
    expect(
      loadKindFor(equipment: ["Trap Bar"], name: "Trap bar deadlift", laterality: "bilateral"),
      LoadKind.barbell,
    );
    expect(
      loadKindFor(equipment: ["Hex Bar"], name: "Hex bar deadlift", laterality: "bilateral"),
      LoadKind.barbell,
    );
    expect(
      loadKindFor(equipment: ["Landmine"], name: "Landmine press", laterality: "bilateral"),
      LoadKind.barbell,
    );
  });

  test("enteredToCanonicalLbs adds 45 lb only for real barbells in added-to-bar mode", () {
    const added = WeightLoggingPrefs(barbell: BarbellLogMode.addedToBar);
    final bench = loadKindFor(
      equipment: ["Barbell"],
      name: "Barbell bench press",
      laterality: "bilateral",
    );
    final deadBug = loadKindFor(
      equipment: ["Mat"],
      name: "Dead bug",
      laterality: "bilateral",
    );
    final goblet = loadKindFor(
      equipment: ["Kettlebell"],
      name: "Goblet squat",
      laterality: "bilateral",
    );
    expect(enteredToCanonicalLbs(entered: 90, prefs: added, kind: bench), 135);
    expect(enteredToCanonicalLbs(entered: 8, prefs: added, kind: deadBug), 8);
    expect(enteredToCanonicalLbs(entered: 12, prefs: added, kind: deadBug), 12);
    expect(enteredToCanonicalLbs(entered: 35, prefs: added, kind: goblet), 35);
    expect(enteredToCanonicalLbs(entered: 40, prefs: added, kind: goblet), 40);
  });

  test("dumbbell tap breakdown shows each bell and the pair total", () {
    final lbs = dumbbellLoadBreakdown(totalLbs: 70, kg: false);
    expect(lbs.body, "Per dumbbell: 35 lb each (70 lb total)");
    final kg = dumbbellLoadBreakdown(totalLbs: 70, kg: true);
    expect(kg.body, "Per dumbbell: 15.9 kg each (31.8 kg total)");
  });

  test("single-dumbbell tap breakdown shows the one bell", () {
    final lbs = singleDumbbellLoadBreakdown(totalLbs: 35, kg: false);
    expect(lbs.title, "Dumbbell");
    expect(lbs.body, "Dumbbell: 35 lb");
    final fromKind = loadBreakdownFor(
      kind: LoadKind.singleDumbbell,
      totalLbs: 35,
      prefs: const WeightLoggingPrefs(),
    );
    expect(fromKind?.body, "Dumbbell: 35 lb");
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
