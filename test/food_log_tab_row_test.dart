import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "package:onefitness/core/nutrition/open_food_facts.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:shared_preferences/shared_preferences.dart";

const _labels = [
  "Your meals",
  "Search",
  "Take a pic",
  "Restaurant",
  "Quick add",
];

Future<void> _loadFonts() async {
  final base =
      "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final loader = FontLoader("Roboto");
  for (final name in [
    "Roboto-Regular.ttf",
    "Roboto-Medium.ttf",
    "Roboto-Bold.ttf",
  ]) {
    final bytes = await File("$base/$name").readAsBytes();
    loader.addFont(
      Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("a wide phone shows all five food tabs and no arrow", (
    tester,
  ) async {
    await _pumpSheet(tester, const Size(430, 900));

    _expectLabels(tester);
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
    expect(find.byKey(const Key("food-mode-chips-fade")), findsNothing);
    expect(find.byKey(const Key("food-mode-chips-fade-left")), findsNothing);
    for (final label in _labels) {
      expect(_insideRow(tester, label), isTrue, reason: label);
    }
    final font = _chip(tester, "Restaurant").labelStyle?.fontSize;
    expect(font, inInclusiveRange(10, 12));

    await tester.tap(find.widgetWithText(ChoiceChip, "Search"));
    await tester.pumpAndSettle();
    expect(_chip(tester, "Search").selected, isTrue);
    expect(_chip(tester, "Your meals").selected, isFalse);
    expect(_insideRow(tester, "Quick add"), isTrue);
  });

  testWidgets(
    "a narrow phone shows the arrow, and tapping it reveals Quick add",
    (tester) async {
      await _pumpSheet(tester, const Size(320, 900));

      _expectLabels(tester);
      expect(find.byKey(const Key("food-mode-chips-arrow")), findsOneWidget);
      expect(find.byKey(const Key("food-mode-chips-fade")), findsOneWidget);
      expect(find.byKey(const Key("food-mode-chips-fade-left")), findsNothing);
      expect(_insideRow(tester, "Quick add"), isFalse);
      expect(_chip(tester, "Quick add").labelStyle?.fontSize, 10);

      final icon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key("food-mode-chips-arrow")),
          matching: find.byType(Icon),
        ),
      );
      expect(icon.icon, LucideIcons.chevronRight);
      expect(icon.color, AppColors.gold);

      await tester.tap(find.byKey(const Key("food-mode-chips-arrow")));
      await tester.pumpAndSettle();

      expect(_insideRow(tester, "Quick add"), isTrue);
      expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
      expect(find.byKey(const Key("food-mode-chips-fade")), findsNothing);
      expect(
        find.byKey(const Key("food-mode-chips-fade-left")),
        findsOneWidget,
      );
    },
  );

  testWidgets("large text keeps the arrow when the tabs no longer fit", (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      const Size(430, 900),
      textScaler: const TextScaler.linear(1.8),
    );

    _expectLabels(tester);
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsOneWidget);
    expect(_insideRow(tester, "Quick add"), isFalse);
    expect(
      _chip(tester, "Your meals").labelStyle?.fontSize,
      greaterThanOrEqualTo(10),
    );

    await tester.tap(find.byKey(const Key("food-mode-chips-arrow")));
    await tester.pumpAndSettle();
    expect(_insideRow(tester, "Quick add"), isTrue);
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
  });

  testWidgets("enter manually scrolls the Quick add tab into view", (
    tester,
  ) async {
    const size = Size(320, 900);
    SharedPreferences.setMockInitialValues({
      for (final key in [
        "your-meals",
        "search",
        "take-a-pic",
        "restaurant",
        "quick-add",
      ])
        "food_tab_tip:demo-alex:$key": true,
    });
    await tester.binding.setSurfaceSize(size);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
            primaryTextTheme: theme.primaryTextTheme.apply(
              fontFamily: "Roboto",
            ),
          ),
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
                      onSnap: _noop,
                      onRestaurant: _noop,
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
      ),
    );

    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsOneWidget);

    await tester.ensureVisible(_chipFinder("Take a pic"));
    await tester.tap(_chipFinder("Take a pic"));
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

    expect(_chip(tester, "Quick add").selected, isTrue);
    expect(_insideRow(tester, "Quick add"), isTrue);
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
    expect(find.text("Add ingredient"), findsOneWidget);
  });
}

const _tabs = Key("food-mode-chips");

Finder _chipFinder(String label) {
  return find.descendant(
    of: find.byKey(_tabs),
    matching: find.widgetWithText(ChoiceChip, label),
  );
}

ChoiceChip _chip(WidgetTester tester, String label) =>
    tester.widget<ChoiceChip>(_chipFinder(label));

void _expectLabels(WidgetTester tester) {
  expect(
    tester
        .widgetList<ChoiceChip>(
          find.descendant(
            of: find.byKey(_tabs),
            matching: find.byType(ChoiceChip),
          ),
        )
        .map((chip) {
          return (chip.label as Text).data;
        })
        .toList(),
    _labels,
  );
}

bool _insideRow(WidgetTester tester, String label) {
  final text = find.descendant(
    of: _chipFinder(label),
    matching: find.text(label),
  );
  final chipRect = tester.getRect(text);
  final rowRect = tester.getRect(find.byKey(_tabs));
  return chipRect.left >= rowRect.left - 1 &&
      chipRect.right <= rowRect.right + 1;
}

Future<void> _pumpSheet(
  WidgetTester tester,
  Size size, {
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  SharedPreferences.setMockInitialValues({
    for (final key in [
      "your-meals",
      "search",
      "take-a-pic",
      "restaurant",
      "quick-add",
    ])
      "food_tab_tip:demo-alex:$key": true,
  });
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
        ),
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          );
        },
        home: Scaffold(
          body: AddFoodSheet(
            mealLabel: "Breakfast",
            mealSlot: "breakfast",
            recents: const [],
            savedMeals: const [],
            onSnap: _noop,
            onRestaurant: _noop,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

Future<FoodLogItem?> _noop() async => null;
