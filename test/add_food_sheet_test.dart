import "dart:async";
import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:onefitness/core/nutrition/food_log_view.dart";
import "package:onefitness/core/nutrition/ingredient_log.dart";
import "package:onefitness/core/nutrition/quick_add_macros.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("each add-food tab explains itself once", (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: AddFoodSheet(
          mealLabel: "Breakfast",
          mealSlot: "breakfast",
          recents: const [],
          savedMeals: const [],
          onSnap: () async => null,
          onRestaurant: () async => null,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text("Add to Breakfast"), findsOneWidget);
    expect(find.text("Your meals"), findsWidgets);
    expect(find.textContaining("Foods you have logged"), findsOneWidget);
    expect(find.text("Snap"), findsNothing);

    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Search"));
    await tester.pumpAndSettle();
    expect(find.textContaining("Filter by a diet"), findsOneWidget);
    expect(find.text("Breakfast"), findsWidgets);
    expect(find.text("All"), findsOneWidget);

    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    expect(find.text("Take a pic"), findsOneWidget);
  });

  testWidgets("quick add keeps typed macros and estimates the blanks", (
    tester,
  ) async {
    final saved = await _openQuickAdd(
      tester,
      estimateMacros: (name, calories) async {
        throw Exception("the food list should answer this");
      },
    );

    expect(
      find.textContaining("leave protein, carbs, or fat blank"),
      findsOneWidget,
    );
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("quick-add-mode")));
    await tester.pumpAndSettle();

    expect(find.text("Food"), findsOneWidget);
    expect(find.text("Calories"), findsOneWidget);
    expect(find.text("Protein (g)"), findsOneWidget);
    expect(find.text("Carbs (g)"), findsOneWidget);
    expect(find.text("Fat (g)"), findsOneWidget);
    expect(_hint(tester, "estimate-food"), "What you ate");
    expect(_hint(tester, "estimate-calories"), "kcal");
    expect(_hint(tester, "estimate-protein"), "grams");
    expect(_hint(tester, "estimate-carbs"), "grams");
    expect(_hint(tester, "estimate-fat"), "grams");

    await tester.enterText(find.byType(TextField).at(0), "Banana");
    await tester.enterText(find.byType(TextField).at(1), "210");
    await tester.tap(find.text("Log"));
    await tester.pumpAndSettle();

    expect(find.text("Log this estimate"), findsOneWidget);
    expect(find.textContaining("labels this Estimated"), findsOneWidget);
    expect(find.text("Food"), findsOneWidget);
    expect(find.text("Protein (g)"), findsOneWidget);
    expect(find.text("Carbs (g)"), findsOneWidget);
    expect(find.text("Fat (g)"), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text,
      isNotEmpty,
    );
    await _tapOnScreen(tester, find.text("Log this estimate"));
    await tester.pumpAndSettle();

    final banana = saved.item!;
    expect(banana.name, "Banana");
    expect(banana.calories, 210);
    expect(banana.carbs, greaterThan(0));
    expect(foodLogEntryIsEstimated(banana), isTrue);
  });

  testWidgets("typing every macro logs it without an estimate", (tester) async {
    var calls = 0;
    final saved = await _openQuickAdd(
      tester,
      estimateMacros: (name, calories) async {
        calls += 1;
        return {"ok": true, "protein": 1, "carbs": 1, "fats": 1};
      },
    );
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("quick-add-mode")));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), "Trail mix");
    await tester.enterText(fields.at(1), "180");
    await tester.enterText(fields.at(2), "11");
    await tester.enterText(fields.at(3), "22");
    await tester.enterText(fields.at(4), "3");
    await tester.tap(find.text("Log"));
    await tester.pumpAndSettle();

    expect(calls, 0);
    expect(find.text("Log this estimate"), findsNothing);
    final item = saved.item!;
    expect(item.protein, 11);
    expect(item.carbs, 22);
    expect(item.fats, 3);
    expect(item.calories, 180);
    expect(foodLogEntryIsEstimated(item), isFalse);
  });

  testWidgets("a server estimate keeps the protein that was typed", (tester) async {
    final saved = await _openQuickAdd(tester, estimateMacros: (name, calories) async {
      return {"ok": true, "protein": 10, "carbs": 40, "fats": 10};
    });
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("quick-add-mode")));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), "Mystery stew");
    await tester.enterText(find.byType(TextField).at(1), "400");
    await tester.enterText(find.byType(TextField).at(2), "25");
    await tester.tap(find.text("Log"));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text, "25");
    expect(tester.widget<TextField>(find.byType(TextField).at(3)).controller!.text, isNotEmpty);
    expect(tester.widget<TextField>(find.byType(TextField).at(4)).controller!.text, isNotEmpty);
    await tester.enterText(find.byType(TextField).at(3), "30");
    await _tapOnScreen(tester, find.text("Log this estimate"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.protein, 25);
    expect(item.carbs, 30);
    expect(item.fats, greaterThan(0));
    expect(item.calories, 400);
    expect(foodLogEntryIsEstimated(item), isTrue);
  });

  testWidgets("a failed estimate can be logged as entered or retried", (
    tester,
  ) async {
    final gate = Completer<Map<String, dynamic>>();
    final saved = await _openQuickAdd(
      tester,
      estimateMacros: (name, calories) => gate.future,
    );
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("quick-add-mode")));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), "Mystery stew");
    await tester.enterText(find.byType(TextField).at(1), "400");
    await tester.enterText(find.byType(TextField).at(2), "25");
    await tester.tap(find.text("Log"));
    await tester.pump();

    expect(find.text("Estimating the missing numbers."), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text,
      "25",
    );

    gate.complete({"ok": false, "error": "offline"});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text(quickAddEstimateFailedMessage), findsOneWidget);
    expect(find.text("Log what I entered"), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text,
      "25",
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).at(3)).controller!.text,
      isEmpty,
    );

    await _tapOnScreen(tester, find.text("Log what I entered"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.name, "Mystery stew");
    expect(item.calories, 400);
    expect(item.protein, 25);
    expect(item.carbs, 0);
    expect(item.fats, 0);
    expect(foodLogEntryIsEstimated(item), isFalse);
  });

  testWidgets("add ingredient fills every blank macro for feta and can be edited", (tester) async {
    final saved = await _openIngredient(
      tester,
      estimateIngredient: (name, quantity, unit) async {
        expect(name, "Feta cheese");
        expect(quantity, 1);
        expect(unit, "oz");
        return {"ok": true, "protein": 4, "carbs": 1.2, "fats": 6, "fiber": 0};
      },
    );
    await _enterIngredient(tester, name: "Feta cheese", ounces: "1");
    await tester.ensureVisible(find.text("Estimate"));
    await _tapOnScreen(tester, find.text("Estimate"));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key("ai-tag-protein")), findsOneWidget);
    expect(find.byKey(const Key("ai-tag-carbs")), findsOneWidget);
    expect(find.byKey(const Key("ai-tag-fat")), findsOneWidget);
    expect(find.byKey(const Key("ai-tag-calories")), findsOneWidget);
    expect(_fieldText(tester, "ingredient-protein"), "4");
    expect(_fieldText(tester, "ingredient-carbs"), "1.2");
    expect(_fieldText(tester, "ingredient-fat"), "6");
    expect(find.text("Calories · 75"), findsOneWidget);
    expect(find.byKey(const Key("ingredient-calories")), findsOneWidget);

    await _enterIngredient(tester, fat: "5");
    expect(find.byKey(const Key("ai-tag-fat")), findsNothing);
    await tester.ensureVisible(find.text("Add to meal"));
    await tester.tap(find.text("Add to meal"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Log meal"));
    await tester.tap(find.text("Log meal"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.name, "Feta cheese");
    expect(item.qty, 1);
    expect(item.unit, "oz");
    expect(item.protein, 4);
    expect(item.carbs, 1.2);
    expect(item.fats, 5);
    expect(item.calories, caloriesFromMacros(4, 1.2, 5));
    expect(item.id, startsWith("est-ing-"));
    expect(foodLogEntryIsEstimated(item), isTrue);
  });

  testWidgets("add ingredient keeps typed carbs and fills the rest for mango", (tester) async {
    final saved = await _openIngredient(
      tester,
      estimateIngredient: (name, quantity, unit) async {
        expect(name, "Mango");
        expect(quantity, 6);
        expect(unit, "oz");
        return {"ok": true, "protein": 1.2, "carbs": 40, "fats": 0.6, "fiber": 3};
      },
    );
    await _enterIngredient(tester, name: "Mango", ounces: "6", carbs: "25");
    await tester.ensureVisible(find.text("Estimate"));
    await _tapOnScreen(tester, find.text("Estimate"));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key("ai-tag-carbs")), findsNothing);
    expect(find.byKey(const Key("ai-tag-protein")), findsOneWidget);
    expect(_fieldText(tester, "ingredient-carbs"), "25");
    expect(_fieldText(tester, "ingredient-protein"), "1.2");
    expect(_fieldText(tester, "ingredient-fat"), "0.6");
    expect(_fieldText(tester, "ingredient-fiber"), "3");
    expect(find.byKey(const Key("ai-tag-fiber")), findsOneWidget);
    expect(find.byKey(const Key("ai-tag-carbs")), findsNothing);
    await tester.ensureVisible(find.text("Add to meal"));
    await tester.tap(find.text("Add to meal"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Log meal"));
    await tester.tap(find.text("Log meal"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.carbs, 25);
    expect(item.protein, 1.2);
    expect(item.fats, 0.6);
    expect(item.qty, 6);
    expect(item.calories, caloriesFromMacros(1.2, 25, 0.6));
    expect(item.id, startsWith("est-ing-"));
  });

  testWidgets("quantity is a count of whole items for the estimate", (tester) async {
    String? sentUnit;
    double? sentQty;
    await _openIngredient(
      tester,
      estimateIngredient: (name, quantity, unit) async {
        sentUnit = unit;
        sentQty = quantity;
        return {"ok": true, "protein": 1, "carbs": 12, "fats": 0.2, "fiber": 2};
      },
    );
    await _enterIngredient(tester, name: "Peach", ounces: "2");
    tester.widget<DropdownButton<String>>(find.byKey(const Key("ingredient-unit"))).onChanged!("quantity");
    await tester.pump();
    expect(find.text("Whole is a count, such as 2 peaches."), findsNothing);
    expect(find.text("Quantity is a count, such as 2 peaches."), findsOneWidget);
    await _tapOnScreen(tester, find.text("Estimate"));
    await tester.pumpAndSettle();
    expect(sentQty, 2);
    expect(sentUnit, "whole");
    expect(_fieldText(tester, "ingredient-protein"), "1");
  });

  testWidgets("a failed ingredient estimate still logs blanks as zero", (tester) async {
    final saved = await _openIngredient(
      tester,
      estimateIngredient: (name, quantity, unit) async => throw Exception("offline"),
    );
    await _enterIngredient(tester, name: "Feta cheese", ounces: "1", carbs: "25");
    await tester.ensureVisible(find.text("Estimate"));
    await _tapOnScreen(tester, find.text("Estimate"));
    await tester.pumpAndSettle();

    expect(find.text(ingredientEstimateFailedMessage), findsOneWidget);
    expect(_fieldText(tester, "ingredient-protein"), isEmpty);
    expect(_fieldText(tester, "ingredient-carbs"), "25");
    expect(_hint(tester, "ingredient-protein"), "grams");
    expect(_hint(tester, "ingredient-fat"), "grams");
    expect(_hint(tester, "ingredient-fiber"), "grams");
    await tester.ensureVisible(find.text("Add what I entered"));
    await tester.tap(find.text("Add what I entered"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Log meal"));
    await tester.tap(find.text("Log meal"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.protein, 0);
    expect(item.carbs, 25);
    expect(item.fats, 0);
    expect(item.calories, 100);
    expect(item.id, startsWith("log-ing-"));
    expect(foodLogEntryIsEstimated(item), isFalse);
  });

  testWidgets("a saved ingredient shows under My foods in search", (tester) async {
    SharedPreferences.setMockInitialValues({});
    final saved = _SavedFood();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved.selection = await showModalBottomSheet<LoggedSelection>(
                  context: context,
                  isScrollControlled: true,
                  builder: (ctx) => AddFoodSheet(
                    mealLabel: "Lunch",
                    mealSlot: "lunch",
                    recents: const [],
                    myFoods: const [
                      MyFood(name: "Dragonfruit", calories: 20, protein: 0.3, carbs: 5, fats: 0.1),
                    ],
                    savedMeals: const [],
                    onSnap: () async => null,
                    onRestaurant: () async => null,
                  ),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, "Search"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, "dragon");
    await tester.pump();

    expect(find.text("My foods"), findsOneWidget);
    expect(find.textContaining("Dragonfruit"), findsWidgets);
    await tester.tap(find.byKey(const Key("my-food-search-Dragonfruit")));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, "2");
    await tester.pump();
    await tester.tap(find.text("Log"));
    await tester.pumpAndSettle();

    final item = saved.item!;
    expect(item.name, "Dragonfruit");
    expect(item.qty, 2);
    expect(item.unit, "oz");
    expect(item.calories, 40);
    expect(item.carbs, 10);
    expect(item.id, startsWith("log-"));
  });

  testWidgets("add ingredient sheet can be captured with fake data", (tester) async {
    final dir = Platform.environment["INGREDIENT_SCREENSHOT_DIR"];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _openIngredient(
      tester,
      estimateIngredient: (name, quantity, unit) async => {"ok": true, "protein": 4, "carbs": 1.2, "fats": 6, "fiber": 0},
      shot: true,
    );
    await _shot(tester, dir, "add-ingredient-empty");
    await _enterIngredient(tester, name: "Feta cheese", ounces: "1");
    await tester.ensureVisible(find.text("Estimate"));
    await _tapOnScreen(tester, find.text("Estimate"));
    await tester.pumpAndSettle();
    expect(find.text("AI estimated"), findsWidgets);
    await _shot(tester, dir, "add-ingredient-feta");
  });
}

class _SavedFood {
  LoggedSelection? selection;
  FoodLogItem? get item => selection?.item;
}

Future<void> _tapOnScreen(WidgetTester tester, Finder finder) async {
  final gold = find.ancestor(of: finder, matching: find.byType(BtnGold));
  if (gold.evaluate().isNotEmpty) {
    tester.widget<BtnGold>(gold).onPressed?.call();
    return;
  }
  final ghost = find.ancestor(of: finder, matching: find.byType(BtnGhost));
  if (ghost.evaluate().isNotEmpty) {
    tester.widget<BtnGhost>(ghost).onPressed?.call();
    return;
  }
  await tester.ensureVisible(finder);
  await tester.tap(finder);
}

Future<void> _enterIngredient(
  WidgetTester tester, {
  String? name,
  String? ounces,
  String? protein,
  String? carbs,
  String? fat,
}) async {
  Future<void> write(String key, String? value) async {
    if (value == null) return;
    final fieldKey = key == "ingredient-ounces" ? "ingredient-amount" : key;
    final field = find.descendant(of: find.byKey(Key(fieldKey)), matching: find.byType(TextField));
    await tester.ensureVisible(field);
    await tester.enterText(field, value);
  }

  await write("ingredient-name", name);
  await write("ingredient-ounces", ounces);
  await write("ingredient-protein", protein);
  await write("ingredient-carbs", carbs);
  await write("ingredient-fat", fat);
  await tester.pump();
}

String _fieldText(WidgetTester tester, String key) {
  final field = find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));
  return tester.widget<TextField>(field).controller!.text;
}

String _hint(WidgetTester tester, String key) {
  final field = find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));
  return tester.widget<TextField>(field).decoration?.hintText ?? "";
}

Future<void> _shot(WidgetTester tester, String? dir, String name) async {
  if (dir == null || dir.isEmpty) return;
  await tester.pumpAndSettle();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("ingredient-shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  await File("$dir/$name.png").writeAsBytes(bytes!.buffer.asUint8List());
}

Future<_SavedFood> _openIngredient(
  WidgetTester tester, {
  required Future<Map<String, dynamic>> Function(String name, double quantity, String unit) estimateIngredient,
  bool shot = false,
}) async {
  final saved = await _openQuickAdd(
    tester,
    estimateMacros: (name, calories) async => {"ok": false},
    estimateIngredient: estimateIngredient,
    shot: shot,
  );
  await tester.tap(find.text("Dismiss"));
  await tester.pumpAndSettle();
  final chip = find.byKey(const Key("add-ingredient-mode"));
  await tester.ensureVisible(chip);
  await tester.tap(chip);
  await tester.pumpAndSettle();
  return saved;
}

Future<_SavedFood> _openQuickAdd(
  WidgetTester tester, {
  required Future<Map<String, dynamic>> Function(String name, int calories)
  estimateMacros,
  Future<Map<String, dynamic>> Function(String name, double quantity, String unit)? estimateIngredient,
  bool shot = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final saved = _SavedFood();
  final app = ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.current,
      home: Scaffold(
        body: Builder(
          builder: (context) {
            return TextButton(
              onPressed: () async {
                saved.selection = await showModalBottomSheet<LoggedSelection>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: const Color(0xFF161617),
                  builder: (ctx) => AddFoodSheet(
                    mealLabel: "Lunch",
                    mealSlot: "lunch",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async => null,
                    onRestaurant: () async => null,
                    estimateMacros: estimateMacros,
                    estimateIngredient: estimateIngredient,
                  ),
                );
              },
              child: const Text("Open"),
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpWidget(shot ? RepaintBoundary(key: const Key("ingredient-shot"), child: app) : app);
  await tester.tap(find.text("Open"));
  await tester.pumpAndSettle();
  await tester.tap(find.text("Dismiss"));
  await tester.pumpAndSettle();
  var quickAdd = find.widgetWithText(ChoiceChip, "Quick add");
  if (quickAdd.evaluate().isEmpty) {
    await tester.drag(find.byType(ListView).first, const Offset(-320, 0));
    await tester.pumpAndSettle();
    quickAdd = find.widgetWithText(ChoiceChip, "Quick add");
  }
  await tester.ensureVisible(quickAdd);
  await tester.pumpAndSettle();
  await tester.tap(quickAdd);
  await tester.pumpAndSettle();
  return saved;
}
