import "../../data/models/meal_def.dart";
import "../../data/models/nutrition_plan.dart";
import "nutrition_helpers.dart";

/// Calorie and macro caps for one meal slot.
///
/// Gram caps come from the day's macro percents applied to this slot's
/// calories: protein and carbs are 4 kcal per gram, fat is 9.
class SlotBudget {
  const SlotBudget({this.calories, this.protein, this.carbs, this.fats});

  final int? calories;
  final double? protein;
  final double? carbs;
  final double? fats;

  bool get constrains =>
      (calories != null && calories! > 0) ||
      (protein != null && protein! > 0) ||
      (carbs != null && carbs! > 0) ||
      (fats != null && fats! > 0);

  static SlotBudget forSlot({
    required int? slotCalories,
    String? proteinPct,
    String? carbsPct,
    String? fatsPct,
  }) {
    double? grams(String? pct, double kcalPerGram) {
      final p = double.tryParse((pct ?? "").trim());
      if (p == null || p <= 0 || slotCalories == null || slotCalories <= 0) return null;
      return slotCalories * (p / 100) / kcalPerGram;
    }

    return SlotBudget(
      calories: slotCalories != null && slotCalories > 0 ? slotCalories : null,
      protein: grams(proteinPct, 4),
      carbs: grams(carbsPct, 4),
      fats: grams(fatsPct, 9),
    );
  }
}

/// Planned calories for one meal slot.
///
/// The Snacks & Smoothies row on the food log adds those two boxes
/// together, because that is the number shown on the row. Other callers
/// leave [combineSnacksAndSmoothies] off and read one box.
int? allotmentCalories(
  Map<String, String> budgets,
  String slot, {
  bool combineSnacksAndSmoothies = false,
}) {
  int read(String key) => int.tryParse(budgets[key] ?? "") ?? 0;
  final total = combineSnacksAndSmoothies && slot == "snacks" ? read("snacks") + read("smoothies") : read(slot);
  return total > 0 ? total : null;
}

/// What a restaurant search is allowed to suggest.
///
/// [budget] is the cap that gets sent: the smaller of this meal's planned
/// allotment and what is still left in the day after food already logged.
/// Each macro is tightened on its own, the same way calories are.
/// [proteinTarget] is the meal's own protein grams. The list is ordered
/// toward it. Dishes under that number stay on the list.
/// [nothingLeft] means the day's calorie target is already used up.
class RestaurantRequest {
  const RestaurantRequest({required this.budget, this.proteinTarget, this.nothingLeft = false});

  final SlotBudget budget;
  final double? proteinTarget;
  final bool nothingLeft;
}

/// Caps for one restaurant search.
///
/// [mealCalories] is this meal's planned allotment. Null when that meal
/// has no allotment. [dayCalories] and the macro percents are the training
/// or rest targets the nutrition page is showing. [logged] is everything
/// already on that day.
///
/// With no day target, the meal allotment is used as it stands. With no
/// meal allotment, what's left of the day is the cap. With neither, the
/// budget is empty and the search is not limited.
RestaurantRequest restaurantRequest({
  int? mealCalories,
  String? proteinPct,
  String? carbsPct,
  String? fatsPct,
  int? dayCalories,
  required MacroSnapshot logged,
}) {
  final meal = SlotBudget.forSlot(
    slotCalories: mealCalories,
    proteinPct: proteinPct,
    carbsPct: carbsPct,
    fatsPct: fatsPct,
  );
  final day = SlotBudget.forSlot(
    slotCalories: dayCalories,
    proteinPct: proteinPct,
    carbsPct: carbsPct,
    fatsPct: fatsPct,
  );
  if (day.calories == null) {
    return RestaurantRequest(budget: meal, proteinTarget: meal.protein);
  }

  final remainingCal = day.calories! - logged.calories;
  if (remainingCal <= 0) {
    return RestaurantRequest(budget: const SlotBudget(), proteinTarget: meal.protein, nothingLeft: true);
  }

  double? left(double? cap, double used) {
    if (cap == null) return null;
    final value = cap - used;
    return value > 0 ? value : 0;
  }

  double? tighter(double? mealCap, double? remaining) {
    if (mealCap == null && remaining == null) return null;
    if (mealCap == null) return remaining;
    if (remaining == null) return mealCap;
    return mealCap < remaining ? mealCap : remaining;
  }

  final calories = meal.calories == null ? remainingCal : (meal.calories! < remainingCal ? meal.calories! : remainingCal);

  return RestaurantRequest(
    budget: SlotBudget(
      calories: calories,
      protein: tighter(meal.protein, left(day.protein, logged.protein)),
      carbs: tighter(meal.carbs, left(day.carbs, logged.carbs)),
      fats: tighter(meal.fats, left(day.fats, logged.fats)),
    ),
    proteinTarget: meal.protein,
  );
}

/// The nutrition page's training or rest targets, for one restaurant search.
///
/// [dayType] "training" uses the training targets and meal boxes. Anything
/// else uses rest, which is how the nutrition page reads the toggle.
RestaurantRequest restaurantRequestForPlan({
  required NutritionPlan? plan,
  required String dayType,
  required String slot,
  required MacroSnapshot logged,
  bool combineSnacksAndSmoothies = false,
}) {
  if (plan == null) return const RestaurantRequest(budget: SlotBudget());
  final training = dayType == "training";
  final targets = training ? plan.trainingTargets : plan.restTargets;
  final budgets = training ? plan.mealBudgets.training : plan.mealBudgets.rest;
  return restaurantRequest(
    mealCalories: allotmentCalories(budgets, slot, combineSnacksAndSmoothies: combineSnacksAndSmoothies),
    proteinPct: targets.protein,
    carbsPct: targets.carbs,
    fatsPct: targets.fats,
    dayCalories: int.tryParse(targets.calories ?? ""),
    logged: logged,
  );
}

/// A meal's portions after one proportional scale and practical rounding.
class ResizedPortions {
  const ResizedPortions({
    required this.scale,
    required this.ingredients,
    required this.macros,
    this.fits = true,
  });

  final double scale;
  final List<Ingredient> ingredients;
  final MacroSnapshot macros;

  /// False when the smallest practical portion is empty or still over the
  /// calorie cap. Callers leave the plan unchanged.
  final bool fits;
}

/// Room for one new meal in a slot.
///
/// [calorieCap] is null when the slot has no calorie box: the recipe is
/// added as written. It is zero or below when the slot or the day has no
/// room left.
class MealFitRoom {
  const MealFitRoom({this.calorieCap, this.proteinTarget, this.carbCap, this.fatCap});

  final int? calorieCap;

  /// Protein grams for the full slot box, not the remainder.
  final double? proteinTarget;

  /// Carb and fat grams for [calorieCap], from the day's percentages.
  final double? carbCap;
  final double? fatCap;

  bool get asWritten => calorieCap == null;
  bool get noRoom => calorieCap != null && calorieCap! <= 0;

  SlotBudget get budget => SlotBudget(
        calories: calorieCap != null && calorieCap! > 0 ? calorieCap : null,
        protein: noRoom ? null : proteinTarget,
        carbs: noRoom ? null : carbCap,
        fats: noRoom ? null : fatCap,
      );
}

/// The calorie cap is the smaller of the slot box after meals already
/// chosen there, and what is left in the day after food logged today.
///
/// Protein stays the full slot's protein grams. Carb and fat caps follow
/// the calorie cap so the other foods scale to the room that is left.
/// With no slot box, the room is [MealFitRoom.asWritten].
MealFitRoom mealFitRoom({
  required int? slotCalories,
  required int chosenCalories,
  int? dayCalories,
  int loggedCalories = 0,
  String? proteinPct,
  String? carbsPct,
  String? fatsPct,
}) {
  if (slotCalories == null || slotCalories <= 0) return const MealFitRoom();
  final slotLeft = slotCalories - chosenCalories;
  final int cap;
  if (dayCalories == null || dayCalories <= 0) {
    cap = slotLeft;
  } else {
    final dayLeft = dayCalories - loggedCalories;
    cap = slotLeft < dayLeft ? slotLeft : dayLeft;
  }
  if (cap <= 0) return MealFitRoom(calorieCap: cap);

  double? grams(String? pct, double kcalPerGram, int calories) {
    final p = double.tryParse((pct ?? "").trim());
    if (p == null || p <= 0) return null;
    return calories * (p / 100) / kcalPerGram;
  }

  return MealFitRoom(
    calorieCap: cap,
    proteinTarget: grams(proteinPct, 4, slotCalories),
    carbCap: grams(carbsPct, 4, cap),
    fatCap: grams(fatsPct, 9, cap),
  );
}

/// True when [existing] is the same recipe by id or by name.
bool sameRecipe(String id, String name, NutritionMeal existing) {
  if (id.isNotEmpty && existing.id == id) return true;
  final a = name.trim().toLowerCase();
  final b = existing.name.trim().toLowerCase();
  return a.isNotEmpty && a == b;
}

/// The second and later copies of a name in [meals] carry the badge.
/// The first copy does not. Order is the list order.
bool showsAddedTwice(List<NutritionMeal> meals, NutritionMeal meal) {
  final name = meal.name.trim().toLowerCase();
  if (name.isEmpty) return false;
  for (final other in meals) {
    if (other.id == meal.id) return false;
    if (other.name.trim().toLowerCase() == name) return true;
  }
  return false;
}

/// Step size for a kitchen unit. Countable foods land on whole numbers.
double practicalStep(String? unit) {
  final u = (unit ?? "").trim().toLowerCase();
  switch (u) {
    case "oz":
    case "ounce":
    case "ounces":
      return 0.5;
    case "cup":
    case "cups":
      return 0.25;
    case "tbsp":
    case "tablespoon":
    case "tablespoons":
      return 0.5;
    case "tsp":
    case "teaspoon":
    case "teaspoons":
      return 0.25;
    case "lb":
    case "lbs":
    case "pound":
    case "pounds":
      return 0.25;
    case "g":
    case "gram":
    case "grams":
      return 5;
    case "ml":
      return 15;
    case "whole":
    case "egg":
    case "eggs":
    case "clove":
    case "cloves":
    case "slice":
    case "slices":
    case "spear":
    case "spears":
    case "medium":
    case "scoop":
    case "scoops":
    case "fillet":
    case "fillets":
    case "piece":
    case "pieces":
    case "cube":
    case "cubes":
    case "patty":
    case "patties":
    case "link":
    case "links":
    case "strip":
    case "strips":
    case "pinch":
      return 1;
    default:
      return u.isEmpty ? 0.1 : 0.25;
  }
}

double _clean(double v) => (v * 1000).round() / 1000;

/// Nearest kitchen step. Whole units (an egg, a slice) stay whole.
double nearestQty(double raw, double step) {
  if (raw <= 0 || step <= 0) return 0;
  return _clean((raw / step).round() * step);
}

/// Nearest practical amount that is not above [raw].
double snapQty(double raw, double step) {
  if (raw <= 0 || step <= 0) return 0;
  final nearest = nearestQty(raw, step);
  if (nearest <= raw * 1.001 + 1e-6) return nearest;
  return _clean((raw / step + 1e-9).floor() * step);
}

/// A protein food is held toward the slot protein target.
///
/// Catalog proteins count, and so does a food with at least half its
/// calories from protein when one unit is at least 40 kcal. A 7 kcal
/// garnish is not the protein in the meal. Cheese and oil are not.
bool isProteinFood(Ingredient ing) {
  final m = ing.macros;
  if (m == null || m.cals <= 0) return false;
  if ((ing.category ?? "").trim().toLowerCase() == "proteins") return true;
  if (m.cals < 40) return false;
  return m.p * 4 >= m.cals * 0.5;
}

bool _seasoning(Ingredient ing) {
  final m = ing.macros;
  return m != null && m.cals <= 0;
}

bool _fatty(Ingredient ing) {
  final m = ing.macros;
  if (m == null || m.cals <= 0) return false;
  return m.f * 9 >= m.cals * 0.25;
}

double _ratio(double value, double? cap) {
  if (cap == null || cap <= 0 || value <= 0) return double.infinity;
  return cap / value;
}

double _clampScale(Iterable<double> ratios) {
  var scale = double.infinity;
  for (final ratio in ratios) {
    if (ratio < scale) scale = ratio;
  }
  if (scale.isInfinite || scale.isNaN) scale = 1;
  if (scale > 3) scale = 3;
  if (scale < 0) scale = 0;
  return scale;
}

bool portionsOverBudget(MacroSnapshot macros, SlotBudget budget) {
  if (budget.calories != null && budget.calories! > 0 && macros.calories > budget.calories!) return true;
  if (budget.protein != null && budget.protein! > 0 && macros.protein > budget.protein! + 0.05) return true;
  if (budget.carbs != null && budget.carbs! > 0 && macros.carbs > budget.carbs! + 0.05) return true;
  if (budget.fats != null && budget.fats! > 0 && macros.fats > budget.fats! + 0.05) return true;
  return false;
}

/// Fit [ingredients] into [budget].
///
/// Protein foods are held toward [SlotBudget.protein] until the calorie
/// cap. Calories, carbs, and fat scale everything else. Fatty extras drop
/// out when the protein foods already use the fat cap, and the lean foods
/// stay. Rounding uses the nearest kitchen step when the whole meal still
/// fits, and rounds down otherwise. Whole units stay whole. Scale-up stops
/// at 3x. A result that would be empty, or still over the calorie cap,
/// has [ResizedPortions.fits] false.
///
/// With no caps, the recipe is returned as written.
ResizedPortions resizePortions({
  required List<Ingredient> ingredients,
  required int statedCalories,
  required double statedProtein,
  required double statedCarbs,
  required double statedFats,
  required SlotBudget budget,
}) {
  final base = [for (final ing in ingredients) ing];
  final computed = computeMacrosFromIngredients(base);
  final baseCal = (computed?.calories ?? statedCalories).toDouble();
  final baseC = computed?.carbs ?? statedCarbs;
  final baseF = computed?.fats ?? statedFats;
  final stated = computed ??
      MacroSnapshot(calories: statedCalories, protein: statedProtein, carbs: statedCarbs, fats: statedFats);

  if (!budget.constrains) {
    return ResizedPortions(scale: 1, ingredients: base, macros: stated);
  }

  final proteinTarget = budget.protein;
  final split = computed != null && proteinTarget != null && proteinTarget > 0 && base.any(isProteinFood);

  late final double unified;
  late final double proteinScale;
  late final double leanScale;
  late final double fattyScale;
  if (!split) {
    unified = _clampScale([
      _ratio(baseCal, budget.calories?.toDouble()),
      _ratio(baseC, budget.carbs),
      _ratio(baseF, budget.fats),
    ]);
    proteinScale = unified;
    leanScale = unified;
    fattyScale = unified;
  } else {
    final protein = _totals(base, (ing) => isProteinFood(ing));
    proteinScale = _clampScale([
      _ratio(protein.$2, proteinTarget),
      _ratio(protein.$1, budget.calories?.toDouble()),
      _ratio(protein.$3, budget.carbs),
    ]);
    final roomCal = _room(budget.calories?.toDouble(), protein.$1 * proteinScale);
    final roomCarb = _room(budget.carbs, protein.$3 * proteinScale);
    final roomFat = _room(budget.fats, protein.$4 * proteinScale);
    final maxSide = proteinScale > 1.001 ? 1.0 : 3.0;
    final others = _totals(base, (ing) => !_seasoning(ing) && !isProteinFood(ing));
    final together = _groupScale(
      calories: others.$1,
      carbs: others.$3,
      fats: others.$4,
      roomCal: roomCal,
      roomCarb: roomCarb,
      roomFat: roomFat,
      limitFat: true,
      maxScale: maxSide,
    );
    final leanFoods = base.where((ing) => !_seasoning(ing) && !isProteinFood(ing) && !_fatty(ing));
    if (together == 0 && roomFat <= 0 && leanFoods.any((ing) => (ing.macros?.cals ?? 0) > 0)) {
      final lean = _totals(base, (ing) => !_seasoning(ing) && !isProteinFood(ing) && !_fatty(ing));
      leanScale = _groupScale(
        calories: lean.$1,
        carbs: lean.$3,
        fats: lean.$4,
        roomCal: roomCal,
        roomCarb: roomCarb,
        roomFat: roomFat,
        limitFat: false,
        maxScale: maxSide,
      );
      fattyScale = 0;
    } else {
      leanScale = together;
      fattyScale = together;
    }
    unified = proteinScale;
  }

  double scaleOf(Ingredient ing) {
    if (_seasoning(ing)) return 1;
    if (!split) return unified;
    if (isProteinFood(ing)) return proteinScale;
    if (_fatty(ing)) return fattyScale;
    return leanScale;
  }

  List<Ingredient> apply(double Function(double raw, double step) roundQty) {
    return [
      for (final ing in base)
        () {
          final qty = (ing.qty ?? 0).toDouble();
          if (qty <= 0) return ing.copyWith(qty: 0);
          if (_seasoning(ing)) return ing;
          return ing.copyWith(qty: roundQty(qty * scaleOf(ing), practicalStep(ing.unit)));
        }(),
    ];
  }

  MacroSnapshot macrosOf(List<Ingredient> rounded) =>
      computeMacrosFromIngredients(rounded) ?? _scaledStated(stated, rounded, base);

  final nearest = apply(nearestQty);
  final nearestMacros = macrosOf(nearest);
  if (_portionFits(nearestMacros, nearest, base, budget, split: split)) {
    return ResizedPortions(
      scale: _labelScale(base, nearest, proteinScale, split, nearestMacros, baseCal),
      ingredients: nearest,
      macros: nearestMacros,
    );
  }

  final floored = apply(snapQty);
  final flooredMacros = macrosOf(floored);
  if (_portionFits(flooredMacros, floored, base, budget, split: split)) {
    return ResizedPortions(
      scale: _labelScale(base, floored, proteinScale, split, flooredMacros, baseCal),
      ingredients: floored,
      macros: flooredMacros,
    );
  }

  return ResizedPortions(
    scale: 0,
    ingredients: floored,
    macros: flooredMacros,
    fits: false,
  );
}

/// (calories, protein, carbs, fats) for the ingredients [take] selects.
(double, double, double, double) _totals(List<Ingredient> base, bool Function(Ingredient) take) {
  var calories = 0.0, protein = 0.0, carbs = 0.0, fats = 0.0;
  for (final ing in base) {
    if (_seasoning(ing) || !take(ing)) continue;
    final qty = (ing.qty ?? 0).toDouble();
    final m = ing.macros;
    if (m == null || qty <= 0) continue;
    calories += m.cals * qty;
    protein += m.p * qty;
    carbs += m.c * qty;
    fats += m.f * qty;
  }
  return (calories, protein, carbs, fats);
}

double _room(double? cap, double used) {
  if (cap == null || cap <= 0) return double.infinity;
  return cap - used;
}

double _groupScale({
  required double calories,
  required double carbs,
  required double fats,
  required double roomCal,
  required double roomCarb,
  required double roomFat,
  required bool limitFat,
  required double maxScale,
}) {
  final ratios = <double>[];
  if (calories > 0 && roomCal.isFinite) ratios.add(roomCal <= 0 ? 0 : roomCal / calories);
  if (carbs > 0 && roomCarb.isFinite) ratios.add(roomCarb <= 0 ? 0 : roomCarb / carbs);
  if (limitFat && fats > 0 && roomFat.isFinite) ratios.add(roomFat <= 0 ? 0 : roomFat / fats);
  if (ratios.isEmpty) return maxScale;
  return _clampScale([...ratios, maxScale]);
}

bool _portionFits(
  MacroSnapshot macros,
  List<Ingredient> rounded,
  List<Ingredient> base,
  SlotBudget budget, {
  required bool split,
}) {
  if (_zeroed(base, rounded)) return false;
  if (budget.calories != null && budget.calories! > 0 && macros.calories > budget.calories!) return false;
  if (budget.carbs != null && budget.carbs! > 0 && macros.carbs > budget.carbs! + 0.05) return false;
  if (split) {
    var fat = 0.0;
    for (final ing in rounded) {
      if (_seasoning(ing) || isProteinFood(ing)) continue;
      final m = ing.macros;
      if (m == null) continue;
      fat += m.f * (ing.qty ?? 0);
    }
    if (budget.fats != null && budget.fats! > 0 && fat > budget.fats! + 0.05) return false;
  } else if (budget.fats != null && budget.fats! > 0 && macros.fats > budget.fats! + 0.05) {
    return false;
  }
  return true;
}

bool _zeroed(List<Ingredient> base, List<Ingredient> rounded) {
  var baseCal = 0.0;
  var nextCal = 0.0;
  var anyMacro = false;
  for (var i = 0; i < base.length; i++) {
    final m = base[i].macros;
    if (m == null || m.cals <= 0) continue;
    anyMacro = true;
    baseCal += m.cals * (base[i].qty ?? 0);
    nextCal += m.cals * (rounded[i].qty ?? 0);
  }
  if (anyMacro) return baseCal > 0 && nextCal <= 0.01;
  var had = false;
  var left = false;
  for (var i = 0; i < base.length; i++) {
    if (_seasoning(base[i]) || (base[i].qty ?? 0) <= 0) continue;
    had = true;
    if ((rounded[i].qty ?? 0) > 0) left = true;
  }
  return had && !left;
}

double _labelScale(
  List<Ingredient> base,
  List<Ingredient> next,
  double proteinScale,
  bool split,
  MacroSnapshot macros,
  double baseCal,
) {
  var changed = false;
  for (var i = 0; i < base.length; i++) {
    final a = (base[i].qty ?? 0).toDouble();
    final b = (next[i].qty ?? 0).toDouble();
    if ((a - b).abs() > 0.001) changed = true;
  }
  if (!changed) return 1;
  if (split && (proteinScale - 1).abs() > 0.02) return _clean(proteinScale);
  if (baseCal <= 0) return 1.02;
  final ratio = macros.calories / baseCal;
  if ((ratio - 1).abs() > 0.02) return _clean(ratio);
  return 1.02;
}

/// When an ingredient has no per-unit macros, shrink the stated totals by
/// how far the countable amounts actually moved, and round down.
MacroSnapshot _scaledStated(MacroSnapshot stated, List<Ingredient> rounded, List<Ingredient> base) {
  double baseQty = 0, newQty = 0;
  for (var i = 0; i < base.length; i++) {
    final b = (base[i].qty ?? 0).toDouble();
    final n = (rounded[i].qty ?? 0).toDouble();
    if (b <= 0) continue;
    baseQty += b;
    newQty += n;
  }
  final ratio = baseQty == 0 ? 1.0 : newQty / baseQty;
  return MacroSnapshot(
    calories: (stated.calories * ratio).floor(),
    protein: (stated.protein * ratio * 10).floor() / 10,
    carbs: (stated.carbs * ratio * 10).floor() / 10,
    fats: (stated.fats * ratio * 10).floor() / 10,
  );
}

/// A client's copy of a library meal, fitted to [budget]. The library meal
/// itself is not modified. Base portions stay on [NutritionMeal.ingredients]
/// so the original recipe is still there; the fitted amounts live on
/// [NutritionMeal.scaledIngredients].
///
/// Null when the meal cannot fit without emptying it or crossing the
/// calorie cap. The caller leaves the plan unchanged.
NutritionMeal? mealFittedToBudget(MealDef meal, SlotBudget budget) {
  final resized = resizePortions(
    ingredients: meal.ingredients,
    statedCalories: meal.calories,
    statedProtein: meal.protein,
    statedCarbs: meal.carbs,
    statedFats: meal.fats,
    budget: budget,
  );
  if (!resized.fits) return null;
  return NutritionMeal(
    id: meal.id,
    name: meal.name,
    calories: meal.calories,
    protein: meal.protein,
    carbs: meal.carbs,
    fats: meal.fats,
    ingredients: meal.ingredients,
    instructions: meal.instructions,
    notes: meal.notes,
    isCustom: meal.isCustom,
    targetCalories: budget.calories,
    scale: resized.scale,
    scaledIngredients: resized.ingredients,
    scaledMacros: resized.macros,
    photoDataUrl: meal.photoDataUrl,
  );
}

/// Plain-text ingredient lines for the copy button.
String ingredientListAsText(List<Ingredient> ingredients) {
  return ingredients
      .map((ing) {
        final qty = ing.qty == null ? "" : " (${fmtQty(ing.qty)}${ing.unit != null && ing.unit!.isNotEmpty ? " ${ing.unit}" : ""})";
        return "- ${ing.item}$qty";
      })
      .join("\n");
}
