import "dart:convert";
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
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:shared_preferences/shared_preferences.dart";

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
  final icons = FontLoader("MaterialIcons");
  final iconBytes = await File("$base/MaterialIcons-Regular.otf").readAsBytes();
  icons.addFont(
    Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(iconBytes))),
  );
  await icons.load();

  final config =
      jsonDecode(File(".dart_tool/package_config.json").readAsStringSync())
          as Map;
  String? lucide;
  for (final pkg in config["packages"] as List) {
    if (pkg["name"] != "lucide_flutter") continue;
    final root = Directory.current.uri
        .resolve(".dart_tool/")
        .resolve(pkg["rootUri"] as String);
    final folder = root.toFilePath();
    lucide = "${folder.endsWith("/") ? folder : "$folder/"}assets/lucide.ttf";
  }
  final lucideFile = File(lucide!);
  final lucideFont = FontLoader("packages/lucide_flutter/LucideIcons");
  final lucideBytes = await lucideFile.readAsBytes();
  lucideFont.addFont(
    Future<ByteData>.value(
      ByteData.sublistView(Uint8List.fromList(lucideBytes)),
    ),
  );
  await lucideFont.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("log food tabs at phone widths", (tester) async {
    await _pumpSheet(tester, const Size(390, 844));
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
    for (final label in [
      "Your meals",
      "Search",
      "Take a pic",
      "Restaurant",
      "Quick add",
    ]) {
      expect(_insideTabs(tester, label), isTrue, reason: label);
    }
    await _saveCrop(
      tester,
      "food-tabs-iphone-390.png",
      bottomOf: find.byKey(const Key("food-mode-chips")),
      pad: 18,
    );

    await _pumpSheet(tester, const Size(320, 780));
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsOneWidget);
    expect(find.byKey(const Key("food-mode-chips-fade")), findsOneWidget);
    expect(_insideTabs(tester, "Quick add"), isFalse);
    await _saveCrop(
      tester,
      "food-tabs-narrow-320.png",
      bottomOf: find.byKey(const Key("food-mode-chips")),
      pad: 18,
    );

    await tester.tap(find.byKey(const Key("food-mode-chips-arrow")));
    await tester.pumpAndSettle();
    expect(_insideTabs(tester, "Quick add"), isTrue);
    expect(find.byKey(const Key("food-mode-chips-arrow")), findsNothing);
    expect(find.byKey(const Key("food-mode-chips-fade-left")), findsOneWidget);
    await _saveCrop(
      tester,
      "food-tabs-narrow-320-end.png",
      bottomOf: find.byKey(const Key("food-mode-chips")),
      pad: 18,
    );
  });

  testWidgets("my guidelines header collapsed and expanded", (tester) async {
    const size = Size(390, 2200);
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
        child: ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
              primaryTextTheme: theme.primaryTextTheme.apply(
                fontFamily: "Roboto",
              ),
            ),
            home: const Scaffold(body: NutritionTab()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const Key("nutrition-guidelines"));
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    expect(find.text("Tap to read ⌄"), findsOneWidget);
    await _saveFinder(tester, "guidelines-collapsed.png", card, pad: 8);

    await tester.tap(card);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.ensureVisible(card);
    await tester.pump();
    expect(find.textContaining("Eat around your workout"), findsOneWidget);
    expect(find.text("Alex"), findsNothing);
    await _saveFinder(tester, "guidelines-expanded.png", card, pad: 8);
  });
}

bool _insideTabs(WidgetTester tester, String label) {
  final text = find.descendant(
    of: find.descendant(
      of: find.byKey(const Key("food-mode-chips")),
      matching: find.widgetWithText(ChoiceChip, label),
    ),
    matching: find.text(label),
  );
  final chip = tester.getRect(text);
  final row = tester.getRect(find.byKey(const Key("food-mode-chips")));
  return chip.left >= row.left - 1 && chip.right <= row.right + 1;
}

Future<void> _pumpSheet(WidgetTester tester, Size size) async {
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
    RepaintBoundary(
      key: const Key("shot"),
      child: ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
            primaryTextTheme: theme.primaryTextTheme.apply(
              fontFamily: "Roboto",
            ),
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
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<FoodLogItem?> _noop() async => null;

Future<void> _saveCrop(
  WidgetTester tester,
  String name, {
  required Finder bottomOf,
  required double pad,
}) async {
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  final bottom = tester.getRect(bottomOf).bottom - origin.dy + pad;
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  await _write(tester, name, Rect.fromLTWH(0, 0, size.width, bottom));
}

Future<void> _saveFinder(
  WidgetTester tester,
  String name,
  Finder finder, {
  required double pad,
}) async {
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  final rect = tester.getRect(finder).shift(-origin).inflate(pad);
  await _write(tester, name, rect);
}

Future<void> _write(WidgetTester tester, String name, Rect crop) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = "${dir.path}/$name";
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: _ratio);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    final full = im.decodePng(data!.buffer.asUint8List())!;
    final x = (crop.left * _ratio).floor().clamp(0, full.width - 1);
    final y = (crop.top * _ratio).floor().clamp(0, full.height - 1);
    final width = (crop.width * _ratio).ceil().clamp(1, full.width - x);
    final height = (crop.height * _ratio).ceil().clamp(1, full.height - y);
    final cropped = im.copyCrop(full, x: x, y: y, width: width, height: height);
    await File(path).writeAsBytes(im.encodePng(cropped));
  });
  final bytes = File(path).readAsBytesSync();
  expect(bytes.length, greaterThan(2500), reason: name);
  final image = im.decodePng(bytes);
  expect(image, isNotNull, reason: name);
  expect(image!.width, greaterThan(80), reason: name);
  expect(image.height, greaterThan(40), reason: name);
}
