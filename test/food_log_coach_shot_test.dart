import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/nutrition/food_log_view.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/features/trainer/clients/client_food_log_view.dart";

const _bowlLines = [
  MyMealLine(
    name: "Greek yogurt",
    qty: 6,
    unit: "oz",
    calories: 100,
    protein: 17,
    carbs: 6,
    fats: 0,
  ),
  MyMealLine(
    name: "Berries",
    qty: 4,
    unit: "oz",
    calories: 50,
    protein: 1,
    carbs: 12,
    fats: 0,
  ),
  MyMealLine(
    name: "Honey",
    qty: 1,
    unit: "tbsp",
    calories: 64,
    protein: 0,
    carbs: 17,
    fats: 0,
  ),
];

FoodLog _dayLog() {
  return FoodLog(
    days: {
      "2026-12-14": {
        "breakfast": [
          FoodLogItem(
            id: "bowl",
            name: "Greek yogurt bowl",
            qty: 1,
            unit: "meal",
            calories: 214,
            protein: 18,
            carbs: 35,
            fats: 0,
            loggedAt: DateTime(2026, 12, 14, 7, 42),
            lines: _bowlLines,
          ),
          const FoodLogItem(
            id: "oats",
            name: "Oats",
            qty: 1,
            unit: "cup",
            calories: 150,
            protein: 5,
            carbs: 27,
            fats: 3,
          ),
        ],
      },
    },
  );
}

FoodLog _oldLog() {
  return FoodLog(
    days: {
      "2026-12-14": {
        "lunch": [
          const FoodLogItem(
            id: "old",
            name: "Turkey wrap",
            qty: 1,
            unit: "meal",
            calories: 450,
            protein: 32,
            carbs: 38,
            fats: 16,
          ),
          const FoodLogItem(
            id: "apple",
            name: "Apple",
            qty: 1,
            unit: "quantity",
            calories: 95,
            protein: 0,
            carbs: 25,
            fats: 0,
          ),
        ],
      },
    },
    myMeals: const [
      MyMeal(
        name: "Turkey wrap",
        lines: [
          MyMealLine(
            name: "Turkey",
            qty: 4,
            unit: "oz",
            calories: 180,
            protein: 28,
            carbs: 0,
            fats: 4,
          ),
          MyMealLine(
            name: "Tortilla",
            qty: 1,
            unit: "whole",
            calories: 140,
            protein: 4,
            carbs: 24,
            fats: 3,
          ),
          MyMealLine(
            name: "Lettuce",
            qty: 1,
            unit: "cup",
            calories: 5,
            protein: 0,
            carbs: 1,
            fats: 0,
          ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("coach food log screenshots", (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, _dayLog());
    expect(find.text("Greek yogurt"), findsNothing);
    expect(find.text("Oats"), findsOneWidget);
    expect(find.textContaining("7:42 AM"), findsOneWidget);
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/coach-food-log-collapsed.png");

    await tester.tap(find.byKey(const Key("food-log-meal-bowl")));
    await tester.pumpAndSettle();
    expect(find.text("Greek yogurt"), findsOneWidget);
    expect(find.text("Berries"), findsOneWidget);
    expect(find.text("Honey"), findsOneWidget);
    expect(find.textContaining("6 oz"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/coach-food-log-expanded.png");

    await _pump(tester, _oldLog());
    expect(find.text(foodLogFromSavedMeal), findsNothing);
    await tester.tap(find.byKey(const Key("food-log-meal-old")));
    await tester.pumpAndSettle();
    expect(find.text(foodLogFromSavedMeal), findsOneWidget);
    expect(find.text("Turkey"), findsOneWidget);
    expect(find.text("Tortilla"), findsOneWidget);
    expect(find.text("Lettuce"), findsOneWidget);
    expect(find.text("Apple"), findsOneWidget);
    expect(find.byKey(const Key("food-log-meal-apple")), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/coach-food-log-saved-meal.png");
  });

  testWidgets("an expanded plate shows the client note", (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final log = FoodLog(days: {
      "2026-12-14": {
        "lunch": [
          const FoodLogItem(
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
              MyMealLine(name: "Ranch", qty: 2, unit: "tbsp", calories: 130, protein: 0, carbs: 2, fats: 14),
            ],
          ),
        ],
      },
    });

    await _pump(tester, log);
    expect(find.textContaining("Client note:"), findsNothing);
    await tester.tap(find.byKey(const Key("food-log-meal-snap-note")));
    await tester.pumpAndSettle();
    expect(find.text("Client note: 6 oz chicken, 2 tbsp ranch, rice under the chicken"), findsOneWidget);
    expect(find.text("Chicken"), findsOneWidget);
    expect(find.text("Ranch"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/coach-food-log-client-note.png");
  });
}

Future<void> _pump(WidgetTester tester, FoodLog log) async {
  final theme = AppTheme.current;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: "Inter"),
        primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Inter"),
      ),
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: RepaintBoundary(
          key: const Key("shot"),
          child: FoodLogDayPage(
            log: log,
            nutrition: const NutritionPlan(
              trainingTargets: MacroTargets(
                calories: "2200",
                protein: "30",
                carbs: "40",
                fats: "30",
              ),
            ),
            initialDay: DateTime(2026, 12, 14),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _loadFonts() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final loader = FontLoader("Inter");
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(
      Future.value(
        ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync())),
      ),
    );
  }
  await loader.load();

  final icons = File(
    "${Platform.environment["HOME"]}/flutter/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/MaterialIcons-Regular.otf",
  );
  if (!icons.existsSync()) fail("Material Icons font is missing");
  final iconLoader = FontLoader("MaterialIcons");
  iconLoader.addFont(
    Future.value(
      ByteData.sublistView(Uint8List.fromList(icons.readAsBytesSync())),
    ),
  );
  await iconLoader.load();
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  if (image == null) return;
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
