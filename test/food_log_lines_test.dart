import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/nutrition/food_log_view.dart";
import "package:onefitness/core/nutrition/ingredient_log.dart";
import "package:onefitness/core/nutrition/plate_weight.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/meal_def.dart";
import "package:onefitness/data/models/nutrition_plan.dart";

void main() {
  test(
    "a meal keeps its ingredient lines through json, and an older entry still loads",
    () {
      const lines = [
        MyMealLine(
          name: "Chicken",
          qty: 6,
          unit: "oz",
          calories: 200,
          protein: 36,
          carbs: 0,
          fats: 6,
        ),
        MyMealLine(
          name: "Rice",
          qty: 1,
          unit: "cup",
          calories: 200,
          protein: 4,
          carbs: 44,
          fats: 1,
          fiber: 2,
        ),
      ];
      final loggedAt = DateTime(2026, 12, 14, 7, 42);
      final item = FoodLogItem(
        id: "log-meal-1",
        name: "Chicken bowl",
        qty: 1,
        unit: "meal",
        calories: 400,
        protein: 40,
        carbs: 44,
        fats: 7,
        fiber: 2,
        lines: lines,
        loggedAt: loggedAt,
        note: "  6 oz chicken, rice under the chicken  ",
      );

      final again = FoodLogItem.fromJson(item.toJson())!;
      expect(again.lines, hasLength(2));
      expect(again.lines.first.name, "Chicken");
      expect(again.lines.first.qty, 6);
      expect(again.lines.first.unit, "oz");
      expect(again.lines.first.calories, 200);
      expect(again.lines.first.protein, 36);
      expect(again.lines.last.fiber, 2);
      expect(again.fiber, 2);
      expect(again.loggedAt, isNotNull);
      expect(foodLogLoggedAtLabel(again.loggedAt), "7:42 AM");
      expect(again.toJson()["lines"], hasLength(2));
      expect(again.toJson()["loggedAt"], isA<String>());
      expect(again.note, "6 oz chicken, rice under the chicken");
      expect(again.toJson()["note"], "6 oz chicken, rice under the chicken");

      final old = FoodLogItem.fromJson({
        "id": "log-meal-old",
        "name": "Turkey wrap",
        "qty": 1,
        "unit": "meal",
        "calories": 450,
        "protein": 30,
        "carbs": 40,
        "fats": 16,
      })!;
      expect(old.lines, isEmpty);
      expect(old.loggedAt, isNull);
      expect(old.note, isEmpty);
      expect(old.toJson().containsKey("lines"), isFalse);
      expect(old.toJson().containsKey("loggedAt"), isFalse);
      expect(old.toJson().containsKey("note"), isFalse);

      final day = const FoodLog().add("2026-12-14", "lunch", old);
      final stored = FoodLog.fromJson(
        day.toJson(),
      ).lines("2026-12-14", "lunch").single;
      expect(stored.name, "Turkey wrap");
      expect(stored.lines, isEmpty);
      expect(stored.loggedAt, isNotNull);
      expect(stored.note, isEmpty);

      final noted = FoodLogItem.fromJson({
        "id": "snap-1",
        "name": "Chicken plate",
        "qty": 1,
        "unit": "plate",
        "calories": 540,
        "note": "  ${"a" * 400}  ",
      })!;
      expect(noted.note.length, 300);
      final kept = const FoodLog().add("2026-12-14", "dinner", noted);
      expect(kept.lines("2026-12-14", "dinner").single.note, noted.note);
      expect(kept.recents.single.note, noted.note);
    },
  );

  test("logging a built meal or a saved meal keeps every ingredient", () {
    const egg = IngredientLine(
      id: "1",
      name: "Eggs",
      qty: 2,
      unit: "quantity",
      protein: 12,
      carbs: 1,
      fats: 10,
      fiber: 0,
      calories: 142,
      estimated: false,
    );
    const toast = IngredientLine(
      id: "2",
      name: "Toast",
      qty: 1,
      unit: "slice",
      protein: 3,
      carbs: 14,
      fats: 1,
      fiber: 1,
      calories: 77,
      estimated: true,
    );
    final built = selectionFromLines(
      lines: const [egg, toast],
      mealName: "Eggs and toast",
      idSuffix: "9",
    );
    expect(built.item.unit, "meal");
    expect(built.item.name, "Eggs and toast");
    expect(built.item.id, startsWith("est-"));
    expect(built.item.lines, hasLength(2));
    expect(built.item.lines.first.qty, 2);
    expect(built.item.lines.last.fiber, 1);
    expect(built.item.calories, 219);

    final single = selectionFromLines(lines: const [egg], idSuffix: "1");
    expect(single.item.unit, "quantity");
    expect(single.item.lines, isEmpty);
    expect(single.item.name, "Eggs");

    final saved = foodLogItemFromMeal(
      const MyMeal(
        name: "Eggs and toast",
        lines: [
          MyMealLine(
            name: "Eggs",
            qty: 2,
            unit: "quantity",
            calories: 142,
            protein: 12,
            carbs: 1,
            fats: 10,
          ),
          MyMealLine(
            name: "Toast",
            qty: 1,
            unit: "slice",
            calories: 77,
            protein: 3,
            carbs: 14,
            fats: 1,
            fiber: 1,
          ),
        ],
      ),
      idSuffix: "4",
    );
    expect(saved.lines, hasLength(2));
    expect(saved.lines.last.unit, "slice");
    expect(customIngredientTitle(saved), "Eggs and toast");
  });

  test(
    "catalog meals, plan meals, plate foods, and restaurant items keep their lines",
    () {
      final catalog = foodLogItemFromCatalogMeal(
        const MealDef(
          id: "oats",
          name: "Overnight oats",
          mealType: "breakfast",
          calories: 420,
          protein: 22,
          carbs: 54,
          fats: 12,
          ingredients: [
            Ingredient(
              item: "Oats",
              qty: 0.5,
              unit: "cup",
              macros: IngredientMacros(cals: 300, p: 10, c: 54, f: 6),
            ),
            Ingredient(
              item: "Milk",
              qty: 1,
              unit: "cup",
              macros: IngredientMacros(cals: 120, p: 8, c: 12, f: 5),
            ),
          ],
        ),
        idSuffix: "c",
      );
      expect(catalog.unit, "serving");
      expect(catalog.lines, hasLength(2));
      expect(catalog.lines.first.calories, 150);
      expect(catalog.lines.last.name, "Milk");

      final plan = foodLogItemFromPlanMeal(
        const NutritionMeal(
          id: "wrap",
          name: "Turkey wrap",
          calories: 500,
          protein: 40,
          carbs: 40,
          fats: 16,
          ingredients: [
            Ingredient(
              item: "Turkey",
              qty: 4,
              unit: "oz",
              macros: IngredientMacros(cals: 40, p: 8, c: 0, f: 1),
            ),
            Ingredient(
              item: "Tortilla",
              qty: 1,
              unit: "whole",
              macros: IngredientMacros(cals: 140, p: 4, c: 24, f: 3),
            ),
          ],
        ),
        idSuffix: "p",
      );
      expect(plan.lines, hasLength(2));
      expect(plan.lines.first.calories, 160);
      expect(plan.lines.first.protein, 32);

      final plate = foodLogLinesFromPlateFoods(const [
        PlateFoodPortion(
          name: "Chicken",
          grams: 150,
          calories: 250,
          protein: 40,
          carbs: 0,
          fats: 8,
        ),
        PlateFoodPortion(
          name: "Rice",
          grams: 200,
          calories: 260,
          protein: 5,
          carbs: 58,
          fats: 1,
        ),
      ], "oz");
      expect(plate, hasLength(2));
      expect(plate.first.unit, "oz");
      expect(plate.first.qty, closeTo(5.3, 0.05));
      expect(plate.last.qty, closeTo(7.1, 0.05));
      expect(
        foodLogLinesFromPlateFoods(const [
          PlateFoodPortion(
            name: "Salad",
            grams: 180,
            calories: 90,
            protein: 3,
            carbs: 8,
            fats: 5,
          ),
        ], "oz"),
        isEmpty,
      );

      final dish = restaurantFoodLogItem({
        "name": "Chicken plate",
        "calories": 540,
        "protein": 40,
        "carbs": 44,
        "fats": 14,
        "items": [
          {
            "name": "Chicken",
            "qty": 6,
            "unit": "oz",
            "calories": 280,
            "protein": 36,
            "carbs": 0,
            "fats": 12,
          },
          {
            "name": "Rice",
            "quantity": 1,
            "unit": "cup",
            "calories": 200,
            "protein": 4,
            "carbs": 44,
            "fats": 1,
            "fiber": 1,
          },
        ],
      });
      expect(dish.lines, hasLength(2));
      expect(dish.lines.last.fiber, 1);
      expect(
        restaurantFoodLogItem({
          "name": "Soup",
          "calories": 180,
          "protein": 8,
          "carbs": 20,
          "fats": 6,
        }).lines,
        isEmpty,
      );
    },
  );

  test("an older entry falls back to a saved meal with the same name", () {
    const savedLines = [
      MyMealLine(
        name: "Turkey",
        qty: 4,
        unit: "oz",
        calories: 180,
        protein: 28,
        carbs: 0,
        fats: 4,
      ),
      MyMealLine(
        name: "Tortilla",
        qty: 1,
        unit: "whole",
        calories: 140,
        protein: 4,
        carbs: 24,
        fats: 3,
      ),
    ];
    final saved = const MyMeal(name: "Turkey wrap", lines: savedLines);
    const old = FoodLogItem(
      id: "log-meal-old",
      name: "turkey wrap",
      qty: 1,
      unit: "meal",
      calories: 450,
      protein: 32,
      carbs: 38,
      fats: 16,
    );
    final matched = foodLogLineView(old, savedMeals: [saved]);
    expect(matched.fromSavedMeal, isTrue);
    expect(matched.missing, isFalse);
    expect(matched.lines, savedLines);
    expect(matched.canExpand, isTrue);

    const gone = FoodLogItem(
      id: "log-meal-gone",
      name: "Pasta bowl",
      qty: 1,
      unit: "meal",
      calories: 600,
      protein: 25,
      carbs: 80,
      fats: 18,
    );
    final missing = foodLogLineView(gone, savedMeals: [saved]);
    expect(missing.lines, isEmpty);
    expect(missing.missing, isTrue);
    expect(missing.fromSavedMeal, isFalse);

    const oats = FoodLogItem(
      id: "oats",
      name: "Turkey wrap",
      qty: 1,
      unit: "cup",
      calories: 150,
      protein: 5,
      carbs: 27,
      fats: 3,
    );
    final single = foodLogLineView(oats, savedMeals: [saved]);
    expect(single.canExpand, isFalse);
    expect(single.lines, isEmpty);

    const kept = FoodLogItem(
      id: "log-meal-new",
      name: "Turkey wrap",
      qty: 1,
      unit: "meal",
      calories: 320,
      protein: 32,
      carbs: 24,
      fats: 7,
      lines: [
        MyMealLine(
          name: "Turkey",
          qty: 5,
          unit: "oz",
          calories: 220,
          protein: 34,
          carbs: 0,
          fats: 5,
        ),
      ],
    );
    final stored = foodLogLineView(kept, savedMeals: [saved]);
    expect(stored.fromSavedMeal, isFalse);
    expect(stored.lines, hasLength(1));
    expect(stored.lines.single.qty, 5);

    const planItem = FoodLogItem(
      id: "log-plan",
      name: "Overnight oats",
      qty: 1,
      unit: "serving",
      calories: 420,
      protein: 18,
      carbs: 66,
      fats: 11,
    );
    final fromPlan = foodLogLineView(
      planItem,
      savedMeals: const [],
      planMeals: [
        const NutritionMeal(
          id: "oats",
          name: "Overnight oats",
          ingredients: [
            Ingredient(
              item: "Oats",
              qty: 0.5,
              unit: "cup",
              macros: IngredientMacros(cals: 300, p: 10, c: 54, f: 6),
            ),
            Ingredient(
              item: "Milk",
              qty: 1,
              unit: "cup",
              macros: IngredientMacros(cals: 120, p: 8, c: 12, f: 5),
            ),
          ],
        ),
      ],
    );
    expect(fromPlan.fromSavedMeal, isTrue);
    expect(fromPlan.lines.map((line) => line.name), ["Oats", "Milk"]);

    const feta = FoodLogItem(
      id: "log-feta",
      name: "Feta cheese",
      qty: 1,
      unit: "serving",
      calories: 75,
      protein: 4,
      carbs: 1,
      fats: 6,
    );
    final oneLine = foodLogLineView(
      feta,
      savedMeals: const [
        MyMeal(
          name: "Feta cheese",
          lines: [
            MyMealLine(
              name: "Feta cheese",
              qty: 1,
              unit: "oz",
              calories: 75,
              protein: 4,
              carbs: 1,
              fats: 6,
            ),
          ],
        ),
      ],
    );
    expect(oneLine.canExpand, isFalse);
  });
}
