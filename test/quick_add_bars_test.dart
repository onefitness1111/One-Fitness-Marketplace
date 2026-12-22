import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/core/motion/rolling_number.dart";
import "package:onefitness/core/nutrition/ingredient_log.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";

void main() {
  testWidgets("a quick-added ingredient moves the ring, the macro bars, and the meal budget", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: NutritionTab(
            estimateIngredient: (name, quantity, unit) async =>
                {"ok": true, "protein": 20, "carbs": 10, "fats": 5, "fiber": 2},
          ),
        ),
      ),
    ));
    await tester.pump();

    expect(_ring(tester), 2500);
    expect(find.textContaining("Eaten 0 of 2,500 kcal"), findsOneWidget);
    expect(_bar(tester, "Protein"), 0);
    expect(_bar(tester, "Carbs"), 0);
    expect(_bar(tester, "Fat"), 0);
    expect(_bar(tester, "Fiber"), 0);
    expect(find.text("0g"), findsOneWidget);
    expect(find.text("550 kcal budget"), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key("meal-log-add-breakfast")));
    await tester.tap(find.byKey(const Key("meal-log-add-breakfast")));
    await tester.pumpAndSettle();
    await tester.drag(find.widgetWithText(ChoiceChip, "Your meals"), const Offset(-420, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, "Quick add"));
    await tester.pumpAndSettle();

    await tester.enterText(_field("ingredient-name"), "Feta cheese");
    await tester.enterText(_field("ingredient-amount"), "1");
    await tester.pump();
    expect(tester.widget<TextField>(_field("ingredient-name")).controller!.text, "Feta cheese");
    expect(tester.widget<TextField>(_field("ingredient-amount")).controller!.text, "1");
    await tester.ensureVisible(find.text("Estimate"));
    await tester.tap(find.text("Estimate"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text(ingredientEstimateFailedMessage), findsNothing);
    expect(tester.widget<TextField>(_field("ingredient-protein")).controller!.text, "20");
    expect(find.text("Add to meal"), findsOneWidget);
    expect(find.byType(TextField).evaluate().where((element) {
      final field = element.widget as TextField;
      return field.decoration?.hintText == "Calories";
    }), isEmpty);

    await tester.ensureVisible(find.text("Add to meal"));
    await tester.tap(find.text("Add to meal"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Log meal"));
    await tester.tap(find.text("Log meal"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    const eaten = 165;
    expect(caloriesFromMacros(20, 10, 5), eaten);
    expect(_ring(tester), 2500 - eaten);
    expect(find.textContaining("Eaten $eaten of 2,500 kcal"), findsOneWidget);
    expect(_bar(tester, "Protein"), greaterThan(0));
    expect(_bar(tester, "Carbs"), greaterThan(0));
    expect(_bar(tester, "Fat"), greaterThan(0));
    expect(_bar(tester, "Fiber"), greaterThan(0));
    expect(find.textContaining("20 /"), findsOneWidget);
    expect(find.textContaining("10 /"), findsOneWidget);
    expect(find.textContaining("5 /"), findsOneWidget);
    expect(find.text("2g"), findsOneWidget);
    expect(find.text("0g"), findsNothing);
    expect(find.text("550 kcal budget"), findsNothing);
    expect(find.textContaining("165 kcal"), findsWidgets);
  });
}

int _ring(WidgetTester tester) {
  final ring = tester.widget<RollingNumber>(find.byKey(const Key("calorie-ring-center")));
  return ring.value.round();
}

double _bar(WidgetTester tester, String label) {
  final column = find.ancestor(of: find.text(label), matching: find.byType(Column)).first;
  final bar = find.descendant(of: column, matching: find.byType(LinearProgressIndicator));
  return tester.widget<LinearProgressIndicator>(bar).value ?? 0;
}

Finder _field(String key) => find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));
