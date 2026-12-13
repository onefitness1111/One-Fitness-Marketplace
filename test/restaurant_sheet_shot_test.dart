import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/meal_resize.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/restaurant_sheet.dart";

const _ratio = 2.0;

Future<void> _loadFonts() async {
  final base =
      "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final roboto = FontLoader("Roboto");
  for (final name in [
    "Roboto-Regular.ttf",
    "Roboto-Medium.ttf",
    "Roboto-Bold.ttf",
  ]) {
    final bytes = await File("$base/$name").readAsBytes();
    roboto.addFont(
      Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
  }
  await roboto.load();
}

FoodLogItem _dish(
  String name,
  int calories,
  double protein,
  double carbs,
  double fats,
) {
  return FoodLogItem(
    id: name,
    name: name,
    qty: 1,
    unit: "serving",
    calories: calories,
    protein: protein,
    carbs: carbs,
    fats: fats,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("sample lunch list is ordered by protein fit", (tester) async {
    // Passed in an order that is not the protein order. The sheet sorts.
    final items = [
      _dish("Side salad", 160, 4, 10, 9),
      _dish("Turkey wrap", 480, 26, 42, 16),
      _dish("Grilled salmon plate", 540, 39, 8, 22),
      _dish("Chicken rice bowl", 560, 36, 48, 14),
    ];
    await _pump(
      tester,
      RestaurantSheetPreview(
        slot: "lunch",
        label: "Lunch",
        budget: const SlotBudget(
          calories: 600,
          protein: 50,
          carbs: 60,
          fats: 25,
        ),
        proteinTarget: 40,
        placeName: "Harbor Grill",
        placeAddress: "120 Market Street",
        items: items,
      ),
    );

    final names = [
      "Grilled salmon plate",
      "Chicken rice bowl",
      "Turkey wrap",
      "Side salad",
    ];
    _expectTopToBottom(tester, names);
    expect(find.text("Estimate"), findsOneWidget);
    expect(find.textContaining("around 600 kcal"), findsOneWidget);
    await _save(tester, "restaurant-protein-sort.png", lastItem: "Side salad");
  });

  testWidgets("sample snack list is snack-sized and ordered by protein fit", (
    tester,
  ) async {
    final items = [
      _dish("Side of fruit", 120, 1, 28, 0),
      _dish("Apple slices with peanut butter", 210, 6, 22, 12),
      _dish("Berry smoothie", 180, 16, 24, 3),
      _dish("Grilled chicken bites", 190, 24, 2, 8),
    ];
    await _pump(
      tester,
      RestaurantSheetPreview(
        slot: "snacks",
        label: "Snacks & Smoothies",
        budget: const SlotBudget(
          calories: 250,
          protein: 30,
          carbs: 30,
          fats: 12,
        ),
        proteinTarget: 25,
        placeName: "Harbor Grill",
        placeAddress: "120 Market Street",
        items: items,
      ),
    );

    _expectTopToBottom(tester, [
      "Grilled chicken bites",
      "Berry smoothie",
      "Apple slices with peanut butter",
      "Side of fruit",
    ]);
    expect(find.text("RESTAURANT · SNACKS & SMOOTHIES"), findsOneWidget);
    expect(find.textContaining("around 250 kcal"), findsOneWidget);
    await _save(tester, "restaurant-snacks.png", lastItem: "Side of fruit");
  });
}

void _expectTopToBottom(WidgetTester tester, List<String> names) {
  var previous = -1.0;
  for (final name in names) {
    final y = tester.getTopLeft(find.text(name)).dy;
    expect(y, greaterThan(previous), reason: name);
    previous = y;
  }
}

Future<void> _pump(WidgetTester tester, Widget sheet) async {
  const size = Size(390, 844);
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const Key("shot"),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
        ),
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: ColoredBox(
            color: const Color(0xFF161617),
            child: SizedBox(height: 844, width: 390, child: sheet),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _save(
  WidgetTester tester,
  String name, {
  required String lastItem,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = "${dir.path}/$name";
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  final card = tester.getRect(find.byKey(Key("restaurant-item-$lastItem")));
  final bottomLogical = card.bottom - origin.dy + 20;
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: _ratio);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    final full = im.decodePng(data!.buffer.asUint8List())!;
    final bottom = (bottomLogical * _ratio).ceil().clamp(1, full.height);
    final cropped = im.copyCrop(
      full,
      x: 0,
      y: 0,
      width: full.width,
      height: bottom,
    );
    await File(path).writeAsBytes(im.encodePng(cropped));
  });
  final bytes = File(path).readAsBytesSync();
  expect(bytes.length, greaterThan(8000), reason: name);
  final image = im.decodePng(bytes);
  expect(image, isNotNull, reason: name);
  expect(image!.width, greaterThan(200), reason: name);
  expect(image.height, greaterThan(200), reason: name);
}
