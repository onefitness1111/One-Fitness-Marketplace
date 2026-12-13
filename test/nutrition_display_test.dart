import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/nutrition_display.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/hidden_widgets.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/trainer/clients/client_food_log_view.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  test("a missing or unreadable choice shows both", () {
    const shown = NutritionDisplay();
    expect(shown.showCalories, isTrue);
    expect(shown.showMacros, isTrue);
    expect(shown.toJson(), {"hideCalories": false, "hideMacros": false});

    for (final raw in <Object?>[
      null,
      "both",
      <String, Object?>{},
      {"hideCalories": false, "hideMacros": false},
      {"hideCalories": "true", "hideMacros": 1},
      {"hideCalories": null},
    ]) {
      final display = NutritionDisplay.fromJson(raw);
      expect(display.hideCalories, isFalse, reason: "$raw");
      expect(display.hideMacros, isFalse, reason: "$raw");
    }

    expect(
      NutritionDisplay.fromJson({"hideCalories": true}).hideMacros,
      isFalse,
    );
    expect(
      NutritionDisplay.fromJson({"hideMacros": true}).hideCalories,
      isFalse,
    );
    final both = NutritionDisplay.fromJson({
      "hideCalories": true,
      "hideMacros": true,
      "water": true,
    });
    expect(both.hideCalories, isTrue);
    expect(both.hideMacros, isTrue);

    final blank = SupabaseService.recordFromData("client-1", const {});
    expect(blank.nutritionDisplay.showCalories, isTrue);
    expect(blank.nutritionDisplay.showMacros, isTrue);
  });

  test("plans and home merges keep the saved choice and other fields", () {
    const current = ClientRecord(
      id: "client-1",
      habits: ["water"],
      nutritionDisplay: NutritionDisplay(hideCalories: true, hideMacros: true),
    );
    final fromPlans = SupabaseService.recordFromData("client-1", {
      "nutritionDisplay": {"hideMacros": true},
    });
    final plans = current.mergePlansFrom(fromPlans);
    expect(plans.habits, ["water"]);
    expect(plans.nutritionDisplay.hideCalories, isFalse);
    expect(plans.nutritionDisplay.hideMacros, isTrue);

    final fromHome = SupabaseService.recordFromData("client-1", {
      "habitSettings": {
        "enabled": ["sleep"],
      },
      "nutritionDisplay": {"hideCalories": true, "hideMacros": true},
    });
    final home = plans.mergeHomeFrom(fromHome);
    expect(home.habits, ["sleep"]);
    expect(home.nutritionDisplay.hideCalories, isTrue);
    expect(home.nutritionDisplay.hideMacros, isTrue);

    final progress = home.mergeProgressFrom(const ClientRecord(id: "client-1"));
    expect(progress.nutritionDisplay.hideCalories, isTrue);
    expect(progress.nutritionDisplay.hideMacros, isTrue);
    expect(progress.habits, ["sleep"]);
  });

  testWidgets("the nutrition page starts with calories and macros showing", (
    tester,
  ) async {
    await _pumpTab(tester);

    expect(find.text("Hide calories"), findsNothing);
    expect(find.text("Hide macros"), findsNothing);
    expect(find.text(WidgetLayoutHint.text), findsOneWidget);
    expect(find.byKey(const Key("calorie-ring-center")), findsOneWidget);
    expect(find.text("Protein"), findsOneWidget);
    expect(find.text("Carbs"), findsOneWidget);
    expect(find.text("Fat"), findsOneWidget);
    for (final label in ["CAL", "PG", "CG", "FG", "H2O"]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.textContaining("CALORIE BUDGET"), findsOneWidget);
    expect(find.text("750 kcal budget"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    "an old hide-calories choice becomes hidden blocks the client can show",
    (tester) async {
      final container = await _pumpTab(tester);
      final today = foodLogDate(DateTime.now());
      container
          .read(clientRecordProvider.notifier)
          .update(
            (r) => r.copyWith(
              nutritionDisplay: const NutritionDisplay(
                hideCalories: true,
                hideMacros: true,
              ),
              foodLog: r.foodLog.add(
                today,
                "breakfast",
                const FoodLogItem(
                  id: "snap-1",
                  name: "Oats",
                  qty: 1,
                  unit: "plate",
                  calories: 500,
                  protein: 20,
                  carbs: 60,
                  fats: 10,
                ),
              ),
            ),
          );
      await tester.pump();
      await tester.pump();

      final saved = container.read(clientRecordProvider).nutritionDisplay;
      expect(saved.hideCalories, isFalse);
      expect(saved.hideMacros, isFalse);
      expect(saved.hiddenWidgets, containsAll(["budget", "ring", "macros"]));
      expect(find.byKey(const Key("calorie-ring-center")), findsNothing);
      expect(find.textContaining("CALORIE BUDGET"), findsNothing);
      expect(find.text("Protein"), findsNothing);
      expect(find.text("CAL"), findsOneWidget);
      expect(find.text("H2O"), findsOneWidget);
      expect(find.text("Oats · 500 kcal · Estimated"), findsOneWidget);
      expect(find.text("Show Calorie dial"), findsOneWidget);
      expect(find.text("Show Protein, carbs, and fats"), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key("nutrition-show-ring")));
      await tester.tap(find.byKey(const Key("nutrition-show-ring")));
      await tester.pump();
      expect(find.byKey(const Key("calorie-ring-center")), findsOneWidget);
      expect(
        container.read(clientRecordProvider).nutritionDisplay.hiddenWidgets,
        isNot(contains("ring")),
      );
    },
  );

  testWidgets("the layout hint fits on a narrow phone", (tester) async {
    await _pumpTab(tester, size: const Size(320, 900));
    expect(tester.takeException(), isNull);
    final hint = tester.getRect(find.text(WidgetLayoutHint.text));
    expect(hint.left, greaterThanOrEqualTo(0));
    expect(hint.right, lessThanOrEqualTo(320));
  });

  testWidgets("a coach still sees the full log when the client hid both", (
    tester,
  ) async {
    final today = foodLogDate(DateTime.now());
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(trainerClientRecordsProvider.notifier).setAll({
      "client-1": ClientRecord(
        id: "client-1",
        nutritionDisplay: const NutritionDisplay(
          hideCalories: true,
          hideMacros: true,
        ),
        foodLog: FoodLog(
          days: {
            today: {
              "lunch": [
                const FoodLogItem(
                  id: "log-1",
                  name: "Chicken plate",
                  qty: 1,
                  unit: "plate",
                  calories: 540,
                  protein: 40,
                  carbs: 30,
                  fats: 22,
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

    expect(find.text("Chicken plate"), findsOneWidget);
    expect(find.textContaining("540 kcal"), findsWidgets);
    expect(find.textContaining("P 40g"), findsWidgets);
    expect(find.textContaining("C 30g"), findsWidgets);
    expect(find.textContaining("F 22g"), findsWidgets);
  });
}

Future<ProviderContainer> _pumpTab(
  WidgetTester tester, {
  Size size = const Size(400, 2400),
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
