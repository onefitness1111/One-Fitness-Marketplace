import "../../data/models/food_log.dart";
import "../../data/models/nutrition_plan.dart";
import "../utils/nutrition_helpers.dart";
import "ingredient_log.dart";

/// Shown above ingredients recovered from a saved meal, not from the entry.
const foodLogFromSavedMeal = "From their saved meal";

/// Shown when a meal was logged before its ingredients were kept, and no
/// saved meal has the same name.
const foodLogIngredientsMissing = "Ingredients weren't saved for this entry.";

/// Meal slots, in the same order the client logs them.
const foodLogSlots = <(String, String)>[
  ("breakfast", "Breakfast"),
  ("lunch", "Lunch"),
  ("dinner", "Dinner"),
  ("snacks", "Snacks"),
  ("smoothies", "Smoothies"),
];

/// A logged line whose numbers were estimated.
///
/// A plate photo is stored with an id starting with "snap-" and a unit of
/// "plate". Quick add stores an id starting with "est-" when a macro was
/// left blank and then filled in. Typing all three macros uses "log-".
bool foodLogEntryIsEstimated(FoodLogItem item) =>
    item.id.startsWith("snap-") || item.id.startsWith("est-") || item.unit.trim().toLowerCase() == "plate";

class FoodLogTargets {
  const FoodLogTargets({required this.calories, this.protein, this.carbs, this.fats});

  final int calories;
  final double? protein;
  final double? carbs;
  final double? fats;
}

class FoodLogSlotLines {
  const FoodLogSlotLines({required this.key, required this.label, required this.lines});

  final String key;
  final String label;
  final List<FoodLogItem> lines;
}

/// One day's log against the client's targets. Read-only: nothing here writes.
class FoodLogDaySummary {
  const FoodLogDaySummary({
    required this.date,
    required this.logged,
    required this.targets,
    required this.slots,
  });

  final String date;
  final MacroSnapshot logged;
  final FoodLogTargets? targets;
  final List<FoodLogSlotLines> slots;

  bool get isEmpty => slots.every((slot) => slot.lines.isEmpty);
}

/// Training-day targets when they have a calorie goal, otherwise rest day.
/// That matches the budget the client's own food log opens on.
FoodLogTargets? foodLogTargetsFor(NutritionPlan? plan) {
  if (plan == null) return null;
  final training = _from(plan.trainingTargets);
  if (training != null) return training;
  return _from(plan.restTargets);
}

FoodLogDaySummary foodLogDaySummary({
  required FoodLog log,
  required String date,
  NutritionPlan? nutrition,
}) {
  final slots = [
    for (final slot in foodLogSlots)
      FoodLogSlotLines(key: slot.$1, label: slot.$2, lines: log.lines(date, slot.$1)),
  ];
  return FoodLogDaySummary(
    date: date,
    logged: log.totalsFor(date),
    targets: foodLogTargetsFor(nutrition),
    slots: slots,
  );
}

/// Ingredients a coach can open on one logged row.
class FoodLogLineView {
  const FoodLogLineView({required this.lines, required this.fromSavedMeal, required this.missing});

  final List<MyMealLine> lines;

  /// True when [lines] came from a saved meal with the same name, because
  /// the entry itself was saved without them.
  final bool fromSavedMeal;

  /// True when this row is a meal and nothing lists what was in it.
  final bool missing;

  bool get canExpand => lines.isNotEmpty || missing;
}

/// Clock time for a logged row, in the viewer's local time. Null when the
/// entry was saved before a time was kept.
String? foodLogLoggedAtLabel(DateTime? loggedAt) {
  if (loggedAt == null) return null;
  final local = loggedAt.toLocal();
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, "0");
  final period = local.hour >= 12 ? "PM" : "AM";
  return "$hour:$minute $period";
}

/// Lines stored on the entry win. Otherwise a saved meal with the same
/// name can fill them in. A single food is left alone.
FoodLogLineView foodLogLineView(
  FoodLogItem item, {
  required List<MyMeal> savedMeals,
  Iterable<NutritionMeal> planMeals = const [],
}) {
  if (item.lines.isNotEmpty) {
    return FoodLogLineView(lines: item.lines, fromSavedMeal: false, missing: false);
  }
  final matched = _savedMealLines(item, savedMeals: savedMeals, planMeals: planMeals);
  if (matched != null) {
    return FoodLogLineView(lines: matched, fromSavedMeal: true, missing: false);
  }
  return FoodLogLineView(lines: const [], fromSavedMeal: false, missing: _isCollapsedMeal(item));
}

bool _isCollapsedMeal(FoodLogItem item) => item.unit.trim().toLowerCase() == "meal";

List<MyMealLine>? _savedMealLines(
  FoodLogItem item, {
  required List<MyMeal> savedMeals,
  required Iterable<NutritionMeal> planMeals,
}) {
  final name = item.name.trim().toLowerCase();
  if (name.isEmpty) return null;
  final collapsed = _isCollapsedMeal(item);
  final serving = item.unit.trim().toLowerCase() == "serving";
  if (!collapsed && !serving) return null;

  for (final meal in savedMeals) {
    if (meal.name.trim().toLowerCase() != name || meal.lines.isEmpty) continue;
    if (!collapsed && meal.lines.length < 2) continue;
    return meal.lines;
  }
  for (final meal in planMeals) {
    if (meal.name.trim().toLowerCase() != name) continue;
    final lines = mealLinesFromIngredients(effectiveIngredients(meal));
    if (lines.isEmpty) continue;
    if (!collapsed && lines.length < 2) continue;
    return lines;
  }
  return null;
}

FoodLogTargets? _from(MacroTargets targets) {
  final calories = int.tryParse((targets.calories ?? "").trim()) ?? 0;
  if (calories <= 0) return null;
  double? grams(String? pct, double kcalPerGram) {
    final p = double.tryParse((pct ?? "").trim());
    if (p == null || p <= 0) return null;
    return calories * (p / 100) / kcalPerGram;
  }

  return FoodLogTargets(
    calories: calories,
    protein: grams(targets.protein, 4),
    carbs: grams(targets.carbs, 4),
    fats: grams(targets.fats, 9),
  );
}
