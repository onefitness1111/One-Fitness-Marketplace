import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/meal_resize.dart";
import "package:onefitness/data/mock/meal_catalog.dart";
import "package:onefitness/data/models/meal_def.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:shared_preferences/shared_preferences.dart";

const _ratio = 2.0;

Future<void> _loadFonts() async {
  final base = "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final roboto = FontLoader("Roboto");
  for (final name in ["Roboto-Regular.ttf", "Roboto-Medium.ttf", "Roboto-Bold.ttf"]) {
    final bytes = await File("$base/$name").readAsBytes();
    roboto.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await roboto.load();
  final icons = FontLoader("MaterialIcons");
  final iconBytes = await File("$base/MaterialIcons-Regular.otf").readAsBytes();
  icons.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(iconBytes))));
  await icons.load();
}

NutritionMeal _catalog(MealDef meal) => NutritionMeal(
      id: "coach-${meal.id}",
      name: meal.name,
      calories: meal.calories,
      protein: meal.protein,
      carbs: meal.carbs,
      fats: meal.fats,
      ingredients: meal.ingredients,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets("meal menu, confirm, undo, replace, duplicate, and fitted portions", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpNutrition(tester, container);

    await tester.tap(find.byKey(const Key("nutrition-segment-meals")));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.tap(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.pumpAndSettle();

    final more = find.byKey(const Key("meal-more-meal-b1"));
    await Scrollable.ensureVisible(tester.element(more), alignment: 0.3);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text("Replace meal"), findsOneWidget);
    expect(find.text("Remove meal"), findsOneWidget);
    await _save(tester, "meal-menu-open.png");

    await tester.tap(find.text("Remove meal"));
    await tester.pumpAndSettle();
    expect(find.text("Remove this meal?"), findsOneWidget);
    expect(find.text("Cancel"), findsOneWidget);
    expect(find.text("Remove"), findsOneWidget);
    await _save(tester, "meal-remove-confirm.png");

    await tester.tap(find.text("Remove"));
    await tester.pumpAndSettle();
    expect(find.text("Removed Eggs & Oatmeal"), findsOneWidget);
    expect(find.text("Undo"), findsOneWidget);
    await _save(tester, "meal-undo-snackbar.png");
  });

  testWidgets("replace opens the meal picker", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await _pumpNutrition(tester, container);
    await tester.tap(find.byKey(const Key("nutrition-segment-meals")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.pumpAndSettle();
    final more = find.byKey(const Key("meal-more-meal-b1"));
    await Scrollable.ensureVisible(tester.element(more), alignment: 0.3);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.text("Replace meal"));
    await tester.pumpAndSettle();
    expect(find.text("CHOOSE YOUR BREAKFAST"), findsOneWidget);
    expect(find.text("Portions fit your budget"), findsWidgets);
    await _save(tester, "meal-replace-picker.png", bottomText: "Portions fit your budget");
  });

  testWidgets("duplicate prompt and added twice badge", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientRecordProvider.notifier).update((r) {
      NutritionMeal copy(String id) => NutritionMeal(
            id: id,
            name: "Greek Yogurt Protein Bowl",
            calories: 120,
            protein: 10,
            carbs: 12,
            fats: 3,
          );
      return r.copyWith(myMeals: {
        "breakfast": [copy("yogurt-1"), copy("yogurt-2")],
      });
    });
    await _pumpNutrition(tester, container);
    await tester.tap(find.byKey(const Key("nutrition-segment-meals")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.pumpAndSettle();
    expect(find.text("Added twice"), findsOneWidget);
    await _save(tester, "meal-added-twice.png", bottomText: "Added twice");

    await tester.ensureVisible(find.text("Choose (~550 kcal)").first);
    await tester.tap(find.text("Choose (~550 kcal)").first);
    await tester.pumpAndSettle();
    expect(find.text("CHOOSE YOUR BREAKFAST"), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, "Greek Yogurt");
    await tester.pumpAndSettle();
    final tile = find.text("Greek Yogurt Protein Bowl").hitTestable();
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text("Already in this meal. Add it again?"), findsOneWidget);
    expect(find.text("Add again"), findsOneWidget);
    await _save(tester, "meal-duplicate-prompt.png");
  });

  testWidgets("scramble and yogurt before and after a 550 kcal breakfast", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final scramble = kMealCatalog.firstWhere((m) => m.id == "bf-1");
    final yogurt = kMealCatalog.firstWhere((m) => m.id == "bf-2");
    final room = mealFitRoom(
      slotCalories: 550,
      chosenCalories: 0,
      dayCalories: 2500,
      loggedCalories: 0,
      proteinPct: "30",
      carbsPct: "45",
      fatsPct: "25",
    );
    final fittedScramble = mealFittedToBudget(scramble, room.budget)!;
    final fittedYogurt = mealFittedToBudget(yogurt, room.budget)!;
    container.read(clientRecordProvider.notifier).update((r) {
      return r.copyWith(
        myMeals: {"breakfast": [fittedScramble, fittedYogurt]},
        nutrition: r.nutrition!.copyWith(breakfast: [_catalog(scramble), _catalog(yogurt)]),
      );
    });
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: const Key("shot"),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _shotTheme(theme),
          home: const Scaffold(backgroundColor: Color(0xFF000000), body: NutritionTab()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("nutrition-segment-meals")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("meal-fold-meals-breakfast")));
    await tester.pumpAndSettle();
    expect(find.text("Portion sized to your plan"), findsNWidgets(2));
    expect(find.text("217"), findsOneWidget);
    expect(find.text("381"), findsOneWidget);
    expect(find.text("1 whole"), findsOneWidget);
    expect(find.text("0.5 tsp"), findsOneWidget);
    expect(find.text("0 cup"), findsNothing);
    expect(find.text("0 tsp"), findsNothing);
    expect(find.text("1.75 cup"), findsOneWidget);
    await _save(tester, "meal-fitted-before-after.png", bottomText: "Fit a serving to my budget");
  });

  testWidgets("quick add tab explains adding each food", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant"])
        "food_tab_tip:demo-alex:$key": true,
    });
    await _pumpSheet(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, "Quick add"));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("Use Add ingredient to add each food on your plate, one at a time."),
      findsOneWidget,
    );
    await _save(tester, "quick-add-tab.png");

    await tester.tap(find.text("Dismiss"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("add-ingredient-mode")));
    await tester.pumpAndSettle();
    expect(find.textContaining("log them together as one meal"), findsOneWidget);
    await _save(tester, "add-ingredient-several-foods.png", bottomText: "Add each food, then add another");
  });
}

Future<void> _pumpNutrition(WidgetTester tester, ProviderContainer container) async {
  const size = Size(390, 844);
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: RepaintBoundary(
      key: const Key("shot"),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _shotTheme(theme),
        home: const Scaffold(backgroundColor: Color(0xFF000000), body: NutritionTab()),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

ThemeData _shotTheme(ThemeData theme) {
  final text = theme.textTheme.apply(fontFamily: "Roboto");
  return theme.copyWith(
    textTheme: text,
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
    snackBarTheme: theme.snackBarTheme.copyWith(
      contentTextStyle: const TextStyle(color: Colors.white, fontFamily: "Roboto", fontSize: 14),
    ),
  );
}

Future<void> _pumpSheet(WidgetTester tester) async {
  const size = Size(390, 844);
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(ProviderScope(
    child: RepaintBoundary(
      key: const Key("shot"),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
          theme: _shotTheme(theme),
          home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: AddFoodSheet(
            mealLabel: "Breakfast",
            mealSlot: "breakfast",
            recents: const [],
            savedMeals: const [],
            onSnap: () async => null,
            onRestaurant: () async => null,
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _save(WidgetTester tester, String name, {String? bottomText}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = "${dir.path}/$name";
  var bottomLogical = boundary.size.height;
  if (bottomText != null) {
    final origin = tester.getTopLeft(find.byKey(const Key("shot")));
    final matches = find.textContaining(bottomText);
    expect(matches, findsWidgets);
    var bottom = 0.0;
    for (final element in matches.evaluate()) {
      final box = element.renderObject as RenderBox;
      final y = box.localToGlobal(Offset.zero).dy + box.size.height - origin.dy;
      if (y > bottom) bottom = y;
    }
    bottomLogical = bottom + 24;
  }
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: _ratio);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    final full = im.decodePng(data!.buffer.asUint8List())!;
    final cropBottom = (bottomLogical * _ratio).ceil().clamp(1, full.height);
    final cropped = im.copyCrop(full, x: 0, y: 0, width: full.width, height: cropBottom);
    await File(path).writeAsBytes(im.encodePng(cropped));
  });
  final bytes = File(path).readAsBytesSync();
  expect(bytes.length, greaterThan(8000), reason: name);
}
