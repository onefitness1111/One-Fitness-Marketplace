import "../../data/models/food_log.dart";
import "../../data/models/meal_def.dart";
import "../../data/models/nutrition_plan.dart";
import "../utils/nutrition_helpers.dart";
import "plate_weight.dart";
import "quick_add_macros.dart";

/// Shown when a name-and-amount estimate cannot be made. Blank macros are
/// saved as zero, and the client can still log the line.
const ingredientEstimateFailedMessage =
    "Couldn't estimate the missing numbers. You can still log this. Anything left blank is saved as 0.";

/// Units a client can pick for one ingredient. Older logs may still say
/// "g" or "whole". Grams stay on the menu only while that line is edited.
/// "whole" is the older name for a count and is shown as quantity.
const ingredientUnits = ["oz", "quantity", "cup", "tsp", "tbsp", "slice"];

/// Short names that fit the closed menu. "g" is only for an older line.
/// A saved "whole" reads as quantity, which is a count of items.
String ingredientUnitLabel(String unit) => switch (unit) {
  "oz" => "oz",
  "whole" || "quantity" => "quantity",
  "cup" => "cup",
  "tsp" => "tsp",
  "tbsp" => "tbsp",
  "slice" => "slice",
  "g" => "g",
  _ => unit,
};

/// Menu value for a saved unit. A line stored as "whole" selects quantity.
String ingredientUnitChoice(String unit) {
  if (unit == "whole" || unit == "quantity") return "quantity";
  if (ingredientUnits.contains(unit) || unit == "g") return unit;
  return "oz";
}

/// The estimate already treats "whole" as a count of items. Quantity is
/// that same count, so the request keeps the word the estimate knows.
String ingredientEstimateUnit(String unit) =>
    unit == "quantity" || unit == "whole" ? "whole" : unit;

/// Calories from protein, carbs, and fat: 4, 4, and 9 per gram.
/// Fiber is tracked beside these and is not part of this sum.
int caloriesFromMacros(double protein, double carbs, double fats) {
  final raw = 4 * protein + 4 * carbs + 9 * fats;
  if (!raw.isFinite || raw <= 0) return 0;
  return raw.round();
}

/// Empty, zero, and anything that is not a positive number are rejected.
/// Decimals are kept.
double? readIngredientAmount(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final n = double.tryParse(text);
  if (n == null || !n.isFinite || n <= 0) return null;
  return n;
}

int? readIngredientCalories(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final n = double.tryParse(text);
  if (n == null || !n.isFinite || n < 0) return null;
  return n.round();
}

/// Macros for one ingredient after the client's numbers and an estimate
/// are combined. A null macro was left blank. A typed number, including
/// zero, is never replaced.
class IngredientNumbers {
  const IngredientNumbers({
    required this.protein,
    required this.carbs,
    required this.fats,
    required this.fiber,
    required this.calories,
    required this.proteinFromAi,
    required this.carbsFromAi,
    required this.fatsFromAi,
    required this.fiberFromAi,
    required this.caloriesFromAi,
  });

  final double protein;
  final double carbs;
  final double fats;
  final double fiber;
  final int calories;
  final bool proteinFromAi;
  final bool carbsFromAi;
  final bool fatsFromAi;
  final bool fiberFromAi;
  final bool caloriesFromAi;

  bool get anyFromAi => proteinFromAi || carbsFromAi || fatsFromAi || fiberFromAi || caloriesFromAi;
}

/// Fills blank macros from [ai] when that map is a successful estimate.
///
/// Calories are always `4P + 4C + 9F` of the numbers that won. Typed
/// macros win, including fiber. A failed or missing estimate leaves
/// blanks at 0 and does not mark anything as estimated.
IngredientNumbers mergeIngredientMacros({
  required double? protein,
  required double? carbs,
  required double? fats,
  double? fiber,
  Map<String, dynamic>? ai,
}) {
  final ok = ai != null && ai["ok"] == true;
  double take(double? typed, String key) {
    if (typed != null) return typed < 0 ? 0 : typed;
    if (!ok) return 0;
    final n = (ai[key] as num?)?.toDouble() ?? 0;
    if (!n.isFinite || n < 0) return 0;
    return n;
  }

  final proteinFromAi = protein == null && ok;
  final carbsFromAi = carbs == null && ok;
  final fatsFromAi = fats == null && ok;
  final fiberFromAi = fiber == null && ok;
  final p = take(protein, "protein");
  final c = take(carbs, "carbs");
  final f = take(fats, "fats");
  return IngredientNumbers(
    protein: p,
    carbs: c,
    fats: f,
    fiber: take(fiber, "fiber"),
    calories: caloriesFromMacros(p, c, f),
    proteinFromAi: proteinFromAi,
    carbsFromAi: carbsFromAi,
    fatsFromAi: fatsFromAi,
    fiberFromAi: fiberFromAi,
    caloriesFromAi: proteinFromAi || carbsFromAi || fatsFromAi,
  );
}

/// One ingredient already added to the meal being built.
class IngredientLine {
  const IngredientLine({
    required this.id,
    required this.name,
    required this.qty,
    required this.unit,
    required this.protein,
    required this.carbs,
    required this.fats,
    required this.fiber,
    required this.calories,
    required this.estimated,
  });

  final String id;
  final String name;
  final double qty;
  final String unit;
  final double protein;
  final double carbs;
  final double fats;
  final double fiber;
  final int calories;
  final bool estimated;

  IngredientLine scaledTo(double qty) {
    if (this.qty <= 0) {
      return IngredientLine(
        id: id,
        name: name,
        qty: qty,
        unit: unit,
        protein: 0,
        carbs: 0,
        fats: 0,
        fiber: 0,
        calories: 0,
        estimated: estimated,
      );
    }
    final factor = qty / this.qty;
    return IngredientLine(
      id: id,
      name: name,
      qty: qty,
      unit: unit,
      protein: protein * factor,
      carbs: carbs * factor,
      fats: fats * factor,
      fiber: fiber * factor,
      calories: (calories * factor).round(),
      estimated: estimated,
    );
  }

  String get label => "$name · ${formatQuickAddGrams(qty)} ${ingredientUnitLabel(unit)}";

  FoodLogItem toFoodLogItem({required String idSuffix}) {
    return FoodLogItem(
      id: "${estimated ? "est" : "log"}-ing-$idSuffix",
      name: name,
      qty: qty,
      unit: unit,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fats: fats,
      fiber: fiber,
    );
  }

  MyMealLine toMealLine() => MyMealLine(
        name: name,
        qty: qty,
        unit: unit,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fats: fats,
        fiber: fiber,
      );
}

class IngredientTotals {
  const IngredientTotals({
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fats,
    required this.fiber,
  });

  final int calories;
  final double protein;
  final double carbs;
  final double fats;
  final double fiber;
}

IngredientTotals ingredientTotals(List<IngredientLine> lines) {
  var calories = 0;
  var protein = 0.0;
  var carbs = 0.0;
  var fats = 0.0;
  var fiber = 0.0;
  for (final line in lines) {
    calories += line.calories;
    protein += line.protein;
    carbs += line.carbs;
    fats += line.fats;
    fiber += line.fiber;
  }
  return IngredientTotals(calories: calories, protein: protein, carbs: carbs, fats: fats, fiber: fiber);
}

String ingredientTotalLabel(IngredientTotals totals) {
  return "Cal ${totals.calories} · P ${formatQuickAddGrams(totals.protein)} · C ${formatQuickAddGrams(totals.carbs)} · F ${formatQuickAddGrams(totals.fats)} · Fiber ${formatQuickAddGrams(totals.fiber)}";
}

/// The line that gets logged, plus each ingredient to remember, plus a
/// saved meal when [mealName] is set.
LoggedSelection selectionFromLines({
  required List<IngredientLine> lines,
  String? mealName,
  required String idSuffix,
}) {
  final named = mealName?.trim() ?? "";
  final totals = ingredientTotals(lines);
  final estimated = lines.any((line) => line.estimated);
  final single = lines.length == 1 && named.isEmpty;
  final item = single
      ? lines.single.toFoodLogItem(idSuffix: idSuffix)
      : FoodLogItem(
          id: "${estimated ? "est" : "log"}-ing-$idSuffix",
          name: named.isNotEmpty ? named : lines.map((line) => line.name).join(", "),
          qty: 1,
          unit: "meal",
          calories: totals.calories,
          protein: totals.protein,
          carbs: totals.carbs,
          fats: totals.fats,
          fiber: totals.fiber,
          lines: [for (final line in lines) line.toMealLine()],
        );
  return LoggedSelection(
    item: item,
    remember: [
      for (final line in lines) line.toFoodLogItem(idSuffix: "${line.id}-$idSuffix"),
    ],
    meal: named.isEmpty ? null : MyMeal(name: named, lines: [for (final line in lines) line.toMealLine()]),
  );
}

/// A logged ingredient. [estimated] uses an id starting with `est-` so the
/// log shows Estimated. The `-ing-` marker is how the log remembers it.
FoodLogItem foodLogItemFromIngredient({
  required String name,
  required double quantity,
  String unit = "oz",
  required double protein,
  required double carbs,
  required double fats,
  double fiber = 0,
  required int calories,
  required bool estimated,
  required String idSuffix,
}) {
  return FoodLogItem(
    id: "${estimated ? "est" : "log"}-ing-$idSuffix",
    name: name,
    qty: quantity,
    unit: unit,
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
    fiber: fiber,
  );
}

bool isCustomIngredientLog(FoodLogItem item) => item.id.contains("-ing-");

String customIngredientTitle(FoodLogItem line) {
  if (!isCustomIngredientLog(line)) return line.name;
  final unit = line.unit.trim().toLowerCase();
  if (unit.isEmpty || unit == "serving" || unit == "plate" || unit == "meal") return line.name;
  return "${line.name} · ${formatQuickAddGrams(line.qty)} ${ingredientUnitLabel(unit)}";
}

/// One saved meal logged at the quantities on each line.
FoodLogItem foodLogItemFromMeal(MyMeal meal, {List<MyMealLine>? lines, required String idSuffix}) {
  final used = lines ?? meal.lines;
  final calories = used.fold<int>(0, (sum, line) => sum + line.calories);
  final protein = used.fold<double>(0, (sum, line) => sum + line.protein);
  final carbs = used.fold<double>(0, (sum, line) => sum + line.carbs);
  final fats = used.fold<double>(0, (sum, line) => sum + line.fats);
  final fiber = used.fold<double>(0, (sum, line) => sum + line.fiber);
  return FoodLogItem(
    id: "log-meal-$idSuffix",
    name: meal.name,
    qty: 1,
    unit: "meal",
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
    fiber: fiber,
    lines: used,
  );
}

/// Ingredient lines for a catalog or plan meal. A line without a name or
/// a positive amount is left out. Missing per-unit macros stay at zero.
List<MyMealLine> mealLinesFromIngredients(List<Ingredient> ingredients) {
  final lines = <MyMealLine>[];
  for (final ing in ingredients) {
    final name = ing.item.trim();
    final qty = ing.qty?.toDouble();
    if (name.isEmpty || qty == null || !qty.isFinite || qty <= 0) continue;
    final macros = ing.macros;
    double scaled(double per) {
      final n = per * qty;
      if (!n.isFinite || n < 0) return 0;
      return n;
    }

    final unit = (ing.unit ?? "").trim();
    lines.add(MyMealLine(
      name: name,
      qty: qty,
      unit: unit.isEmpty ? "serving" : unit,
      calories: macros == null ? 0 : scaled(macros.cals).round(),
      protein: macros == null ? 0 : scaled(macros.p),
      carbs: macros == null ? 0 : scaled(macros.c),
      fats: macros == null ? 0 : scaled(macros.f),
    ));
  }
  return lines;
}

/// A catalog meal logged as one serving, with its ingredients kept.
FoodLogItem foodLogItemFromCatalogMeal(MealDef meal, {required String idSuffix}) {
  return FoodLogItem(
    id: "log-$idSuffix",
    name: meal.name,
    qty: 1,
    unit: "serving",
    calories: meal.calories,
    protein: meal.protein,
    carbs: meal.carbs,
    fats: meal.fats,
    lines: mealLinesFromIngredients(meal.ingredients),
  );
}

/// A meal from the client's plan, logged as one serving. Portions follow
/// the amounts she is actually using, including any edits.
FoodLogItem foodLogItemFromPlanMeal(NutritionMeal meal, {required String idSuffix}) {
  final macros = effectiveMacros(meal);
  return FoodLogItem(
    id: "log-$idSuffix",
    name: meal.name,
    qty: 1,
    unit: "serving",
    calories: macros.calories,
    protein: macros.protein,
    carbs: macros.carbs,
    fats: macros.fats,
    lines: mealLinesFromIngredients(effectiveIngredients(meal)),
  );
}

/// Foods on a plate photo. One food is already the whole entry, so lines
/// are kept only when the estimate lists more than one.
List<MyMealLine> foodLogLinesFromPlateFoods(List<PlateFoodPortion> foods, String portionUnit) {
  if (foods.length < 2) return const [];
  final unit = plateWeightUnits.contains(portionUnit) ? portionUnit : plateWeightDefaultUnit;
  final lines = <MyMealLine>[];
  for (final food in foods) {
    final name = food.name.trim();
    final qty = _platePortionQty(food.grams, unit);
    if (name.isEmpty || qty <= 0) continue;
    lines.add(MyMealLine(
      name: name,
      qty: qty,
      unit: unit,
      calories: food.calories,
      protein: food.protein,
      carbs: food.carbs,
      fats: food.fats,
    ));
  }
  return lines;
}

double _platePortionQty(double grams, String unit) {
  if (!grams.isFinite || grams <= 0) return 0;
  final shown = switch (unit) {
    "lb" => grams / gramsPerPound,
    "oz" => grams / gramsPerOunce,
    _ => grams,
  };
  if (!shown.isFinite || shown <= 0) return 0;
  final rounded = (shown * 10).round() / 10;
  return rounded <= 0 ? 0 : rounded;
}

/// Nested foods on a restaurant suggestion. Absent or empty means the
/// dish is logged as one item, the same as before.
List<MyMealLine> foodLogLinesFromRows(dynamic raw) {
  if (raw is! List) return const [];
  final lines = <MyMealLine>[];
  for (final row in raw) {
    if (row is! Map) continue;
    final name = row["name"]?.toString().trim() ?? "";
    final qty = (row["qty"] as num?)?.toDouble() ?? (row["quantity"] as num?)?.toDouble() ?? 1;
    if (name.isEmpty || !qty.isFinite || qty <= 0) continue;
    double grams(String key) {
      final n = (row[key] as num?)?.toDouble() ?? 0;
      if (!n.isFinite || n < 0) return 0;
      return n;
    }

    final fats = grams("fats");
    final unit = row["unit"]?.toString().trim() ?? "";
    lines.add(MyMealLine(
      name: name,
      qty: qty,
      unit: unit.isEmpty ? "serving" : unit,
      calories: (row["calories"] as num?)?.round() ?? 0,
      protein: grams("protein"),
      carbs: grams("carbs"),
      fats: fats > 0 ? fats : grams("fat"),
      fiber: grams("fiber"),
    ));
  }
  return lines;
}

/// One restaurant dish. [items] or [foods] on the row are its ingredients.
FoodLogItem restaurantFoodLogItem(Map row, {String? id}) {
  final name = row["name"]?.toString() ?? "";
  return FoodLogItem(
    id: id ?? "rest-$name-${row["calories"]}",
    name: name,
    qty: 1,
    unit: "serving",
    calories: (row["calories"] as num?)?.round() ?? 0,
    protein: (row["protein"] as num?)?.toDouble() ?? 0,
    carbs: (row["carbs"] as num?)?.toDouble() ?? 0,
    fats: (row["fats"] as num?)?.toDouble() ?? 0,
    lines: foodLogLinesFromRows(row["items"] ?? row["foods"]),
  );
}
