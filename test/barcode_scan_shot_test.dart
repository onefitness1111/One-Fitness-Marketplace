import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/nutrition/open_food_facts.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/plans/barcode_scan_screen.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:shared_preferences/shared_preferences.dart";

const _phone = Size(375, 667);

const _nutella = {
  "status": 1,
  "product": {
    "product_name": "Nutella",
    "serving_quantity": 15,
    "nutriments": {
      "energy-kcal_serving": 81,
      "proteins_serving": 0.9,
      "carbohydrates_serving": 8.6,
      "fat_serving": 4.6,
    },
  },
};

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

  testWidgets("barcode screens at phone size", (tester) async {
    await tester.binding.setSurfaceSize(_phone);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final themed = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
    );

    Future<void> host(Widget child) {
      return tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: themed,
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: RepaintBoundary(
            key: const Key("shot"),
            child: SizedBox(width: 375, height: 667, child: child),
          ),
        ),
      ));
    }

    await host(BarcodeScanScreen(
      key: const Key("shot-scanner"),
      mealLabel: "Breakfast",
      lookup: (_) async => const BarcodeMissing(),
      camera: (_) => const ColoredBox(color: Color(0xFF111111)),
    ));
    await tester.pump();
    await _shot(tester, "nutrition-barcode-scanner.png", const [
      "Scan barcode",
      "Hold the barcode inside the frame.",
    ]);

    final food = scannedFoodFromOpenFoodFacts(_nutella, code: "3017620422003")!;
    await host(BarcodeScanScreen(
      key: const Key("shot-confirm"),
      mealLabel: "Breakfast",
      lookup: (_) async => BarcodeFound(food),
      initial: BarcodeFound(food),
    ));
    await tester.pump();
    await _shot(tester, "nutrition-barcode-confirm.png", const [
      "Nutella",
      "81 kcal",
      "Log to Breakfast",
    ]);

    await host(const BarcodeScanScreen(
      key: Key("shot-miss"),
      mealLabel: "Breakfast",
      lookup: _missing,
      initial: BarcodeMissing(),
    ));
    await tester.pump();
    await _shot(tester, "nutrition-barcode-not-found.png", const [
      "No food came up for that barcode.",
      "Take a photo instead",
      "Enter manually",
    ]);

    SharedPreferences.setMockInitialValues({"meal_fold:demo-alex:log:breakfast": true});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final logged = food.logged(quantity: 1, servingGrams: 15, id: "log-nutella");
    container.read(clientRecordProvider.notifier).update(
          (record) => record.copyWith(
            foodLog: record.foodLog.add(foodLogDate(DateTime.now()), "breakfast", logged),
          ),
        );
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: themed,
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: RepaintBoundary(
            key: const Key("shot"),
            child: SizedBox(
              width: 375,
              height: 667,
              child: ColoredBox(
                color: const Color(0xFF000000),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                  child: FoodLogSection(
                    day: DateTime.now(),
                    dayType: "training",
                    part: FoodLogPart.meals,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining("Nutella"), findsWidgets);
    await _shot(tester, "nutrition-barcode-logged-breakfast.png", const ["Breakfast"]);
    final line = tester.getRect(find.textContaining("Nutella").first);
    final origin = tester.getTopLeft(find.byKey(const Key("shot")));
    final bytes = File("/opt/cursor/artifacts/nutrition-barcode-logged-breakfast.png").readAsBytesSync();
    _expectGlyphs(im.decodePng(bytes)!, line.shift(-origin));
  });
}

Future<BarcodeLookup> _missing(String code) async => const BarcodeMissing();

Future<void> _shot(WidgetTester tester, String name, List<String> labels) async {
  final path = await _capture(tester, name);
  final bytes = File(path).readAsBytesSync();
  final image = im.decodePng(bytes);
  expect(image, isNotNull);
  expect(image!.width, 375);
  expect(image.height, 667);
  expect(bytes.length, greaterThan(5000));
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  for (final label in labels) {
    final matches = find.text(label);
    if (matches.evaluate().isEmpty) {
      final texts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).whereType<String>().toList();
      fail("missing \"$label\" in $name. visible text: $texts");
    }
    _expectGlyphs(image, tester.getRect(matches.last).shift(-origin));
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

void _expectGlyphs(im.Image image, Rect rect) {
  final left = rect.left.floor().clamp(0, image.width - 1);
  final top = rect.top.floor().clamp(0, image.height - 1);
  final right = rect.right.ceil().clamp(left + 1, image.width);
  final bottom = rect.bottom.ceil().clamp(top + 1, image.height);
  var minL = 1 << 20;
  var maxL = 0;
  var ink = 0;
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final p = image.getPixel(x, y);
      final l = p.r.toInt() + p.g.toInt() + p.b.toInt();
      if (l < minL) minL = l;
      if (l > maxL) maxL = l;
      if (l > 80) ink += 1;
    }
  }
  expect(maxL - minL, greaterThan(40), reason: "text at $rect has no contrast");
  expect(ink, greaterThan(8), reason: "text at $rect looks blank");
}
