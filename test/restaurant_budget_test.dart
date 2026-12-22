import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/core/utils/meal_resize.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/features/client/plans/restaurant_sheet.dart";

const _loggedNone = MacroSnapshot(calories: 0, protein: 0, carbs: 0, fats: 0);

NutritionPlan _plan() => const NutritionPlan(
  trainingTargets: MacroTargets(
    calories: "2000",
    protein: "40",
    carbs: "30",
    fats: "30",
  ),
  restTargets: MacroTargets(
    calories: "1600",
    protein: "35",
    carbs: "40",
    fats: "25",
  ),
  mealBudgets: DaySplit(
    training: {"lunch": "600", "snacks": "180", "smoothies": "120"},
    rest: {"lunch": "400", "snacks": "100", "smoothies": "80"},
  ),
);

void _expectClose(double? actual, double? expected) {
  if (expected == null) {
    expect(actual, isNull);
  } else {
    expect(actual, closeTo(expected, 0.001));
  }
}

void _expectBudget(SlotBudget actual, SlotBudget expected) {
  expect(actual.calories, expected.calories);
  _expectClose(actual.protein, expected.protein);
  _expectClose(actual.carbs, expected.carbs);
  _expectClose(actual.fats, expected.fats);
}

FoodLogItem _dish(
  String name,
  int calories,
  double protein, {
  double carbs = 10,
  double fats = 8,
}) {
  return FoodLogItem(
    id: name,
    name: name,
    qty: 1,
    unit: "serving",
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
  );
}

void main() {
  test("with nothing logged, the cap is the meal allotment", () {
    final request = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "lunch",
      logged: _loggedNone,
    );
    _expectBudget(
      request.budget,
      SlotBudget.forSlot(
        slotCalories: 600,
        proteinPct: "40",
        carbsPct: "30",
        fatsPct: "30",
      ),
    );
    expect(request.proteinTarget, closeTo(60, 0.001));
    expect(request.nothingLeft, isFalse);
  });

  test("the cap is the smaller of the meal and what is left today", () {
    final request = restaurantRequest(
      mealCalories: 600,
      proteinPct: "40",
      carbsPct: "30",
      fatsPct: "30",
      dayCalories: 2000,
      logged: const MacroSnapshot(
        calories: 1700,
        protein: 180,
        carbs: 40,
        fats: 50,
      ),
    );

    // Day left: 300 kcal, 20 g protein, 110 g carbs, about 16.7 g fat.
    // Meal caps: 600 kcal, 60 g protein, 45 g carbs, 20 g fat.
    expect(request.budget.calories, 300);
    expect(request.budget.protein, closeTo(20, 0.001));
    expect(request.budget.carbs, closeTo(45, 0.001));
    expect(request.budget.fats, closeTo(2000 * 0.3 / 9 - 50, 0.001));
    expect(request.proteinTarget, closeTo(60, 0.001));
    expect(request.nothingLeft, isFalse);
  });

  test("a used-up day is a calm empty state, not a search", () {
    final request = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "lunch",
      logged: const MacroSnapshot(
        calories: 2100,
        protein: 180,
        carbs: 100,
        fats: 40,
      ),
    );
    expect(request.nothingLeft, isTrue);
    expect(request.budget.calories, isNull);
    expect(request.budget.protein, isNull);
  });

  test("no day target keeps the meal allotment even when food is logged", () {
    final request = restaurantRequest(
      mealCalories: 600,
      proteinPct: "40",
      carbsPct: "30",
      fatsPct: "30",
      logged: const MacroSnapshot(
        calories: 1800,
        protein: 150,
        carbs: 80,
        fats: 40,
      ),
    );
    _expectBudget(
      request.budget,
      SlotBudget.forSlot(
        slotCalories: 600,
        proteinPct: "40",
        carbsPct: "30",
        fatsPct: "30",
      ),
    );
    expect(request.nothingLeft, isFalse);
  });

  test("no meal allotment uses what is left of the day", () {
    final request = restaurantRequest(
      proteinPct: "40",
      carbsPct: "30",
      fatsPct: "30",
      dayCalories: 2000,
      logged: const MacroSnapshot(
        calories: 500,
        protein: 40,
        carbs: 20,
        fats: 10,
      ),
    );
    expect(request.budget.calories, 1500);
    expect(request.budget.protein, closeTo(160, 0.001));
    expect(request.budget.carbs, closeTo(130, 0.001));
    expect(request.budget.fats, closeTo(2000 * 0.3 / 9 - 10, 0.001));
    expect(request.proteinTarget, isNull);
    expect(request.nothingLeft, isFalse);
  });

  test("no plan and no targets leaves the search unlimited", () {
    final request = restaurantRequestForPlan(
      plan: null,
      dayType: "training",
      slot: "dinner",
      logged: const MacroSnapshot(
        calories: 900,
        protein: 40,
        carbs: 80,
        fats: 30,
      ),
    );
    expect(request.budget.constrains, isFalse);
    expect(request.nothingLeft, isFalse);
    expect(request.proteinTarget, isNull);
  });

  test("rest day uses the rest targets, not the training ones", () {
    final logged = const MacroSnapshot(
      calories: 200,
      protein: 10,
      carbs: 20,
      fats: 5,
    );
    final training = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "lunch",
      logged: logged,
    );
    final rest = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "rest",
      slot: "lunch",
      logged: logged,
    );
    expect(training.budget.calories, 600);
    expect(rest.budget.calories, 400);
    expect(training.proteinTarget, closeTo(60, 0.001));
    expect(rest.proteinTarget, closeTo(35, 0.001));
  });

  test("the snacks row adds smoothies, then still respects the day", () {
    final open = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "snacks",
      logged: _loggedNone,
      combineSnacksAndSmoothies: true,
    );
    expect(open.budget.calories, 300);
    expect(open.proteinTarget, closeTo(30, 0.001));

    final snacksOnly = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "snacks",
      logged: _loggedNone,
    );
    expect(snacksOnly.budget.calories, 180);

    final tight = restaurantRequestForPlan(
      plan: _plan(),
      dayType: "training",
      slot: "snacks",
      logged: const MacroSnapshot(
        calories: 1900,
        protein: 40,
        carbs: 40,
        fats: 20,
      ),
      combineSnacksAndSmoothies: true,
    );
    expect(tight.budget.calories, 100);
    expect(tight.nothingLeft, isFalse);
  });

  test("a macro that is used up is sent as zero and blocks that macro", () {
    final request = restaurantRequest(
      mealCalories: 600,
      proteinPct: "40",
      carbsPct: "30",
      fatsPct: "30",
      dayCalories: 2000,
      logged: const MacroSnapshot(
        calories: 800,
        protein: 250,
        carbs: 20,
        fats: 10,
      ),
    );
    expect(request.nothingLeft, isFalse);
    expect(request.budget.calories, 600);
    expect(request.budget.protein, 0);
    expect(request.proteinTarget, closeTo(60, 0.001));

    final body = restaurantBudgetBody(
      slot: "lunch",
      budget: request.budget,
      proteinTarget: request.proteinTarget,
    );
    expect(body["slot"], "lunch");
    expect(body["protein"], 0);
    expect(body["proteinTarget"], closeTo(60, 0.001));
    expect(body["calories"], 600);

    final heavy = _dish("Chicken plate", 500, 40);
    final light = _dish("Sparkling water", 10, 0, carbs: 0, fats: 0);
    expect(restaurantItemFits(heavy, request.budget), isFalse);
    expect(restaurantItemFits(light, request.budget), isTrue);
  });

  test(
    "over the caps is dropped and low protein stays, ordered toward the target",
    () {
      const budget = SlotBudget(
        calories: 500,
        protein: 40,
        carbs: 50,
        fats: 20,
      );
      final low = _dish("Side salad", 160, 4);
      final best = _dish("Grilled salmon", 480, 37);
      final overCalories = _dish("Burger combo", 800, 35);
      final overProtein = _dish("Protein platter", 400, 55);
      final overCarbs = _dish("Pasta", 450, 15, carbs: 80);
      final overFat = _dish("Cheese plate", 450, 20, fats: 30);

      expect(restaurantItemFits(low, budget), isTrue);
      expect(restaurantItemFits(best, budget), isTrue);
      expect(restaurantItemFits(overCalories, budget), isFalse);
      expect(restaurantItemFits(overProtein, budget), isFalse);
      expect(restaurantItemFits(overCarbs, budget), isFalse);
      expect(restaurantItemFits(overFat, budget), isFalse);
      expect(restaurantItemFits(_dish("Almost", 400, 40.4), budget), isTrue);

      final ordered = sortRestaurantItems([low, overCalories, best], 40);
      // Sort does not remove the over-calorie dish. The sheet filters first.
      expect(ordered, hasLength(3));
      expect(ordered.map((item) => item.name).toList(), [
        "Grilled salmon",
        "Burger combo",
        "Side salad",
      ]);
      final fitting = [
        low,
        best,
      ].where((item) => restaurantItemFits(item, budget)).toList();
      expect(
        sortRestaurantItems(fitting, 40).map((item) => item.name).toList(),
        ["Grilled salmon", "Side salad"],
      );
    },
  );

  test(
    "equal protein distance prefers the higher protein, then the original order",
    () {
      final lower = _dish("Wrap", 400, 20);
      final higher = _dish("Steak", 450, 40);
      expect(
        sortRestaurantItems([
          lower,
          higher,
        ], 30).map((item) => item.name).toList(),
        ["Steak", "Wrap"],
      );

      final first = _dish("Bowl A", 400, 25);
      final second = _dish("Bowl B", 420, 25);
      expect(
        sortRestaurantItems([
          first,
          second,
        ], 30).map((item) => item.name).toList(),
        ["Bowl A", "Bowl B"],
      );
      expect(
        sortRestaurantItems([
          first,
          second,
        ], null).map((item) => item.name).toList(),
        ["Bowl A", "Bowl B"],
      );
    },
  );

  test("a search point prefers the phone, then the saved home, then nothing", () {
    final phone = restaurantOrigin(
      device: (lat: 34.1, lng: -118.3),
      homeLat: 34.05,
      homeLng: -118.25,
    );
    expect(phone?.lat, 34.1);
    expect(phone?.lng, -118.3);
    expect(restaurantLocationFields(phone), {"lat": 34.1, "lng": -118.3});

    final home = restaurantOrigin(device: null, homeLat: 34.05, homeLng: -118.25);
    expect(home?.lat, 34.05);
    expect(home?.lng, -118.25);

    // A latitude with no longitude is not a point, and neither is a
    // coordinate off the map. The search then sends nothing.
    expect(restaurantOrigin(homeLat: 34.05, homeLng: null), isNull);
    final none = restaurantOrigin(
      device: (lat: 120, lng: 10),
      homeLat: null,
      homeLng: -118.25,
    );
    expect(none, isNull);
    expect(restaurantLocationFields(none), isEmpty);

    final fellBack = restaurantOrigin(
      device: (lat: 90.5, lng: 0),
      homeLat: 34.05,
      homeLng: -118.25,
    );
    expect(fellBack?.lat, 34.05);
    expect(fellBack?.lng, -118.25);
  });

  test("places sort nearest first and keep one with no distance", () {
    final ordered = sortByMiles<({String name, double? miles})>(
      [
        (name: "Far", miles: 12.2),
        (name: "Missing", miles: null),
        (name: "Here", miles: 0),
        (name: "Near", miles: 0.4),
        (name: "Bad", miles: -1),
      ],
      (item) => item.miles,
    );
    expect(ordered.map((place) => place.name).toList(), [
      "Here",
      "Near",
      "Far",
      "Missing",
      "Bad",
    ]);
  });

  test("the same distance keeps the original place order", () {
    final ordered = sortByMiles<({String name, double? miles})>(
      [
        (name: "A", miles: 1.5),
        (name: "B", miles: 1.5),
        (name: "C", miles: 0.4),
      ],
      (item) => item.miles,
    );
    expect(ordered.map((place) => place.name).toList(), ["C", "A", "B"]);
    expect(
      sortByMiles<({String name, double? miles})>(
        [
          (name: "A", miles: null),
          (name: "B", miles: null),
        ],
        (item) => item.miles,
      ).map((place) => place.name).toList(),
      ["A", "B"],
    );
  });

  test("a distance reads as miles", () {
    expect(restaurantMilesLabel(0.4), "0.4 mi");
    expect(restaurantMilesLabel(0.04), "< 0.1 mi");
    expect(restaurantMilesLabel(0), "< 0.1 mi");
    expect(restaurantMilesLabel(2), "2.0 mi");
    expect(restaurantMilesLabel(12.4), "12 mi");
    expect(restaurantMilesLabel(null), "");
    expect(restaurantMilesLabel(-3), "");
    expect(restaurantMilesLabel(double.nan), "");
  });

  test("the snacks row allotment is the two boxes added together", () {
    const budgets = {"snacks": "180", "smoothies": "120", "lunch": "600"};
    expect(
      allotmentCalories(budgets, "snacks", combineSnacksAndSmoothies: true),
      300,
    );
    expect(allotmentCalories(budgets, "snacks"), 180);
    expect(
      allotmentCalories(budgets, "lunch", combineSnacksAndSmoothies: true),
      600,
    );
    expect(
      allotmentCalories(
        const {"snacks": ""},
        "snacks",
        combineSnacksAndSmoothies: true,
      ),
      isNull,
    );
  });

  test("client copy does not say the suggestions were produced for them", () {
    final banned = RegExp(
      r"\b(ai|generated|automatic|automatically)\b",
      caseSensitive: false,
    );
    final lines = [
      restaurantRoomMessage(DateTime.now()),
      restaurantRoomMessage(DateTime.now().subtract(const Duration(days: 2))),
      restaurantEmptyMenuMessage,
      restaurantEmptyFullMenuMessage,
      restaurantOverBudgetLabel,
      "Fits my budget",
      "Full menu",
      "No room left",
      "Search the restaurant by its map name. Suggestions stay around 400 kcal.",
      "Search the restaurant by its map name. The full menu for this meal is shown, including items over 400 kcal.",
      "Estimate",
      restaurantMilesLabel(0.4),
      restaurantMilesLabel(0.04),
      restaurantMilesLabel(12.4),
    ];
    expect(lines.first, contains("today's calories"));
    expect(lines[1], contains("this day's calories"));
    for (final line in lines) {
      expect(banned.hasMatch(line), isFalse, reason: line);
      expect(mentionsAi(line), isFalse, reason: line);
    }
  });

  testWidgets("a used-up day shows a note and does not offer search", (
    tester,
  ) async {
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SizedBox(
            height: 320,
            child: RestaurantSheetPreview(
              slot: "dinner",
              label: "Dinner",
              budget: const SlotBudget(),
              nothingLeft: true,
              nothingLeftMessage: restaurantRoomMessage(DateTime.now()),
            ),
          ),
        ),
      ),
    );
    expect(find.text("Search"), findsNothing);
    expect(find.text("Fits my budget"), findsOneWidget);
    expect(find.text("Full menu"), findsOneWidget);
    expect(find.text("No room left"), findsOneWidget);
    expect(find.textContaining("today's calories"), findsOneWidget);
    expect(find.text("Estimate"), findsNothing);

    final heading = tester.widget<Text>(find.text("No room left"));
    expect(heading.style?.color, AppColors.gold);
    final note = tester.widget<Text>(
      find.byKey(const Key("restaurant-nothing-left")),
    );
    expect(note.style?.color, isNot(AppColors.danger));
  });
}
