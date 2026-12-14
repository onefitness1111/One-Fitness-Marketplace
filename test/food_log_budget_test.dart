import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/features/trainer/clients/client_food_log_view.dart";

/// 2,200 kcal, 30/40/30. Fat target is 73.33 g and shows as 73 g.
const _plan = NutritionPlan(
  trainingTargets: MacroTargets(
    calories: "2200",
    protein: "30",
    carbs: "40",
    fats: "30",
  ),
);

const _caloriesOnly = NutritionPlan(
  trainingTargets: MacroTargets(calories: "2200"),
);

FoodLog _mixedLog() {
  return FoodLog(
    days: {
      "2026-12-14": {
        "breakfast": [
          const FoodLogItem(
            id: "bowl",
            name: "Greek yogurt bowl",
            qty: 1,
            unit: "meal",
            calories: 420,
            protein: 32,
            carbs: 48,
            fats: 12,
          ),
        ],
        "lunch": [
          const FoodLogItem(
            id: "lunch",
            name: "Chicken rice bowl",
            qty: 1,
            unit: "meal",
            calories: 610,
            protein: 48,
            carbs: 70,
            fats: 22,
          ),
        ],
        "dinner": [
          const FoodLogItem(
            id: "dinner",
            name: "Salmon and potatoes",
            qty: 1,
            unit: "meal",
            calories: 640,
            protein: 45,
            carbs: 72,
            fats: 24,
          ),
        ],
        "snacks": [
          const FoodLogItem(
            id: "snack",
            name: "Banana and rice cakes",
            qty: 1,
            unit: "meal",
            calories: 270,
            protein: 17,
            carbs: 70,
            fats: 15,
          ),
        ],
      },
    },
  );
}

/// Same totals, with fractions, so the summary has to round before it compares.
FoodLog _roundedLog() {
  return FoodLog(
    days: {
      "2026-12-14": {
        "lunch": [
          const FoodLogItem(
            id: "day",
            name: "Logged day",
            qty: 1,
            unit: "meal",
            calories: 1940,
            protein: 142.4,
            carbs: 259.6,
            fats: 73.4,
          ),
        ],
      },
    },
  );
}

/// Every ring is under its target. Nothing is over and nothing is exactly met.
FoodLog _underLog() {
  return FoodLog(
    days: {
      "2026-12-14": {
        "breakfast": [
          const FoodLogItem(
            id: "oats",
            name: "Oats and eggs",
            qty: 1,
            unit: "meal",
            calories: 400,
            protein: 20,
            carbs: 40,
            fats: 10,
          ),
        ],
        "lunch": [
          const FoodLogItem(
            id: "chicken",
            name: "Chicken salad",
            qty: 1,
            unit: "meal",
            calories: 700,
            protein: 60,
            carbs: 50,
            fats: 20,
          ),
        ],
      },
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets(
    "a day shows under, over, and on target, and the next day resets",
    (tester) async {
      await _pump(tester, log: _mixedLog(), nutrition: _plan);

      expect(find.text("1,940 / 2,200"), findsOneWidget);
      expect(find.text("260 left"), findsOneWidget);
      expect(find.text("142 / 165 g"), findsOneWidget);
      expect(find.text("23 g left"), findsOneWidget);
      expect(find.text("260 / 220 g"), findsOneWidget);
      expect(find.text("40 g over"), findsOneWidget);
      expect(find.text("73 / 73 g"), findsOneWidget);
      expect(find.text("on target"), findsOneWidget);
      expect(find.text("over"), findsOneWidget);
      expect(find.text("left"), findsNWidgets(2));
      expect(
        tester
            .widget<Text>(find.byKey(const Key("food-log-ring-carbs")))
            .style
            ?.color,
        AppColors.statusYellow,
      );
      expect(
        tester.widget<Text>(find.text("40 g over")).style?.color,
        AppColors.statusYellow,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key("food-log-ring-protein")))
            .style
            ?.color,
        AppColors.txt,
      );
      expect(find.textContaining("73.33"), findsNothing);
      expect(find.textContaining("%"), findsNothing);
      _expectPlainWording(tester);

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump();

      expect(find.text("0 / 2,200"), findsOneWidget);
      expect(find.text("2,200 left"), findsOneWidget);
      expect(find.text("0 / 165 g"), findsOneWidget);
      expect(find.text("165 g left"), findsOneWidget);
      expect(find.text("0 / 220 g"), findsOneWidget);
      expect(find.text("220 g left"), findsOneWidget);
      expect(find.text("0 / 73 g"), findsOneWidget);
      expect(find.text("73 g left"), findsOneWidget);
      expect(find.text("left"), findsNWidgets(4));
      expect(find.text("No food logged this day."), findsOneWidget);
      expect(find.text("Greek yogurt bowl"), findsNothing);

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump();
      expect(find.text("1,940 / 2,200"), findsOneWidget);
      expect(find.text("40 g over"), findsOneWidget);
      expect(find.text("Greek yogurt bowl"), findsOneWidget);
    },
  );

  testWidgets("fractional grams round before the budget is compared", (
    tester,
  ) async {
    await _pump(tester, log: _roundedLog(), nutrition: _plan);

    expect(find.text("23 g left"), findsOneWidget);
    expect(find.text("40 g over"), findsOneWidget);
    expect(find.text("on target"), findsOneWidget);
    expect(find.text("142 / 165 g"), findsOneWidget);
    expect(find.text("260 / 220 g"), findsOneWidget);
    expect(find.text("73 / 73 g"), findsOneWidget);
    expect(find.textContaining("73.4"), findsNothing);
    expect(find.textContaining("73.33"), findsNothing);
    expect(find.textContaining("142.4"), findsNothing);
    expect(find.textContaining("F 73g"), findsOneWidget);
  });

  testWidgets("nothing logged shows the full amount left", (tester) async {
    await _pump(
      tester,
      log: const FoodLog(),
      nutrition: _plan,
      day: DateTime(2026, 12, 14),
    );

    expect(find.text("0 / 2,200"), findsOneWidget);
    expect(find.text("2,200 left"), findsOneWidget);
    expect(find.text("165 g left"), findsOneWidget);
    expect(find.text("220 g left"), findsOneWidget);
    expect(find.text("73 g left"), findsOneWidget);
    expect(find.text("No food logged this day."), findsOneWidget);
    expect(find.text("over"), findsNothing);
  });

  testWidgets(
    "a day that meets every target shows on target and no gold",
    (tester) async {
      final log = FoodLog(
        days: {
          "2026-12-14": {
            "dinner": [
              const FoodLogItem(
                id: "full",
                name: "Full day",
                qty: 1,
                unit: "meal",
                calories: 2200,
                protein: 165,
                carbs: 220,
                fats: 73,
              ),
            ],
          },
        },
      );
      await _pump(tester, log: log, nutrition: _plan);

      expect(find.text("2,200 / 2,200"), findsOneWidget);
      expect(find.text("165 / 165 g"), findsOneWidget);
      expect(find.text("220 / 220 g"), findsOneWidget);
      expect(find.text("73 / 73 g"), findsOneWidget);
      expect(find.text("on target"), findsNWidgets(4));
      expect(find.text("left"), findsNothing);
      expect(find.text("over"), findsNothing);
    },
  );

  testWidgets("calories over turn the ring and the status gold", (tester) async {
    final log = FoodLog(
      days: {
        "2026-12-14": {
          "dinner": [
            const FoodLogItem(
              id: "over",
              name: "Long day",
              qty: 1,
              unit: "meal",
              calories: 2500,
              protein: 100,
              carbs: 100,
              fats: 40,
            ),
          ],
        },
      },
    );
    await _pump(tester, log: log, nutrition: _plan);

    expect(find.text("2,500 / 2,200"), findsOneWidget);
    expect(find.text("300 over"), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key("food-log-ring-calories")))
          .style
          ?.color,
      AppColors.statusYellow,
    );
    expect(find.text("65 g left"), findsOneWidget);
    expect(find.text("120 g left"), findsOneWidget);
    expect(find.text("33 g left"), findsOneWidget);
  });

  testWidgets("no macro targets show the grams only", (tester) async {
    await _pump(tester, log: _mixedLog(), nutrition: _caloriesOnly);

    expect(find.text("1,940 / 2,200"), findsOneWidget);
    expect(find.text("260 left"), findsOneWidget);
    expect(find.text("142 g"), findsOneWidget);
    expect(find.text("260 g"), findsOneWidget);
    expect(find.text("73 g"), findsOneWidget);
    expect(find.text("left"), findsOneWidget);
    expect(find.text("over"), findsNothing);
    expect(find.textContaining("%"), findsNothing);
    expect(find.textContaining("73.33"), findsNothing);
  });

  testWidgets("no plan shows the logged amounts without a target", (tester) async {
    final log = FoodLog(
      days: {
        "2026-12-14": {
          "breakfast": [
            const FoodLogItem(
              id: "oats",
              name: "Oats",
              qty: 1,
              unit: "cup",
              calories: 300,
              protein: 10.2,
              carbs: 50.4,
              fats: 6.2,
            ),
          ],
          "dinner": [
            const FoodLogItem(
              id: "snap-9",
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
    );
    await _pump(tester, log: log);

    expect(find.text("840 kcal"), findsOneWidget);
    expect(find.text("50 g"), findsOneWidget);
    expect(find.text("80 g"), findsOneWidget);
    expect(find.text("28 g"), findsOneWidget);
    expect(find.textContaining("%"), findsNothing);
    expect(find.textContaining("of "), findsNothing);
    expect(find.textContaining("10.2"), findsNothing);
  });

  testWidgets("every ring stays under the target", (tester) async {
    await _pump(tester, log: _underLog(), nutrition: _plan);

    expect(find.text("1,100 / 2,200"), findsOneWidget);
    expect(find.text("1,100 left"), findsOneWidget);
    expect(find.text("80 / 165 g"), findsOneWidget);
    expect(find.text("85 g left"), findsOneWidget);
    expect(find.text("90 / 220 g"), findsOneWidget);
    expect(find.text("130 g left"), findsOneWidget);
    expect(find.text("30 / 73 g"), findsOneWidget);
    expect(find.text("43 g left"), findsOneWidget);
    expect(find.text("over"), findsNothing);
    expect(find.text("on target"), findsNothing);
    expect(find.text("left"), findsNWidgets(4));
  });

  testWidgets("ring screenshots", (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, log: _mixedLog(), nutrition: _plan, shot: true);
    expect(find.text("40 g over"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/food-log-rings-over.png");

    await _pump(tester, log: _underLog(), nutrition: _plan, shot: true);
    expect(find.text("1,100 left"), findsOneWidget);
    expect(find.text("over"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/food-log-rings-under.png");
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required FoodLog log,
  NutritionPlan? nutrition,
  DateTime? day,
  bool shot = false,
}) async {
  final theme = AppTheme.current;
  final page = FoodLogDayPage(
    log: log,
    nutrition: nutrition,
    initialDay: day ?? DateTime(2026, 12, 14),
  );
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: "Inter"),
        primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Inter"),
      ),
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: shot
            ? RepaintBoundary(key: const Key("shot"), child: page)
            : page,
      ),
    ),
  );
  await tester.pump();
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
  }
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
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
  if (image == null) fail("Could not capture $path");
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  if (bytes == null) fail("Could not encode $path");
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
