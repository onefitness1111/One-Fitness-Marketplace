import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/meal_resize.dart";
import "package:onefitness/core/utils/nutrition_utils.dart";
import "package:onefitness/data/models/meal_def.dart";
import "package:onefitness/data/models/nutrition_plan.dart";

Ingredient steak(num oz) => Ingredient(
      item: "Sirloin steak",
      qty: oz,
      unit: "oz",
      category: "proteins",
      macros: const IngredientMacros(cals: 55, p: 7.7, c: 0, f: 2.5),
    );

Ingredient eggs(num count) => Ingredient(
      item: "Eggs",
      qty: count,
      unit: "whole",
      category: "proteins",
      macros: const IngredientMacros(cals: 72, p: 6.3, c: 0.4, f: 4.8),
    );

Ingredient rice(num cups) => Ingredient(
      item: "Cooked white rice",
      qty: cups,
      unit: "cup",
      category: "grains",
      macros: const IngredientMacros(cals: 205, p: 4.3, c: 45, f: 0.4),
    );

Ingredient pinch() => const Ingredient(
      item: "Salt & pepper",
      qty: 1,
      unit: "pinch",
      category: "spices",
      macros: IngredientMacros(cals: 0, p: 0, c: 0, f: 0),
    );

NutritionMeal mealOf(List<Ingredient> ings, {List<Ingredient>? scaled}) {
  var calories = 0;
  var protein = 0.0, carbs = 0.0, fats = 0.0;
  for (final ing in ings) {
    final qty = (ing.qty ?? 0).toDouble();
    calories += ((ing.macros?.cals ?? 0) * qty).round();
    protein += (ing.macros?.p ?? 0) * qty;
    carbs += (ing.macros?.c ?? 0) * qty;
    fats += (ing.macros?.f ?? 0) * qty;
  }
  return NutritionMeal(
    id: "t",
    name: "Test meal",
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
    ingredients: ings,
    scaledIngredients: scaled,
  );
}

SlotBudget breakfast550() => SlotBudget.forSlot(
      slotCalories: 550,
      proteinPct: "30",
      carbsPct: "45",
      fatsPct: "25",
    );

Ingredient spinach() => const Ingredient(
      item: "Spinach",
      qty: 1,
      unit: "cup",
      category: "vegetables",
      macros: IngredientMacros(cals: 7, p: 0.9, c: 1.1, f: 0.1),
    );

Ingredient pepper() => const Ingredient(
      item: "Bell pepper, diced",
      qty: 0.25,
      unit: "cup",
      category: "vegetables",
      macros: IngredientMacros(cals: 30, p: 1, c: 7, f: 0.3),
    );

Ingredient cheddar() => const Ingredient(
      item: "Shredded cheddar cheese",
      qty: 0.25,
      unit: "cup",
      category: "dairy",
      macros: IngredientMacros(cals: 455, p: 28, c: 1.5, f: 37),
    );

Ingredient oil() => const Ingredient(
      item: "Olive oil",
      qty: 1,
      unit: "tsp",
      category: "fats",
      macros: IngredientMacros(cals: 40, p: 0, c: 0, f: 4.5),
    );

void main() {
  test("veggie egg scramble stays in proportion, keeps every ingredient, and respects the fat cap", () {
    final base = [eggs(3), spinach(), pepper(), cheddar(), oil()];
    final resized = resizePortions(
      ingredients: base,
      statedCalories: 384,
      statedProtein: 27,
      statedCarbs: 4.4,
      statedFats: 28.3,
      budget: breakfast550(),
    );
    final fatCap = 550 * 0.25 / 9;

    expect(resized.fits, isTrue);
    expect(resized.ingredients[0].qty, 1);
    expect(resized.ingredients[0].qty! <= 6, isTrue);
    expect(resized.ingredients[1].qty, 0.5);
    expect(resized.ingredients[2].qty, 0.25);
    expect(resized.ingredients[3].qty, 0.25);
    expect(resized.ingredients[4].qty, 0.5);
    for (final ing in resized.ingredients) {
      expect(ing.qty! > 0, isTrue, reason: ing.item);
    }
    expect(resized.macros.calories, 217);
    expect(resized.macros.calories, lessThanOrEqualTo(550 * portionCapTolerance));
    expect(resized.macros.fats, 16.4);
    expect(resized.macros.fats, lessThanOrEqualTo(fatCap * portionCapTolerance + 0.05));
    expect(base[0].qty, 3);
  });

  test("greek yogurt bowl fills the 550 kcal breakfast without crossing it", () {
    final resized = resizePortions(
      ingredients: [
        const Ingredient(item: "Plain Greek yogurt", qty: 1, unit: "cup", category: "dairy", macros: IngredientMacros(cals: 130, p: 23, c: 9, f: 1)),
        const Ingredient(item: "Rolled oats", qty: 0.5, unit: "cup", category: "grains", macros: IngredientMacros(cals: 300, p: 10, c: 54, f: 5)),
        const Ingredient(item: "Honey", qty: 1, unit: "tbsp", category: "pantry", macros: IngredientMacros(cals: 64, p: 0, c: 17, f: 0)),
        const Ingredient(item: "Mixed berries", qty: 0.5, unit: "cup", category: "fruits", macros: IngredientMacros(cals: 70, p: 1, c: 17, f: 0.5)),
        const Ingredient(item: "Chia seeds", qty: 1, unit: "tbsp", category: "fats", macros: IngredientMacros(cals: 58, p: 2, c: 5, f: 3.7)),
      ],
      statedCalories: 437,
      statedProtein: 30.5,
      statedCarbs: 66.5,
      statedFats: 7.5,
      budget: breakfast550(),
    );
    expect(resized.fits, isTrue);
    expect(resized.ingredients.map((i) => i.qty).toList(), [1.75, 0.25, 0.5, 0.25, 0.5]);
    expect(resized.macros.calories, 381);
    expect(resized.macros.protein, 44);
    expect(resized.macros.carbs, 44.5);
    expect(resized.macros.fats, 5);
    expect(resized.macros.calories, lessThanOrEqualTo(550));
    expect(resized.macros.carbs, lessThanOrEqualTo(61.9));
    expect(resized.macros.protein, greaterThan(30.5));
  });

  test("nearest kitchen step is kept when the meal still fits, otherwise it rounds down", () {
    final up = resizePortions(
      ingredients: [steak(6), pinch()],
      statedCalories: 330,
      statedProtein: 46.2,
      statedCarbs: 0,
      statedFats: 15,
      budget: const SlotBudget(calories: 440),
    );
    expect(up.ingredients.first.qty, 8);

    final down = resizePortions(
      ingredients: [eggs(3)],
      statedCalories: 216,
      statedProtein: 18.9,
      statedCarbs: 1.2,
      statedFats: 14.4,
      budget: const SlotBudget(calories: 150),
    );
    expect(down.ingredients.single.qty, 2);
    expect(down.macros.calories, lessThanOrEqualTo(150));
  });

  test("whole items stay whole and a meal that would be emptied is not saved", () {
    final fitted = resizePortions(
      ingredients: [eggs(3)],
      statedCalories: 216,
      statedProtein: 18.9,
      statedCarbs: 1.2,
      statedFats: 14.4,
      budget: const SlotBudget(calories: 200),
    );
    expect(fitted.ingredients.single.qty! % 1, 0);

    final tooSmall = resizePortions(
      ingredients: [eggs(1)],
      statedCalories: 72,
      statedProtein: 6.3,
      statedCarbs: 0.4,
      statedFats: 4.8,
      budget: const SlotBudget(calories: 50),
    );
    expect(tooSmall.fits, isFalse);
    expect(
      mealFittedToBudget(
        MealDef(
          id: "egg",
          name: "One egg",
          mealType: "snacks",
          calories: 72,
          protein: 6.3,
          carbs: 0.4,
          fats: 4.8,
          ingredients: [eggs(1)],
        ),
        const SlotBudget(calories: 50),
      ),
      isNull,
    );
  });

  test("scale-up stops at 3x and a meal with no calorie box stays as written", () {
    final even = resizePortions(
      ingredients: [steak(1)],
      statedCalories: 55,
      statedProtein: 7.7,
      statedCarbs: 0,
      statedFats: 2.5,
      budget: const SlotBudget(calories: 5000),
    );
    expect(even.ingredients.single.qty, 3);
    expect(even.fits, isTrue);

    final boosted = resizePortions(
      ingredients: [steak(1)],
      statedCalories: 55,
      statedProtein: 7.7,
      statedCarbs: 0,
      statedFats: 2.5,
      budget: const SlotBudget(calories: 5000, protein: 200),
    );
    expect(boosted.ingredients.single.qty, 2);
    expect(boosted.fits, isTrue);

    final asWritten = resizePortions(
      ingredients: [eggs(3), oil()],
      statedCalories: 256,
      statedProtein: 18.9,
      statedCarbs: 1.2,
      statedFats: 18.9,
      budget: const SlotBudget(),
    );
    expect(asWritten.scale, 1);
    expect(asWritten.ingredients[0].qty, 3);
    expect(asWritten.ingredients[1].qty, 1);
  });

  test("the calorie cap is the smaller of the slot remainder and the day remainder", () {
    final room = mealFitRoom(
      slotCalories: 550,
      chosenCalories: 200,
      dayCalories: 2500,
      loggedCalories: 400,
      proteinPct: "30",
      carbsPct: "45",
      fatsPct: "25",
    );
    expect(room.calorieCap, 350);
    expect(room.proteinTarget, closeTo(550 * 0.30 / 4, 0.001));
    expect(room.carbCap, closeTo(350 * 0.45 / 4, 0.001));
    expect(room.fatCap, closeTo(350 * 0.25 / 9, 0.001));
    expect(room.noRoom, isFalse);

    final dayBinds = mealFitRoom(
      slotCalories: 550,
      chosenCalories: 0,
      dayCalories: 2500,
      loggedCalories: 2400,
      proteinPct: "30",
    );
    expect(dayBinds.calorieCap, 100);

    final full = mealFitRoom(slotCalories: 550, chosenCalories: 600, dayCalories: 2500, loggedCalories: 0);
    expect(full.noRoom, isTrue);

    final open = mealFitRoom(slotCalories: null, chosenCalories: 0);
    expect(open.asWritten, isTrue);
    expect(open.budget.constrains, isFalse);
  });

  test("a second copy of the same name is marked, and the first is not", () {
    const first = NutritionMeal(id: "a", name: "Greek Yogurt Protein Bowl");
    const second = NutritionMeal(id: "b", name: "greek yogurt protein bowl");
    const other = NutritionMeal(id: "c", name: "Veggie Egg Scramble");
    final meals = [first, second, other];
    expect(showsAddedTwice(meals, first), isFalse);
    expect(showsAddedTwice(meals, second), isTrue);
    expect(showsAddedTwice(meals, other), isFalse);
    expect(sameRecipe("a", "Something else", first), isTrue);
    expect(sameRecipe("nope", "Greek Yogurt Protein Bowl", other), isFalse);
  });

  test("6 oz of steak fitted upward lands on 8 oz and not over", () {
    final resized = resizePortions(
      ingredients: [steak(6), pinch()],
      statedCalories: 330,
      statedProtein: 46.2,
      statedCarbs: 0,
      statedFats: 15,
      budget: const SlotBudget(calories: 440),
    );

    expect(resized.ingredients.first.qty, 8);
    expect(resized.ingredients.last.qty, 1);
    expect(resized.macros.calories, lessThanOrEqualTo(440));
    expect(resized.macros.calories, greaterThanOrEqualTo(400));
  });

  test("rounding down keeps a too-big meal under the budget", () {
    final resized = resizePortions(
      ingredients: [eggs(3)],
      statedCalories: 216,
      statedProtein: 18.9,
      statedCarbs: 1.2,
      statedFats: 14.4,
      budget: const SlotBudget(calories: 150),
    );
    expect(resized.ingredients.single.qty, 2);
    expect(resized.macros.calories, lessThanOrEqualTo(150));
  });

  test("the grocery list adds the fitted amounts, not the base recipe", () {
    final fitted = mealOf([steak(6)], scaled: [steak(8)]);
    final another = mealOf([steak(4)]);
    final lines = buildGroceryList([fitted, another]);

    expect(lines, hasLength(1));
    expect(lines.single.item, "Sirloin steak");
    expect(lines.single.unit, "oz");
    expect(lines.single.qty, 12);
  });

  test("one chosen meal shows its fitted steak, not the 6 oz base", () {
    final lines = buildGroceryList([mealOf([steak(6)], scaled: [steak(8)])]);
    expect(lines.single.qty, 8);
  });
}
