import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/features/client/plans/meal_fold.dart";

void main() {
  test("a meals header names one pick and counts the rest", () {
    expect(
      mealCategoryFoldLines(
        budgetKcal: 600,
        showCalories: true,
        picked: [(name: "Feta plate", calories: 320)],
        optionCount: 4,
      ),
      ["~600 kcal", "Feta plate · 320 kcal"],
    );
    expect(
      mealCategoryFoldLines(
        budgetKcal: 300,
        showCalories: true,
        picked: [
          (name: "A", calories: 100),
          (name: "B", calories: 120),
        ],
        optionCount: 2,
      ),
      ["~300 kcal", "2 picked"],
    );
    expect(
      mealCategoryFoldLines(
        budgetKcal: null,
        showCalories: true,
        picked: const [],
        optionCount: 3,
      ),
      ["3 options"],
    );
    expect(
      mealFoldStorageKey(userId: "client-1", surface: "meals", slot: "lunch"),
      "meal_fold:client-1:meals:lunch",
    );
    expect(
      mealFoldStorageKey(userId: " ", surface: "log", slot: "snacks"),
      "meal_fold:local:log:snacks",
    );
  });

  testWidgets("a section starts closed, opens from the header, and stays open", (tester) async {
    SharedPreferences.setMockInitialValues({});
    const key = "meal_fold:client-1:meals:breakfast";

    await tester.pumpWidget(_fold(key));
    expect(find.text("Eggs & Oatmeal"), findsNothing);
    expect(find.text("~550 kcal"), findsOneWidget);
    expect(find.text("Choose"), findsOneWidget);

    await tester.tap(find.byKey(const Key("fold-breakfast")));
    await tester.pump();
    expect(find.text("Eggs & Oatmeal"), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getBool(key), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_fold(key));
    await tester.pump();
    await tester.pump();
    expect(find.text("Eggs & Oatmeal"), findsOneWidget);

    await tester.tap(find.byKey(const Key("fold-breakfast")));
    await tester.pump();
    expect(find.text("Eggs & Oatmeal"), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(key), isFalse);
  });
}

Widget _fold(String key) {
  return MaterialApp(
    home: Scaffold(
      body: MealFold(
        storageKey: key,
        tapKey: const Key("fold-breakfast"),
        title: "BREAKFAST",
        lines: const ["~550 kcal", "1 option"],
        trailing: const Text("Choose"),
        body: const Text("Eggs & Oatmeal"),
      ),
    ),
  );
}
