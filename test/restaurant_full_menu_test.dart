import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/meal_resize.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/restaurant_sheet.dart";

const _budget = SlotBudget(calories: 500, protein: 40, carbs: 50, fats: 20);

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

final _menu = [
  _dish("Side salad", 160, 4),
  _dish("Burger combo", 800, 35),
  _dish("Grilled salmon", 480, 37),
];

Future<void> _pumpSheet(
  WidgetTester tester,
  Widget sheet, {
  Size size = const Size(390, 844),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: SizedBox(height: size.height, child: sheet),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectTopToBottom(WidgetTester tester, List<String> names) {
  var previous = -1.0;
  for (final name in names) {
    final y = tester.getTopLeft(find.text(name)).dy;
    expect(y, greaterThan(previous), reason: name);
    previous = y;
  }
}

void main() {
  test("budget mode omits fullMenu and full menu sends true", () {
    final budgetBody = restaurantBudgetBody(
      slot: "lunch",
      budget: _budget,
      proteinTarget: 40,
    );
    expect(budgetBody.containsKey("fullMenu"), isFalse);
    expect(budgetBody["slot"], "lunch");
    expect(budgetBody["calories"], 500);
    expect(budgetBody["proteinTarget"], 40);

    final explicitOff = restaurantBudgetBody(
      slot: "lunch",
      budget: _budget,
      proteinTarget: 40,
      fullMenu: false,
    );
    expect(explicitOff.containsKey("fullMenu"), isFalse);

    final fullBody = restaurantBudgetBody(
      slot: "lunch",
      budget: _budget,
      proteinTarget: 40,
      fullMenu: true,
    );
    expect(fullBody["fullMenu"], isTrue);
    expect(fullBody["calories"], 500);
    expect(fullBody["protein"], 40);
  });

  testWidgets(
    "Fits my budget is the default, filters strictly, and sorts best protein first",
    (tester) async {
      await _pumpSheet(
        tester,
        RestaurantSheetPreview(
          slot: "lunch",
          label: "Lunch",
          budget: _budget,
          proteinTarget: 40,
          placeName: "Harbor Grill",
          placeAddress: "120 Market Street",
          items: _menu,
        ),
      );

      expect(find.text("Fits my budget"), findsOneWidget);
      expect(find.text("Full menu"), findsOneWidget);
      expect(find.text("Grilled salmon"), findsOneWidget);
      expect(find.text("Side salad"), findsOneWidget);
      expect(find.text("Burger combo"), findsNothing);
      expect(find.text(restaurantOverBudgetLabel), findsNothing);
      expect(find.text("Estimate"), findsOneWidget);
      expect(find.textContaining("around 500 kcal"), findsOneWidget);
      _expectTopToBottom(tester, ["Grilled salmon", "Side salad"]);
    },
  );

  testWidgets(
    "Full menu shows over-budget items with a gold warning and still logs them",
    (tester) async {
      FoodLogItem? logged;
      final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                logged = await Navigator.of(context).push<FoodLogItem>(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      body: RestaurantSheetPreview(
                        slot: "lunch",
                        label: "Lunch",
                        budget: _budget,
                        proteinTarget: 40,
                        placeName: "Harbor Grill",
                        placeAddress: "120 Market Street",
                        items: _menu,
                      ),
                    ),
                  ),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ),
      );
      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();

      expect(find.text("Burger combo"), findsNothing);
      await tester.tap(find.text("Full menu"));
      await tester.pumpAndSettle();

      expect(find.text("Burger combo"), findsOneWidget);
      expect(find.text("Grilled salmon"), findsOneWidget);
      expect(find.text("Side salad"), findsOneWidget);
      expect(find.textContaining("full menu"), findsOneWidget);
      expect(find.text("Estimate"), findsOneWidget);
      _expectTopToBottom(tester, [
        "Grilled salmon",
        "Burger combo",
        "Side salad",
      ]);

      final badge = tester.widget<Text>(
        find.byKey(const Key("restaurant-over-budget-Burger combo")),
      );
      expect(badge.data, restaurantOverBudgetLabel);
      expect(badge.style?.color, AppColors.gold);
      expect(badge.style?.color, isNot(AppColors.danger));
      expect(
        find.byKey(const Key("restaurant-over-budget-Grilled salmon")),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key("restaurant-item-Burger combo")));
      await tester.pumpAndSettle();
      expect(logged?.name, "Burger combo");
      expect(logged?.calories, 800);

      await tester.tap(find.text("Open"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Full menu"));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Fits my budget"));
      await tester.pumpAndSettle();
      expect(find.text("Burger combo"), findsNothing);
      expect(find.text("Grilled salmon"), findsOneWidget);
      expect(find.text("Harbor Grill"), findsOneWidget);
    },
  );

  testWidgets(
    "nothingLeft keeps No room left on Fits my budget and unlocks search on Full menu",
    (tester) async {
      await _pumpSheet(
        tester,
        RestaurantSheetPreview(
          slot: "dinner",
          label: "Dinner",
          budget: const SlotBudget(),
          nothingLeft: true,
          nothingLeftMessage: restaurantRoomMessage(DateTime.now()),
        ),
        size: const Size(390, 640),
      );

      expect(find.text("Fits my budget"), findsOneWidget);
      expect(find.text("Full menu"), findsOneWidget);
      expect(find.text("No room left"), findsOneWidget);
      expect(find.text("Search"), findsNothing);
      expect(find.text("Restaurant name"), findsNothing);

      final heading = tester.widget<Text>(find.text("No room left"));
      expect(heading.style?.color, AppColors.gold);

      await tester.tap(find.text("Full menu"));
      await tester.pumpAndSettle();

      expect(find.text("No room left"), findsNothing);
      expect(find.text("Search"), findsOneWidget);
      expect(find.text("Restaurant name"), findsOneWidget);
      expect(find.textContaining("full menu"), findsOneWidget);

      await tester.tap(find.text("Fits my budget"));
      await tester.pumpAndSettle();
      expect(find.text("No room left"), findsOneWidget);
      expect(find.text("Search"), findsNothing);
    },
  );
}
