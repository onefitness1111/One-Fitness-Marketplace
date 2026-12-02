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
import "package:onefitness/features/client/plans/barcode_scan_screen.dart";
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
      camera: _packagePreview,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await _shot(tester, "nutrition-barcode-scanner-preview.png", const [
      "Point your camera at the barcode on the package",
      "Type it in instead",
      "Light",
    ]);
  });

  testWidgets("enter manually opens the empty macro form for that meal", (tester) async {
    SharedPreferences.setMockInitialValues({
      for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
        "food_tab_tip:demo-alex:$key": true,
    });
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
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: const Color(0xFF161617),
                    builder: (_) => AddFoodSheet(
                      mealLabel: "Breakfast",
                      mealSlot: "breakfast",
                      recents: const [],
                      savedMeals: const [],
                      onSnap: () async => null,
                      onRestaurant: () async => null,
                      lookupBarcode: (_) async => const BarcodeMissing(),
                      barcodeCamera: (onCode) => Align(
                        alignment: Alignment.topLeft,
                        child: TextButton(
                          onPressed: () => onCode("000111222333"),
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
    ));

    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ChoiceChip, "Take a pic");
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    for (var i = 0; i < 30 && find.text("Scan sample").evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    for (var i = 0; i < 30 && find.text("Scan sample").evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.widget<TextButton>(find.widgetWithText(TextButton, "Scan sample")).onPressed!.call();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("No food came up for that barcode."), findsOneWidget);
    await tester.tap(find.text("Enter manually"));
    await tester.pumpAndSettle();

    expect(find.text("Add to Breakfast"), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.byKey(const Key("quick-add-mode"))).selected, isTrue);
    final empty = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(empty.length, greaterThanOrEqualTo(5));
    for (final field in empty.take(5)) {
      expect(field.controller!.text, isEmpty);
    }
    await tester.binding.setSurfaceSize(_phone);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pump();
    await _shot(tester, "nutrition-barcode-enter-manually.png", const ["Add to Breakfast", "QUICK ADD"]);

    await tester.enterText(find.byType(TextField).at(0), "Granola bar");
    await tester.enterText(find.byType(TextField).at(1), "190");
    await tester.enterText(find.byType(TextField).at(2), "4");
    await tester.enterText(find.byType(TextField).at(3), "28");
    await tester.enterText(find.byType(TextField).at(4), "7");
    await tester.pump();
    await _shot(tester, "nutrition-barcode-enter-manually-filled.png", const [
      "Add to Breakfast",
      "Granola bar",
      "190",
    ]);
  });
}

Widget _packagePreview(ValueChanged<String> onCode) {
  return ColoredBox(
    color: const Color(0xFF2A2A2C),
    child: Center(
      child: Container(
        width: 230,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F4EE),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "GRANOLA",
              style: TextStyle(color: Color(0xFF1C1C1E), fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 1.2),
            ),
            const SizedBox(height: 2),
            const Text(
              "Honey oat bar",
              style: TextStyle(color: Color(0xFF6B6B72), fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            const _BarcodeArt(),
          ],
        ),
      ),
    ),
  );
}

class _BarcodeArt extends StatelessWidget {
  const _BarcodeArt();

  @override
  Widget build(BuildContext context) {
    const widths = [2.0, 1.0, 3.0, 1.0, 2.0, 4.0, 1.0, 2.0, 1.0, 3.0, 2.0, 1.0, 4.0, 1.0, 2.0, 3.0, 1.0, 2.0];
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < widths.length; i++)
            Container(
              width: widths[i],
              height: 36,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              color: i.isEven ? const Color(0xFF111113) : Colors.white,
            ),
        ],
      ),
    );
  }
}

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
