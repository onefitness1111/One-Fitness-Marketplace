import "package:flutter/gestures.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";

import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/nutrition_display.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/hidden_widgets.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/trainer/clients/client_food_log_view.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test(
    "a missing layout is today's order and still shows both number groups",
    () {
      const shown = NutritionDisplay();
      expect(shown.widgetOrder, NutritionLogWidgets.defaultOrder);
      expect(shown.hiddenWidgets, isEmpty);
      expect(shown.layoutIsDefault, isTrue);
      expect(shown.toJson(), {"hideCalories": false, "hideMacros": false});

      final legacy = NutritionDisplay.fromJson({
        "hideCalories": true,
        "hideMacros": false,
      });
      expect(legacy.hideCalories, isTrue);
      expect(legacy.hideMacros, isFalse);
      expect(legacy.widgetOrder, NutritionLogWidgets.defaultOrder);
      expect(legacy.hiddenWidgets, isEmpty);

      final messy = NutritionDisplay.fromJson({
        "logLayout": {
          "order": ["meals", "nope", "ring", "meals", "budget"],
          "hidden": ["macros", "nope", "macros", 3],
        },
      });
      expect(messy.widgetOrder, [
        "meals",
        "ring",
        "budget",
        "targets",
        "guidelines",
        "macros",
      ]);
      expect(messy.hiddenWidgets, ["macros"]);
      expect(messy.showCalories, isTrue);
      expect(messy.showMacros, isTrue);
    },
  );

  test(
    "drag reorder keeps hidden blocks in place and round-trips in the saved object",
    () {
      final display = const NutritionDisplay(
        hideCalories: true,
      ).hiding("budget");
      final visible = visibleNutritionLogIds(
        order: display.widgetOrder,
        hidden: display.hiddenWidgets,
        hasContent: (id) => id != NutritionLogWidgets.guidelines,
      );
      // Budget is hidden and guidelines have nothing to show, so the list
      // the client can drag is targets, dial, macros, meals, with the switch
      // still sitting above the dial.
      expect(visible, [
        NutritionLogWidgets.targets,
        NutritionLogWidgets.ring,
        NutritionLogWidgets.macros,
        NutritionLogWidgets.meals,
      ]);
      expect(nutritionLogVisualOrder(visible, includeSwitch: true), [
        NutritionLogWidgets.targets,
        null,
        NutritionLogWidgets.ring,
        NutritionLogWidgets.macros,
        NutritionLogWidgets.meals,
      ]);

      // Meals is the last row of that shorter list (targets, switch, dial,
      // macros, meals). Dropping it at the top reports newIndex 0. The
      // switch stays out of the saved order, and the hidden budget stays put.
      final moved = applyNutritionLogReorder(
        order: display.widgetOrder,
        visible: visible,
        includeSwitch: true,
        oldIndex: 4,
        newIndex: 0,
      );
      expect(moved.first, NutritionLogWidgets.meals);
      expect(moved, contains(NutritionLogWidgets.budget));
      expect(
        visibleNutritionLogIds(
          order: moved,
          hidden: const ["budget"],
          hasContent: (id) => id != NutritionLogWidgets.guidelines,
        ),
        [
          NutritionLogWidgets.meals,
          NutritionLogWidgets.targets,
          NutritionLogWidgets.ring,
          NutritionLogWidgets.macros,
        ],
      );

      final saved = display.copyWith(widgetOrder: moved).hiding("ring");
      final json = saved.toJson();
      expect(json["hideCalories"], isTrue);
      expect(json["logLayout"], isA<Map>());
      final back = NutritionDisplay.fromJson(json);
      expect(back.widgetOrder, moved);
      expect(back.hiddenWidgets, ["budget", "ring"]);
      expect(back.hideCalories, isTrue);
      expect(back.showing("ring").hiddenWidgets, ["budget"]);
    },
  );

  test(
    "an old hide choice becomes hidden blocks, and a shared row round-trips",
    () {
      final adopted = const NutritionDisplay(
        hideCalories: true,
        hideMacros: true,
      ).adoptingLegacyHides();
      expect(adopted.hideCalories, isFalse);
      expect(adopted.hideMacros, isFalse);
      expect(adopted.hiddenWidgets, ["budget", "ring", "macros"]);
      expect(adopted.toJson()["logLayout"], isA<Map>());

      final paired = adopted.copyWith(
        hiddenWidgets: const [],
        rowPairs: const [
          ["targets", "budget"],
        ],
      );
      final back = NutritionDisplay.fromJson(paired.toJson());
      expect(back.rowPairs, [
        ["targets", "budget"],
      ]);
      expect(back.hideCalories, isFalse);
      final refused = NutritionDisplay.fromJson({
        "logLayout": {
          "pairs": [
            ["meals", "ring"],
            ["targets", "budget"],
            ["nope", "ring"],
          ],
        },
      });
      expect(refused.rowPairs, [
        ["meals", "ring"],
        ["targets", "budget"],
      ]);
    },
  );

  test("dropping the switch does not change the saved order", () {
    final next = applyNutritionLogReorder(
      order: NutritionLogWidgets.defaultOrder,
      visible: NutritionLogWidgets.defaultOrder,
      includeSwitch: true,
      oldIndex: 3,
      newIndex: 0,
    );
    expect(next, NutritionLogWidgets.defaultOrder);
  });

  testWidgets("default order matches today's page", (tester) async {
    await _pump(tester);

    final keys = [
      "nutrition-widget-targets",
      "nutrition-widget-budget",
      "nutrition-widget-guidelines",
      "nutrition-log-switch",
      "nutrition-widget-ring",
      "nutrition-widget-macros",
      "nutrition-widget-meals",
    ];
    for (var i = 1; i < keys.length; i++) {
      expect(
        _top(tester, keys[i]),
        greaterThan(_top(tester, keys[i - 1])),
        reason: "${keys[i]} should sit below ${keys[i - 1]}",
      );
    }
    expect(find.text("My guidelines"), findsOneWidget);
    expect(find.text("GUIDELINES"), findsNothing);
    expect(find.text("Tap to read ⌄"), findsOneWidget);
    expect(find.text("Snacks & Smoothies"), findsWidgets);
  });

  testWidgets("a block with nothing to show leaves no gap", (tester) async {
    final container = await _pump(tester);
    final plan = container.read(clientRecordProvider).nutrition!;
    container
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            nutrition: NutritionPlan(
              trainingTargets: plan.trainingTargets,
              restTargets: plan.restTargets,
              mealBudgets: plan.mealBudgets,
              breakfast: plan.breakfast,
            ),
          ),
        );
    await tester.pump();

    expect(find.byKey(const Key("nutrition-widget-guidelines")), findsNothing);
    expect(find.text("My guidelines"), findsNothing);
    expect(
      _top(tester, "nutrition-log-switch"),
      greaterThan(_top(tester, "nutrition-widget-budget")),
    );
    expect(
      _top(tester, "nutrition-widget-ring"),
      greaterThan(_top(tester, "nutrition-log-switch")),
    );

    container
        .read(clientRecordProvider.notifier)
        .update((r) => r.copyWith(clearNutrition: true));
    await tester.pump();
    expect(find.byKey(const Key("nutrition-widget-targets")), findsNothing);
    expect(find.byKey(const Key("nutrition-widget-budget")), findsNothing);
    expect(find.byKey(const Key("nutrition-log-switch")), findsNothing);
    expect(find.byKey(const Key("nutrition-widget-ring")), findsOneWidget);
    expect(find.byKey(const Key("nutrition-widget-meals")), findsOneWidget);
    expect(find.textContaining("Nutritional Assessment"), findsOneWidget);
  });

  testWidgets("a long press then a drag saves the new order on the client record", (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(400, 3200));
    final before = _top(tester, "nutrition-widget-budget");
    final guidelinesBefore = _top(tester, "nutrition-widget-guidelines");
    expect(before, lessThan(guidelinesBefore));

    final tile = find.byKey(const Key("nutrition-widget-budget"));
    await tester.ensureVisible(tile);
    final start = tester.getCenter(tile);
    final guidelines = find.byKey(const Key("nutrition-widget-guidelines"));
    final gapY = tester.getBottomLeft(guidelines).dy + 6;
    await _holdAndDrag(tester, start, Offset(start.dx, gapY));

    final display = container.read(clientRecordProvider).nutritionDisplay;
    expect(display.widgetOrder, isNot(NutritionLogWidgets.defaultOrder));
    expect(
      display.widgetOrder.indexOf(NutritionLogWidgets.budget),
      greaterThan(display.widgetOrder.indexOf(NutritionLogWidgets.guidelines)),
    );
    final saved = NutritionDisplay.fromJson(display.toJson());
    expect(saved.widgetOrder, display.widgetOrder);
    expect(saved.toJson()["logLayout"], isA<Map>());

    await tester.pump();
    expect(
      _top(tester, "nutrition-widget-budget"),
      greaterThan(_top(tester, "nutrition-widget-guidelines")),
    );
  });

  testWidgets("single and double tap do not hide a block", (tester) async {
    final container = await _pump(tester);
    final budget = find.textContaining("CALORIE BUDGET");
    await tester.ensureVisible(budget);
    await tester.tap(budget);
    await tester.pump();
    expect(
      container.read(clientRecordProvider).nutritionDisplay.hiddenWidgets,
      isEmpty,
    );
    await tester.tap(budget);
    await tester.pump();
    expect(
      container.read(clientRecordProvider).nutritionDisplay.hiddenWidgets,
      isEmpty,
    );
    expect(find.textContaining("CALORIE BUDGET"), findsOneWidget);
    expect(find.text("Show Calorie budget"), findsNothing);

    await tester.ensureVisible(find.text("Tap to read ⌄"));
    await tester.tap(find.text("Tap to read ⌄"));
    await tester.pump();
    expect(find.text("Tap to read ⌄"), findsNothing);
    expect(
      container.read(clientRecordProvider).nutritionDisplay.hiddenWidgets,
      isEmpty,
    );
  });

  testWidgets("triple tap hides a block and the page can show it again", (
    tester,
  ) async {
    final container = await _pump(tester);
    await _tapTimes(tester, find.textContaining("CALORIE BUDGET"), 3);
    _expectHiddenListAtBottom(tester);

    final hidden = container.read(clientRecordProvider).nutritionDisplay;
    expect(hidden.hiddenWidgets, ["budget"]);
    expect(find.textContaining("CALORIE BUDGET"), findsNothing);
    expect(find.byKey(const Key("nutrition-widget-budget")), findsNothing);
    expect(find.byKey(const Key("nutrition-widget-meals")), findsOneWidget);
    expect(find.text("Show Calorie budget"), findsOneWidget);
    expect(hidden.toJson()["logLayout"], isA<Map>());

    await tester.ensureVisible(find.byKey(const Key("nutrition-show-budget")));
    await tester.tap(find.byKey(const Key("nutrition-show-budget")));
    await tester.pump();

    final shown = container.read(clientRecordProvider).nutritionDisplay;
    expect(shown.hiddenWidgets, isEmpty);
    expect(shown.layoutIsDefault, isTrue);
    expect(shown.toJson().containsKey("logLayout"), isFalse);
    expect(find.textContaining("CALORIE BUDGET"), findsOneWidget);
    expect(find.text("Show Calorie budget"), findsNothing);
  });

  testWidgets("search opens on All when the sheet was opened from a meal", (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester, size: const Size(400, 3200));
    final add = find.byIcon(Icons.add).first;
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();

    expect(find.text("Add to Breakfast"), findsOneWidget);
    if (find.text("Dismiss").evaluate().isNotEmpty) {
      await tester.tap(find.text("Dismiss"));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(ChoiceChip, "Search"));
    await tester.pumpAndSettle();
    if (find.text("Dismiss").evaluate().isNotEmpty) {
      await tester.tap(find.text("Dismiss"));
      await tester.pumpAndSettle();
    }

    final all = tester.widget<ChoiceChip>(
      find.byKey(const Key("food-search-meal-all")),
    );
    final breakfast = tester.widget<ChoiceChip>(
      find.byKey(const Key("food-search-meal-breakfast")),
    );
    expect(all.selected, isTrue);
    expect(breakfast.selected, isFalse);
    expect(find.byKey(const Key("food-search-meal-lunch")), findsOneWidget);
    expect(find.byKey(const Key("food-search-meal-dinner")), findsOneWidget);
    expect(find.text("Any diet"), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key("food-search-meal-snacks")),
      120,
      scrollable: find.ancestor(
        of: find.byKey(const Key("food-search-meal-all")),
        matching: find.byType(Scrollable),
      ),
    );
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const Key("food-search-meal-snacks")))
          .selected,
      isFalse,
    );
    expect(find.text("Any diet"), findsOneWidget);
    expect(find.text("Vegetarian"), findsOneWidget);
  });

  testWidgets("grocery lists only chosen meals, using the fitted amount", (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(400, 3200));
    container
        .read(clientRecordProvider.notifier)
        .update(
          (r) => r.copyWith(
            myMeals: {
              "dinner": [
                const NutritionMeal(
                  id: "mine-steak",
                  name: "Steak plate",
                  ingredients: [
                    Ingredient(item: "Sirloin steak", qty: 6, unit: "oz"),
                  ],
                  scaledIngredients: [
                    Ingredient(item: "Sirloin steak", qty: 8, unit: "oz"),
                  ],
                ),
              ],
            },
          ),
        );
    await tester.pump();

    await tester.ensureVisible(
      find.byKey(const Key("nutrition-segment-grocery")),
    );
    await tester.tap(find.byKey(const Key("nutrition-segment-grocery")));
    await tester.pump();

    expect(find.text("Sirloin steak"), findsOneWidget);
    expect(find.text("8 oz"), findsOneWidget);
    expect(find.text("6 oz"), findsNothing);
    expect(find.text("Whole eggs"), findsNothing);
    expect(find.text("Chicken breast"), findsNothing);
    expect(find.text("Whey protein powder"), findsNothing);
    expect(find.text("Copy"), findsOneWidget);
    expect(find.text("GROCERY LIST"), findsOneWidget);
    expect(find.text("Eggs & Oatmeal"), findsNothing);
  });

  testWidgets(
    "triple tap hides the dial, and the targets row keeps its numbers",
    (tester) async {
      final container = await _pump(tester, size: const Size(400, 3200));
      expect(find.text("Hide calories"), findsNothing);
      expect(find.text("Hide macros"), findsNothing);

      await _tapTimes(tester, find.byKey(const Key("calorie-ring-center")), 3);

      expect(
        container.read(clientRecordProvider).nutritionDisplay.hiddenWidgets,
        ["ring"],
      );
      expect(find.byKey(const Key("nutrition-widget-ring")), findsNothing);
      expect(find.byKey(const Key("nutrition-widget-budget")), findsOneWidget);
      expect(find.byKey(const Key("nutrition-widget-macros")), findsOneWidget);
      expect(find.text("CAL"), findsOneWidget);
      expect(find.text("H2O"), findsOneWidget);
      expect(find.text("Protein"), findsOneWidget);
      expect(find.text("Show Calorie dial"), findsOneWidget);
      expect(find.text("HIDDEN WIDGETS"), findsOneWidget);
    },
  );

  testWidgets(
    "hiding every block shows Add a widget, which opens the hidden list",
    (tester) async {
      final container = await _pump(tester, size: const Size(400, 2400));
      container
          .read(clientRecordProvider.notifier)
          .update(
            (r) => r.copyWith(
              nutritionDisplay: const NutritionDisplay(
                hiddenWidgets: NutritionLogWidgets.defaultOrder,
              ),
            ),
          );
      await tester.pump();

      expect(find.byKey(const Key("nutrition-widget-meals")), findsNothing);
      expect(find.byKey(const Key("nutrition-widget-ring")), findsNothing);
      expect(find.text("Add a widget"), findsOneWidget);
      expect(find.text("HIDDEN WIDGETS"), findsNothing);
      expect(find.byKey(const Key("nutrition-log-switch")), findsOneWidget);

      await tester.tap(find.text("Add a widget"));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("hidden-widgets-sheet")), findsOneWidget);
      expect(find.text("Show Meals"), findsOneWidget);
      await tester.tap(find.byKey(const Key("nutrition-sheet-show-meals")));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key("nutrition-widget-meals")), findsOneWidget);
    },
  );

  testWidgets(
    "dropping one block on another shares the row, including the meal log",
    (tester) async {
      final container = await _pump(tester, size: const Size(400, 3200));
      final from = tester.getCenter(
        find.byKey(const Key("nutrition-drag-budget")),
      );
      final onto = tester.getCenter(
        find.byKey(const Key("nutrition-widget-targets")),
      );
      await _holdAndDrag(tester, from, onto);

      final display = container.read(clientRecordProvider).nutritionDisplay;
      expect(display.rowPairs, [
        ["targets", "budget"],
      ]);
      expect(
        find.byKey(const Key("shared-row-targets-budget")),
        findsOneWidget,
      );
      expect(find.text("Full width"), findsWidgets);

      await tester.ensureVisible(find.byKey(const Key("nutrition-drag-meals")));
      final meals = tester.getCenter(
        find.byKey(const Key("nutrition-drag-meals")),
      );
      final ring = tester.getCenter(
        find.byKey(const Key("nutrition-widget-ring")),
      );
      await _holdAndDrag(tester, meals, ring);
      final after = container.read(clientRecordProvider).nutritionDisplay;
      expect(
        after.rowPairs.any((pair) => pair.contains("meals") && pair.contains("ring")),
        isTrue,
      );
      expect(find.byKey(const Key("shared-row-ring-meals")), findsOneWidget);
      expect(find.text("0/550"), findsOneWidget);
      expect(find.byKey(const Key("meal-add-breakfast")), findsOneWidget);
    },
  );

  testWidgets("a half-width meal log lists each slot, opens its foods, and still deletes", (
    tester,
  ) async {
    final container = await _pump(tester, size: const Size(320, 2600));
    final today = foodLogDate(DateTime.now());
    container.read(clientRecordProvider.notifier).update(
      (r) => r.copyWith(
        nutritionDisplay: const NutritionDisplay(
          rowPairs: [
            ["ring", "meals"],
          ],
        ),
        foodLog: r.foodLog.add(
          today,
          "breakfast",
          const FoodLogItem(
            id: "oats",
            name: "Oats",
            qty: 1,
            unit: "bowl",
            calories: 420,
            protein: 15,
            carbs: 60,
            fats: 8,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text("420/550"), findsOneWidget);
    expect(find.text("0/700"), findsOneWidget);
    expect(find.byKey(const Key("meal-slot-snacks")), findsOneWidget);
    final add = tester.getRect(find.byKey(const Key("meal-add-breakfast")));
    expect(add.right, lessThanOrEqualTo(320));
    expect(add.width, greaterThanOrEqualTo(28));
    expect(find.text("Oats"), findsNothing);

    await tester.ensureVisible(find.byKey(const Key("meal-slot-breakfast")));
    await tester.tap(find.byKey(const Key("meal-slot-breakfast")));
    await tester.pumpAndSettle();
    expect(find.text("Oats"), findsOneWidget);

    await tester.drag(find.byKey(const Key("meal-logged-oats")), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text("Oats"), findsNothing);
    expect(find.text("0/550"), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key("meal-add-lunch")));
    await tester.tap(find.byKey(const Key("meal-add-lunch")));
    await tester.pumpAndSettle();
    expect(find.text("Add to Lunch"), findsOneWidget);
  });

  testWidgets(
    "a coach still sees the food when the client hid the meals block",
    (tester) async {
      final today = foodLogDate(DateTime.now());
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(trainerClientRecordsProvider.notifier).setAll({
        "client-1": ClientRecord(
          id: "client-1",
          nutritionDisplay: NutritionDisplay(
            widgetOrder: const [
              "meals",
              "ring",
              "targets",
              "budget",
              "guidelines",
              "macros",
            ],
            hiddenWidgets: const ["meals", "ring"],
          ),
          foodLog: FoodLog(
            days: {
              today: {
                "dinner": [
                  const FoodLogItem(
                    id: "log-1",
                    name: "Salmon plate",
                    qty: 1,
                    unit: "plate",
                    calories: 640,
                    protein: 42,
                    carbs: 30,
                    fats: 28,
                  ),
                ],
              },
            },
          ),
        ),
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: ClientFoodLogView(clientId: "client-1")),
          ),
        ),
      );
      await tester.pump();

      expect(find.text("Salmon plate"), findsOneWidget);
      expect(find.textContaining("640 kcal"), findsWidgets);
      expect(find.text("Show Meals"), findsNothing);
    },
  );
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  Size size = const Size(400, 2800),
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: NutritionTab())),
    ),
  );
  await tester.pump();
  return container;
}

double _top(WidgetTester tester, String key) =>
    tester.getTopLeft(find.byKey(Key(key))).dy;

Future<void> _holdAndDrag(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(from);
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 80));
  await gesture.moveTo(to);
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _tapTimes(WidgetTester tester, Finder finder, int times) async {
  await tester.ensureVisible(finder);
  for (var i = 0; i < times; i++) {
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void _expectHiddenListAtBottom(WidgetTester tester) {
  final top = tester.getTopLeft(find.text("HIDDEN WIDGETS")).dy;
  expect(top, greaterThan(tester.getBottomLeft(find.text("SOURCES")).dy));
  expect(
    top,
    greaterThan(
      tester.getBottomLeft(find.byKey(const Key("nutrition-widget-meals"))).dy,
    ),
  );
  expect(
    top,
    greaterThan(tester.getBottomLeft(find.text(WidgetLayoutHint.text)).dy),
  );
}
