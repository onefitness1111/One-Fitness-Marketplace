import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/nutrition/food_log_view.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/trainer/clients/client_food_log_view.dart";

void main() {
  testWidgets("the day picker shows the log and an empty next day", (tester) async {
    final log = FoodLog(days: {
      "2026-05-30": {
        "breakfast": [
          const FoodLogItem(id: "snap-1", name: "Chicken plate", qty: 1, unit: "plate", calories: 540, protein: 40, carbs: 30, fats: 22),
        ],
      },
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: FoodLogDayPage(log: log, initialDay: DateTime(2026, 5, 30))),
    ));

    expect(find.text("Chicken plate"), findsOneWidget);
    expect(find.text("Estimated"), findsOneWidget);
    expect(find.textContaining("540 kcal"), findsWidgets);
    expect(find.text("No food logged this day."), findsNothing);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();

    expect(find.text("No food logged this day."), findsOneWidget);
    expect(find.text("Chicken plate"), findsNothing);
  });

  testWidgets("a meal expands to its ingredients and a single food stays closed", (tester) async {
    const bowl = FoodLogItem(
      id: "bowl",
      name: "Greek yogurt bowl",
      qty: 1,
      unit: "meal",
      calories: 214,
      protein: 18,
      carbs: 35,
      fats: 0,
      lines: [
        MyMealLine(name: "Greek yogurt", qty: 6, unit: "oz", calories: 100, protein: 17, carbs: 6, fats: 0),
        MyMealLine(name: "Berries", qty: 4, unit: "oz", calories: 50, protein: 1, carbs: 12, fats: 0),
        MyMealLine(name: "Honey", qty: 1, unit: "tbsp", calories: 64, protein: 0, carbs: 17, fats: 0),
      ],
    );
    final withTime = bowl.copyWith(loggedAt: DateTime(2026, 12, 14, 7, 42));
    const oats = FoodLogItem(id: "oats", name: "Oats", qty: 1, unit: "cup", calories: 150, protein: 5, carbs: 27, fats: 3);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FoodLogDayPage(
          log: FoodLog(days: {
            "2026-12-14": {
              "breakfast": [withTime, oats],
            },
          }),
          initialDay: DateTime(2026, 12, 14),
        ),
      ),
    ));

    expect(find.text("Greek yogurt bowl"), findsOneWidget);
    expect(find.text("Oats"), findsOneWidget);
    expect(find.textContaining("7:42 AM"), findsOneWidget);
    expect(find.text("Greek yogurt"), findsNothing);
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
    expect(find.byKey(const Key("food-log-meal-oats")), findsNothing);

    await tester.tap(find.byKey(const Key("food-log-meal-bowl")));
    await tester.pump();

    expect(find.text("Greek yogurt"), findsOneWidget);
    expect(find.textContaining("6 oz"), findsOneWidget);
    expect(find.textContaining("100 kcal"), findsWidgets);
    expect(find.text("Berries"), findsOneWidget);
    expect(find.text("Honey"), findsOneWidget);
    expect(find.text(foodLogFromSavedMeal), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
    _expectPlainWording(tester);

    await tester.tap(find.byKey(const Key("food-log-meal-bowl")));
    await tester.pump();
    expect(find.text("Greek yogurt"), findsNothing);
  });

  testWidgets("an older meal uses the saved recipe, or says the ingredients were not kept", (tester) async {
    const old = FoodLogItem(
      id: "old",
      name: "Turkey wrap",
      qty: 1,
      unit: "meal",
      calories: 450,
      protein: 32,
      carbs: 38,
      fats: 16,
    );
    const missing = FoodLogItem(
      id: "gone",
      name: "Pasta bowl",
      qty: 1,
      unit: "meal",
      calories: 600,
      protein: 25,
      carbs: 80,
      fats: 18,
    );
    final saved = MyMeal(name: "Turkey wrap", lines: const [
      MyMealLine(name: "Turkey", qty: 4, unit: "oz", calories: 180, protein: 28, carbs: 0, fats: 4),
      MyMealLine(name: "Tortilla", qty: 1, unit: "whole", calories: 140, protein: 4, carbs: 24, fats: 3),
    ]);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FoodLogDayPage(
          log: FoodLog(
            days: {
              "2026-12-14": {
                "lunch": [old, missing],
              },
            },
            myMeals: [saved],
          ),
          initialDay: DateTime(2026, 12, 14),
        ),
      ),
    ));

    expect(find.text("Turkey"), findsNothing);
    expect(find.text(foodLogIngredientsMissing), findsNothing);

    await tester.tap(find.byKey(const Key("food-log-meal-old")));
    await tester.pump();
    expect(find.text(foodLogFromSavedMeal), findsOneWidget);
    expect(find.text("Turkey"), findsOneWidget);
    expect(find.textContaining("4 oz"), findsOneWidget);
    expect(find.text("Tortilla"), findsOneWidget);
    expect(find.textContaining("1 quantity"), findsOneWidget);

    await tester.tap(find.byKey(const Key("food-log-meal-gone")));
    await tester.pump();
    expect(find.text(foodLogIngredientsMissing), findsOneWidget);
    _expectPlainWording(tester);
  });

  testWidgets("a plate note shows inside the expanded row, and a blank note stays closed", (tester) async {
    const plate = FoodLogItem(
      id: "snap-note",
      name: "Chicken plate",
      qty: 1,
      unit: "plate",
      calories: 640,
      protein: 48,
      carbs: 42,
      fats: 22,
      note: "6 oz chicken, 2 tbsp ranch, rice under the chicken",
      lines: [
        MyMealLine(name: "Chicken", qty: 6, unit: "oz", calories: 280, protein: 42, carbs: 0, fats: 8),
        MyMealLine(name: "Rice", qty: 1, unit: "cup", calories: 200, protein: 4, carbs: 44, fats: 1),
      ],
    );
    const hidden = FoodLogItem(
      id: "snap-hidden",
      name: "Rice bowl",
      qty: 1,
      unit: "plate",
      calories: 420,
      protein: 12,
      carbs: 60,
      fats: 14,
      note: "rice under the chicken",
    );
    const plain = FoodLogItem(
      id: "snap-plain",
      name: "Salad",
      qty: 1,
      unit: "plate",
      calories: 120,
      protein: 3,
      carbs: 8,
      fats: 6,
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FoodLogDayPage(
          log: FoodLog(days: {
            "2026-12-14": {
              "lunch": [plate, hidden, plain],
            },
          }),
          initialDay: DateTime(2026, 12, 14),
        ),
      ),
    ));

    expect(find.textContaining("Client note:"), findsNothing);
    expect(find.text("Chicken"), findsNothing);
    expect(find.byKey(const Key("food-log-meal-snap-plain")), findsNothing);

    await tester.tap(find.byKey(const Key("food-log-meal-snap-note")));
    await tester.pump();

    expect(find.text("Client note: 6 oz chicken, 2 tbsp ranch, rice under the chicken"), findsOneWidget);
    expect(find.text("Chicken"), findsOneWidget);
    expect(find.text("Rice"), findsOneWidget);

    await tester.tap(find.byKey(const Key("food-log-meal-snap-hidden")));
    await tester.pump();
    expect(find.text("Client note: rice under the chicken"), findsOneWidget);
    expect(find.text("Chicken"), findsOneWidget);
    _expectPlainWording(tester);
  });
}

void _expectPlainWording(WidgetTester tester) {
  final lines = tester.widgetList<Text>(find.byType(Text)).map((text) {
    return text.data ?? text.textSpan?.toPlainText() ?? "";
  });
  for (final line in lines) {
    expect(mentionsAi(line), isFalse, reason: line);
    final lower = line.toLowerCase();
    expect(lower.contains("generat"), isFalse, reason: line);
    expect(lower.contains("automatic"), isFalse, reason: line);
    expect(lower.contains("@"), isFalse, reason: line);
  }
}
