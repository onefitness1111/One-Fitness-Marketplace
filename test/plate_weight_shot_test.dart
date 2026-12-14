import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as img;
import "package:onefitness/core/nutrition/open_food_facts.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/features/client/plans/barcode_scan_screen.dart";
import "package:onefitness/features/client/plans/plate_photo_sheet.dart";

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

Uint8List _plate() {
  final photo = img.Image(width: 480, height: 300);
  for (final pixel in photo) {
    final dx = pixel.x - 240;
    final dy = pixel.y - 155;
    final onPlate = dx * dx + dy * dy < 125 * 125;
    if (!onPlate) {
      pixel.setRgb(10, 10, 11);
    } else if ((pixel.x - 185) * (pixel.x - 185) + (pixel.y - 145) * (pixel.y - 145) < 48 * 48) {
      pixel.setRgb(168, 112, 68);
    } else if ((pixel.x - 300) * (pixel.x - 300) + (pixel.y - 160) * (pixel.y - 160) < 42 * 42) {
      pixel.setRgb(222, 206, 156);
    } else if (pixel.x > 200 && pixel.x < 340 && pixel.y > 95 && pixel.y < 135) {
      pixel.setRgb(64, 118, 72);
    } else {
      pixel.setRgb(236, 232, 224);
    }
  }
  return Uint8List.fromList(img.encodePng(photo));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("photo weight and barcode tip at phone size", (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final themed = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
    );

    final plate = _plate();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: themed,
      home: Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: RepaintBoundary(
          key: const Key("shot"),
          child: SizedBox(
            width: 375,
            height: 780,
            child: PlatePhotoSheet(bytes: plate),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.runAsync(() => precacheImage(MemoryImage(plate), tester.element(find.byType(PlatePhotoSheet))));
    await tester.pumpAndSettle();
    await _shot(tester, "plate-note-empty.png", const [
      "(OPTIONAL) ANYTHING WE CAN'T SEE? / ANYTHING WE SHOULD KNOW?",
      "e.g. 6 oz chicken, 2 tbsp ranch, rice under the chicken",
      "(OPTIONAL) TOTAL WEIGHT",
      "Use the total on the container sticker.",
      "Estimate plate",
    ], height: 780);

    await tester.enterText(
      find.byKey(const Key("plate-note")),
      "6 oz chicken, 2 tbsp ranch, rice under the chicken",
    );
    await tester.pumpAndSettle();
    final noteField = tester.widget<TextField>(find.descendant(
      of: find.byKey(const Key("plate-note")),
      matching: find.byType(TextField),
    ));
    expect(noteField.controller!.text, "6 oz chicken, 2 tbsp ranch, rice under the chicken");
    await _shot(tester, "plate-note-filled.png", const [
      "(OPTIONAL) ANYTHING WE CAN'T SEE? / ANYTHING WE SHOULD KNOW?",
      "6 oz chicken, 2 tbsp ranch, rice under the chicken",
      "(OPTIONAL) TOTAL WEIGHT",
      "Estimate plate",
    ], height: 780);

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: themed,
      home: Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: RepaintBoundary(
          key: const Key("shot"),
          child: SizedBox(
            width: 375,
            height: 667,
            child: BarcodeScanScreen(
              mealLabel: "Lunch",
              lookup: _missing,
              initial: const BarcodeMissing(),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await _shot(tester, "barcode-not-found-tip.png", const [
      "No food came up for that barcode.",
      "Hot bar or deli label? Snap a photo of your plate instead. Make sure all foods are visible, best if separated.",
      "Take a photo instead",
      "Enter manually",
    ]);
  });
}

Future<BarcodeLookup> _missing(String code) async => const BarcodeMissing();

Future<void> _shot(WidgetTester tester, String name, List<String> labels, {int height = 667}) async {
  final path = await _capture(tester, name);
  final bytes = File(path).readAsBytesSync();
  final image = img.decodePng(bytes);
  expect(image, isNotNull);
  expect(image!.width, 375);
  expect(image.height, height);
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

void _expectGlyphs(img.Image image, Rect rect) {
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
