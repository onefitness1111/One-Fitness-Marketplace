import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/theme/app_theme.dart";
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

  testWidgets("mode chips scroll on one line and quick add fields stay labeled", (tester) async {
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
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
        ),
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: Align(
            alignment: Alignment.topCenter,
            child: RepaintBoundary(
              key: const Key("shot"),
              child: const SizedBox(
                width: 375,
                height: 667,
                child: AddFoodSheet(
                  mealLabel: "Breakfast",
                  mealSlot: "breakfast",
                  recents: [],
                  savedMeals: [],
                  onSnap: _noop,
                  onRestaurant: _noop,
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    final chips = tester.widgetList<ChoiceChip>(find.descendant(
      of: find.byKey(const Key("food-mode-chips")),
      matching: find.byType(ChoiceChip),
    ));
    expect(
      chips.map((chip) => (chip.label as Text).data).toList(),
      ["Your meals", "Search", "Take a pic", "Restaurant", "Quick add"],
    );
    final row = tester.getRect(find.byKey(const Key("food-mode-chips")));
    final centers = chips.map((chip) => tester.getCenter(find.byWidget(chip))).toList();
    expect(centers.every((point) => (point.dy - centers.first.dy).abs() < 4), isTrue);
    expect(row.width, lessThanOrEqualTo(375));
    final scrolls = find.descendant(
      of: find.byKey(const Key("food-mode-chips")),
      matching: find.byType(Scrollable),
    );
    final overflows = scrolls.evaluate().isNotEmpty &&
        tester.state<ScrollableState>(scrolls).position.maxScrollExtent > 2;
    expect(find.byKey(const Key("food-mode-chips-fade")), overflows ? findsOneWidget : findsNothing);
    expect(find.byKey(const Key("food-mode-chips-arrow")), overflows ? findsOneWidget : findsNothing);
    await _shot(tester, "nutrition-chips-start.png", const ["Your meals", "Search", "Take a pic"]);

    if (overflows) {
      final scroll = tester.state<ScrollableState>(scrolls);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(find.byKey(const Key("food-mode-chips-fade")), findsNothing);
      expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
    }
    expect(find.text("Quick add"), findsOneWidget);
    await _shot(tester, "nutrition-chips-end.png", const ["Restaurant", "Quick add"]);

    await tester.tap(find.widgetWithText(ChoiceChip, "Quick add"));
    await tester.pump();
    await tester.tap(find.byKey(const Key("quick-add-mode")));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(0), "Granola bar");
    await tester.enterText(find.byType(TextField).at(1), "190");
    await tester.enterText(find.byType(TextField).at(2), "4");
    await tester.enterText(find.byType(TextField).at(3), "28");
    await tester.enterText(find.byType(TextField).at(4), "7");
    await tester.pump();
    final quick = tester.getCenter(find.byKey(const Key("quick-add-mode")));
    final ingredient = tester.getCenter(find.byKey(const Key("add-ingredient-mode")));
    expect((quick.dy - ingredient.dy).abs(), lessThan(4));
    await _shot(tester, "nutrition-quick-add-labeled.png", const [
      "Food",
      "Calories",
      "Protein (g)",
      "Carbs (g)",
      "Fat (g)",
      "Granola bar",
    ]);
  });
}

Future<FoodLogItem?> _noop() async => null;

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
    final matches = find.text(label);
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
        final p = image.getPixel(x, y);
        final l = p.r.toInt() + p.g.toInt() + p.b.toInt();
        if (l < minL) minL = l;
        if (l > maxL) maxL = l;
        if (l > 80) ink += 1;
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
