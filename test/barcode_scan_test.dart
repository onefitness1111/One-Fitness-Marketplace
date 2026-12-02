import "dart:convert";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:onefitness/core/nutrition/open_food_facts.dart";
import "package:onefitness/features/client/plans/barcode_scan_screen.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:shared_preferences/shared_preferences.dart";

const _servingProduct = {
  "status": 1,
  "product": {
    "product_name": "Nutella",
    "serving_quantity": 15,
    "nutriments": {
      "energy-kcal_serving": 81,
      "proteins_serving": 0.9,
      "carbohydrates_serving": 8.6,
      "fat_serving": 4.6,
      "energy-kcal_100g": 539,
      "proteins_100g": 6.3,
      "carbohydrates_100g": 57.5,
      "fat_100g": 30.9,
    },
  },
};

const _per100 = {
  "status": 1,
  "product": {
    "product_name": "Oats",
    "serving_quantity": 40,
    "nutriments": {
      "energy-kcal_100g": 380,
      "proteins_100g": 13,
      "carbohydrates_100g": 67,
      "fat_100g": 7,
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("a serving on the package is used instead of per 100 g", () {
    final food = scannedFoodFromOpenFoodFacts(_servingProduct, code: "3017620422003")!;
    expect(food.name, "Nutella");
    expect(food.perServing, isTrue);
    expect(food.calories, 81);
    expect(food.protein, 0.9);
    expect(food.servingGrams, 15);

    final one = food.logged(quantity: 1, servingGrams: 15, id: "log-1");
    expect(one.calories, 81);
    expect(one.unit, "serving");
    expect(one.qty, 1);

    final two = food.logged(quantity: 2, servingGrams: 15, id: "log-2");
    expect(two.calories, 162);
    expect(two.protein, closeTo(1.8, 0.001));
    expect(two.carbs, closeTo(17.2, 0.001));
    expect(two.fats, closeTo(9.2, 0.001));
  });

  test("without a serving, per 100 g is scaled by the serving the client sets", () {
    final food = scannedFoodFromOpenFoodFacts(_per100, code: "123")!;
    expect(food.perServing, isFalse);
    expect(food.servingGrams, 40);
    final logged = food.logged(quantity: 1, servingGrams: 40, id: "log-oats");
    expect(logged.calories, 152);
    expect(logged.protein, closeTo(5.2, 0.001));
    expect(logged.unit, "g");
    expect(logged.qty, 40);

    final half = food.logged(quantity: 2, servingGrams: 50, id: "log-half");
    expect(half.calories, 380);
    expect(half.qty, 100);
  });

  test("a missing product or a product with no numbers is not found", () {
    expect(scannedFoodFromOpenFoodFacts({"status": 0}, code: "0"), isNull);
    expect(
      scannedFoodFromOpenFoodFacts({
        "status": 1,
        "product": {"product_name": "Mystery", "nutriments": {}},
      }, code: "0"),
      isNull,
    );
  });

  test("the lookup sends a descriptive user agent and reads the product", () async {
    final client = MockClient((request) async {
      expect(request.headers["user-agent"], openFoodFactsUserAgent);
      expect(request.url.path, "/api/v2/product/3017620422003.json");
      return http.Response(jsonEncode(_servingProduct), 200);
    });
    final result = await lookupOpenFoodFacts("3017620422003", client: client);
    expect(result, isA<BarcodeFound>());
    expect((result as BarcodeFound).food.name, "Nutella");
  });

  test("a network failure is offline, and status 0 is not found", () async {
    final offline = MockClient((request) async => throw http.ClientException("offline"));
    expect(await lookupOpenFoodFacts("111", client: offline), isA<BarcodeOffline>());

    final missing = MockClient((request) async => http.Response(jsonEncode({"status": 0}), 200));
    expect(await lookupOpenFoodFacts("000", client: missing), isA<BarcodeMissing>());
  });

  testWidgets("confirming a scanned food logs it on the meal the sheet was opened for", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    final saved = _Saved();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved.selection = await showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async => null,
                    onRestaurant: () async => null,
                    lookupBarcode: (code) async => BarcodeFound(scannedFoodFromOpenFoodFacts(_servingProduct, code: code)!),
                    barcodeCamera: (onCode) => ColoredBox(
                      color: const Color(0xFF111111),
                      child: Center(
                        child: TextButton(
                          key: const Key("barcode-fake-scan"),
                          onPressed: () => onCode("3017620422003"),
                          child: const Text("Scan sample"),
                        ),
                      ),
                    ),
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
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key("barcode-fake-scan")));
    await tester.pump();
    await tester.pump();

    expect(find.text("Nutella"), findsOneWidget);
    expect(find.text("81 kcal"), findsOneWidget);
    await tester.enterText(find.byKey(const Key("barcode-quantity")), "2");
    await tester.pump();
    expect(find.text("162 kcal"), findsOneWidget);
    await tester.tap(find.text("Log to Breakfast"));
    await tester.pumpAndSettle();

    final item = saved.selection!.item;
    expect(item.name, "Nutella");
    expect(item.calories, 162);
    expect(item.protein, closeTo(1.8, 0.001));
    expect(item.carbs, closeTo(17.2, 0.001));
    expect(item.fats, closeTo(9.2, 0.001));
    expect(item.unit, "serving");
    expect(item.id.startsWith("log-"), isTrue);
  });

  testWidgets("a miss offers a photo or typing the food in", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    var snaps = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async {
                      snaps += 1;
                      return null;
                    },
                    onRestaurant: () async => null,
                    lookupBarcode: (_) async => const BarcodeMissing(),
                    barcodeCamera: (onCode) => Center(
                      child: TextButton(
                        onPressed: () => onCode("0000000000000"),
                        child: const Text("Scan sample"),
                      ),
                    ),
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
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text("Scan sample"));
    await tester.pump();
    await tester.pump();

    expect(find.text("No food came up for that barcode."), findsOneWidget);
    expect(find.text("Take a photo instead"), findsOneWidget);
    expect(find.text("Enter manually"), findsOneWidget);
    await tester.tap(find.text("Take a photo instead"));
    await tester.pumpAndSettle();
    expect(snaps, 1);
  });

  testWidgets("enter manually opens quick add", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async => null,
                    onRestaurant: () async => null,
                    lookupBarcode: (_) async => const BarcodeMissing(),
                    barcodeCamera: (onCode) => Center(
                      child: TextButton(
                        onPressed: () => onCode("0000000000000"),
                        child: const Text("Scan sample"),
                      ),
                    ),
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
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text("Scan sample"));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text("Enter manually"));
    await tester.pumpAndSettle();
    expect(find.text("Add to Breakfast"), findsOneWidget);
    expect(find.text("Add ingredient"), findsOneWidget);
    final quickAdd = tester.widget<ChoiceChip>(find.byKey(const Key("quick-add-mode")));
    expect(quickAdd.selected, isTrue);
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields.length, greaterThanOrEqualTo(5));
    for (final field in fields.take(5)) {
      expect(field.controller!.text, isEmpty);
    }
  });

  testWidgets("type it in instead opens the same empty macro form", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async => null,
                    onRestaurant: () async => null,
                    barcodeCamera: (_) => const ColoredBox(color: Color(0xFF111111)),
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
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text("Type it in instead"));
    await tester.pumpAndSettle();
    expect(find.text("Add to Breakfast"), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const Key("quick-add-mode"))).selected, isTrue);
    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields.take(5).every((field) => field.controller!.text.isEmpty), isTrue);
  });

  testWidgets("offline copy is different from a barcode that is not in the catalog", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BarcodeScanScreen(
        mealLabel: "Breakfast",
        lookup: (_) async => const BarcodeOffline(),
        initial: const BarcodeOffline(),
      ),
    ));
    expect(find.text("The lookup didn't go through."), findsOneWidget);
    expect(find.text("Take a photo instead"), findsOneWidget);
    expect(find.text("Enter manually"), findsOneWidget);
  });
}

class _Saved {
  dynamic selection;
}
