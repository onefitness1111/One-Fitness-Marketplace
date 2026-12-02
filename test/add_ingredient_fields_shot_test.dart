import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:shared_preferences/shared_preferences.dart";

const _phone = Size(375, 667);

Future<void> _loadFonts() async {
  final base = "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final loader = FontLoader("Roboto");
  for (final name in ["Roboto-Regular.ttf", "Roboto-Medium.ttf", "Roboto-Bold.ttf"]) {
    final bytes = await File("$base/$name").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
  final icons = FontLoader("MaterialIcons");
  final iconBytes = await File("$base/MaterialIcons-Regular.otf").readAsBytes();
  icons.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(iconBytes))));
  await icons.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("add ingredient screens show labels, units, and an estimate", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
    await tester.binding.setSurfaceSize(_phone);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _phone;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    await tester.pumpWidget(ProviderScope(
      child: RepaintBoundary(
        key: const Key("shot"),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
            primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
          ),
          home: Scaffold(
            backgroundColor: const Color(0xFF000000),
            body: AddFoodSheet(
              mealLabel: "Breakfast",
              mealSlot: "breakfast",
              recents: const [],
              savedMeals: const [],
              onSnap: _noop,
              onRestaurant: _noop,
              estimateIngredient: (name, quantity, unit) async {
                expect(name, "Feta cheese");
                expect(quantity, 4);
                expect(unit, "oz");
                return {"ok": true, "protein": 8, "carbs": 2, "fats": 12, "fiber": 0};
              },
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();

    final modeRow = tester.stateList<ScrollableState>(find.byType(Scrollable)).firstWhere(
          (state) => state.position.axis == Axis.horizontal && state.position.maxScrollExtent > 0,
        );
    modeRow.position.jumpTo(modeRow.position.maxScrollExtent);
    await tester.pump();
    await tester.tap(find.descendant(
      of: find.byKey(const Key("food-mode-chips")),
      matching: find.widgetWithText(ChoiceChip, "Quick add"),
    ));
    await tester.pump();
    final selected = tester.widget<ChoiceChip>(find.descendant(
      of: find.byKey(const Key("food-mode-chips")),
      matching: find.widgetWithText(ChoiceChip, "Quick add"),
    ));
    final selectedFill = selected.color?.resolve({WidgetState.selected});
    expect(selectedFill, const Color(0xFFFFFFFF));

    await _shot(tester, "nutrition-ingredient-empty.png", const [
      "ADD INGREDIENT",
      "Name",
      "Amount",
      "Unit",
      "Quantity",
      "Quick add",
    ]);
    await _reveal(tester, find.byKey(const Key("ingredient-fiber")));
    await _shot(tester, "nutrition-ingredient-empty-macros.png", const [
      "Protein (g)",
      "Carbs (g)",
      "Fat (g)",
      "Fiber (g)",
      "optional",
      "Estimate",
    ]);
    final formScroll = tester.stateList<ScrollableState>(find.byType(Scrollable)).lastWhere(
          (state) => state.position.axis == Axis.vertical && state.position.maxScrollExtent > 0,
        );
    formScroll.position.jumpTo(0);
    await tester.pump();

    await tester.tap(find.byKey(const Key("ingredient-unit")));
    await tester.pumpAndSettle();
    await _shot(tester, "nutrition-ingredient-units.png", const ["oz", "whole", "cup", "tsp", "tbsp", "slice"]);
    await tester.tapAt(const Offset(20, 40));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key("ingredient-name")), "Feta cheese");
    await tester.enterText(find.byKey(const Key("ingredient-amount")), "2");
    await tester.enterText(find.byKey(const Key("ingredient-quantity")), "2");
    await tester.pump();
    await _shot(tester, "nutrition-ingredient-before-estimate.png", const [
      "Feta cheese",
      "2",
      "Quantity",
      "Protein (g)",
    ]);

    await tester.ensureVisible(find.text("Estimate"));
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Estimate")).onPressed!.call();
    await tester.pump();
    await tester.pump();
    expect(find.text("4"), findsWidgets);
    expect(find.textContaining("Calories · 148"), findsOneWidget);
    await _reveal(tester, find.text("Add to meal"));
    await _shot(tester, "nutrition-ingredient-after-estimate.png", const [
      "Protein (g)",
      "4",
      "Calories · 148",
      "Add to meal",
      "AI estimated",
    ]);
  });
}

Future<FoodLogItem?> _noop() async => null;

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  // The add-food sheet uses the top 78% of the phone. Text laid out in the
  // black band under it is clipped, so it has to scroll up into the sheet.
  const visibleBottom = 667 * 0.78 - 16;
  for (var i = 0; i < 12; i++) {
    final rect = tester.getRect(finder);
    if (rect.top > 70 && rect.bottom < visibleBottom) return;
    final states = tester.stateList<ScrollableState>(find.byType(Scrollable)).where(
          (state) => state.position.axis == Axis.vertical && state.position.maxScrollExtent > state.position.pixels + 1,
        );
    if (states.isEmpty) return;
    final next = states.last;
    next.position.jumpTo((next.position.pixels + 40).clamp(0, next.position.maxScrollExtent));
    await tester.pump();
  }
}

Future<void> _shot(WidgetTester tester, String name, List<String> labels) async {
  final path = await _capture(tester, name);
  final bytes = File(path).readAsBytesSync();
  final image = im.decodePng(bytes);
  expect(image, isNotNull);
  expect(image!.width, 375);
  expect(image.height, 667);
  expect(bytes.length, greaterThan(4000));
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  for (final label in labels) {
    var matches = find.text(label);
    if (matches.evaluate().isEmpty) matches = find.textContaining(label);
    expect(matches, findsWidgets, reason: label);
    final rect = tester.getRect(matches.last).shift(-origin);
    var minL = 1 << 20;
    var maxL = 0;
    var ink = 0;
    final left = rect.left.floor().clamp(0, image.width - 1);
    final top = rect.top.floor().clamp(0, image.height - 1);
    final right = rect.right.ceil().clamp(left + 1, image.width);
    final bottom = rect.bottom.ceil().clamp(top + 1, image.height);
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        final pixel = image.getPixel(x, y);
        final lum = pixel.r.toInt() + pixel.g.toInt() + pixel.b.toInt();
        if (lum < minL) minL = lum;
        if (lum > maxL) maxL = lum;
        if (lum > 80) ink += 1;
      }
    }
    expect(maxL - minL, greaterThan(40), reason: "blank text: $label");
    expect(ink, greaterThan(8), reason: "blank text: $label");
  }
}

Future<String> _capture(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = "${dir.path}/$name";
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: 1);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    await File(path).writeAsBytes(data!.buffer.asUint8List());
  });
  return path;
}
