import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/nutrition/food_log_view.dart";
import "package:onefitness/core/nutrition/ingredient_log.dart";
import "package:onefitness/core/utils/food_catalog.dart";
import "package:onefitness/data/models/food_log.dart";

void main() {
  test("feta with no macros keeps the estimate and derives calories", () {
    final numbers = mergeIngredientMacros(
      protein: null,
      carbs: null,
      fats: null,
      ai: {"ok": true, "protein": 4, "carbs": 1.2, "fats": 6, "calories": 80},
    );
    expect(numbers.protein, 4);
    expect(numbers.carbs, 1.2);
    expect(numbers.fats, 6);
    expect(numbers.calories, 75);
    expect(numbers.proteinFromAi, isTrue);
    expect(numbers.carbsFromAi, isTrue);
    expect(numbers.fatsFromAi, isTrue);
    expect(numbers.caloriesFromAi, isTrue);

    final item = foodLogItemFromIngredient(
      name: "Feta cheese",
      quantity: 1,
      protein: numbers.protein,
      carbs: numbers.carbs,
      fats: numbers.fats,
      calories: numbers.calories,
      estimated: true,
      idSuffix: "1",
    );
    expect(item.qty, 1);
    expect(item.unit, "oz");
    expect(item.id, "est-ing-1");
    expect(foodLogEntryIsEstimated(item), isTrue);
    expect(customIngredientTitle(item), "Feta cheese · 1 oz");

    final log = const FoodLog().add("2026-12-02", "lunch", item).rememberIngredient(item);
    expect(log.totalsFor("2026-12-02").calories, 75);
    expect(log.totalsFor("2026-12-02").protein, 4);
    expect(log.totalsForSlot("2026-12-02", "lunch").fats, 6);
    expect(log.myFoods.single.name, "Feta cheese");
    expect(log.myFoods.single.calories, 75);
    expect(log.recents.single.name, "Feta cheese");

    final again = FoodLog.fromJson(log.toJson());
    expect(again.myFoods.single.protein, 4);
    expect(again.lines("2026-12-02", "lunch").single.calories, 75);
    expect(foodNameMatchesQuery(again.myFoods.single.name, "feta"), isTrue);
  });

  test("typed carbs stay put and the rest is filled for 6 oz of mango", () {
    final numbers = mergeIngredientMacros(
      protein: null,
      carbs: 25,
      fats: null,
      ai: {"ok": true, "protein": 1.2, "carbs": 40, "fats": 0.6},
    );
    expect(numbers.protein, 1.2);
    expect(numbers.carbs, 25);
    expect(numbers.fats, 0.6);
    expect(numbers.proteinFromAi, isTrue);
    expect(numbers.carbsFromAi, isFalse);
    expect(numbers.fatsFromAi, isTrue);
    expect(numbers.calories, caloriesFromMacros(1.2, 25, 0.6));
    expect(numbers.caloriesFromAi, isTrue);

    final item = foodLogItemFromIngredient(
      name: "Mango",
      quantity: 6,
      protein: numbers.protein,
      carbs: numbers.carbs,
      fats: numbers.fats,
      calories: numbers.calories,
      estimated: numbers.anyFromAi,
      idSuffix: "6",
    );
    final log = const FoodLog().add("2026-12-02", "breakfast", item).rememberIngredient(item);
    expect(log.totalsFor("2026-12-02").carbs, 25);
    expect(log.myFoods.single.carbs, closeTo(25 / 6, 0.001));
    expect(log.myFoods.single.calories, closeTo(numbers.calories / 6, 0.001));
    expect(customIngredientTitle(item), "Mango · 6 oz");
  });

  test("a typed zero is kept and a failed estimate leaves blanks at zero", () {
    final kept = mergeIngredientMacros(
      protein: 0,
      carbs: null,
      fats: 2,
      ai: {"ok": true, "protein": 9, "carbs": 4, "fats": 9},
    );
    expect(kept.protein, 0);
    expect(kept.carbs, 4);
    expect(kept.fats, 2);
    expect(kept.proteinFromAi, isFalse);
    expect(kept.carbsFromAi, isTrue);

    final failed = mergeIngredientMacros(
      protein: null,
      carbs: 25,
      fats: null,
      ai: {"ok": false},
    );
    expect(failed.protein, 0);
    expect(failed.carbs, 25);
    expect(failed.fats, 0);
    expect(failed.anyFromAi, isFalse);
    expect(failed.calories, 100);
  });

  test("ounces reject zero and blank, and an older log without my foods still loads", () {
    expect(readIngredientAmount("1.5"), 1.5);
    expect(readIngredientAmount("0"), isNull);
    expect(readIngredientAmount(""), isNull);
    expect(readIngredientCalories("80.4"), 80);

    final old = FoodLog.fromJson({
      "days": {
        "2026-12-02": {
          "dinner": [
            {"id": "log-1", "name": "Rice", "qty": 1, "unit": "cup", "calories": 200, "protein": 4, "carbs": 45, "fats": 0},
          ],
        },
      },
    });
    expect(old.myFoods, isEmpty);
    expect(old.totalsFor("2026-12-02").calories, 200);
    expect(old.toJson().containsKey("myFoods"), isFalse);

    final kept = old.add("2026-12-02", "dinner", const FoodLogItem(
      id: "log-2",
      name: "Rice",
      qty: 1,
      unit: "cup",
      calories: 200,
      protein: 4,
      carbs: 45,
      fats: 0,
    ));
    expect(kept.myFoods, isEmpty);
  });

  test("remembering the same name replaces the older copy and logging something else keeps it", () {
    final first = foodLogItemFromIngredient(
      name: "Feta cheese",
      quantity: 1,
      protein: 4,
      carbs: 1,
      fats: 6,
      calories: 74,
      estimated: false,
      idSuffix: "a",
    );
    final second = foodLogItemFromIngredient(
      name: "Feta cheese",
      quantity: 2,
      protein: 10,
      carbs: 2,
      fats: 12,
      calories: 158,
      estimated: false,
      idSuffix: "b",
    );
    final log = const FoodLog()
        .add("2026-12-02", "lunch", first)
        .rememberIngredient(first)
        .add("2026-12-02", "dinner", second)
        .rememberIngredient(second);
    expect(log.myFoods, hasLength(1));
    expect(log.myFoods.single.protein, 5);
    expect(log.lines("2026-12-02", "lunch"), hasLength(1));
    expect(log.lines("2026-12-02", "dinner"), hasLength(1));
    expect(log.remove("2026-12-02", "lunch", first.id).myFoods, hasLength(1));
  });

  test("a saved whole line shows as quantity and estimates as a count", () {
    expect(ingredientUnits, ["oz", "quantity", "cup", "tsp", "tbsp", "slice"]);
    expect(ingredientUnitLabel("whole"), "quantity");
    expect(ingredientUnitLabel("quantity"), "quantity");
    expect(ingredientUnitChoice("whole"), "quantity");
    expect(ingredientEstimateUnit("quantity"), "whole");
    expect(ingredientEstimateUnit("whole"), "whole");
    expect(ingredientEstimateUnit("oz"), "oz");

    final item = foodLogItemFromIngredient(
      name: "Peach",
      quantity: 2,
      unit: "whole",
      protein: 1,
      carbs: 15,
      fats: 0,
      calories: 64,
      estimated: false,
      idSuffix: "peach",
    );
    expect(customIngredientTitle(item), "Peach · 2 quantity");
    expect(
      IngredientLine(
        id: "1",
        name: "Peach",
        qty: 2,
        unit: "whole",
        protein: 1,
        carbs: 15,
        fats: 0,
        fiber: 2,
        calories: 64,
        estimated: false,
      ).label,
      "Peach · 2 quantity",
    );
  });
}
