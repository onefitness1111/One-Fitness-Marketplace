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
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/capture_mode_sheet.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";
import "package:shared_preferences/shared_preferences.dart";

const _phone = Size(375, 667);

Future<void> _loadFonts() async {
  final base = "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final roboto = File("$base/Roboto-Regular.ttf");
  if (!roboto.existsSync()) {
    throw StateError("Roboto is not in $base");
  }
  final loader = FontLoader("Roboto");
  for (final name in ["Roboto-Regular.ttf", "Roboto-Medium.ttf", "Roboto-Bold.ttf"]) {
    final bytes = await File("$base/$name").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
  final icons = File("$base/MaterialIcons-Regular.otf");
  if (!icons.existsSync()) throw StateError("Material Icons font is missing");
  final iconLoader = FontLoader("MaterialIcons");
  iconLoader.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(await icons.readAsBytes()))));
  await iconLoader.load();
}

void _seenTips() {
  SharedPreferences.setMockInitialValues({
    for (final key in ["your-meals", "search", "take-a-pic", "restaurant", "quick-add"])
      "food_tab_tip:demo-alex:$key": true,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("Take a pic opens Photo and Scan barcode, and Photo keeps the plate flow", (tester) async {
    _seenTips();
    var snaps = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (ctx) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async {
                      snaps += 1;
                      return null;
                    },
                    onRestaurant: () async => null,
                    barcodeCamera: (_) => const ColoredBox(color: Color(0xFF000000)),
                  ),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();

    expect(find.text("Photo"), findsOneWidget);
    expect(find.text("Scan barcode"), findsOneWidget);
    expect(find.byType(CaptureModeSheet), findsOneWidget);
    expect(snaps, 0);

    await tester.tap(find.byKey(const Key("capture-mode-photo")));
    await tester.pumpAndSettle();
    expect(snaps, 1);
    expect(find.byType(CaptureModeSheet), findsNothing);
  });

  testWidgets("Scan barcode does not start the plate photo", (tester) async {
    _seenTips();
    var snaps = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (ctx) => AddFoodSheet(
                    mealLabel: "Breakfast",
                    mealSlot: "breakfast",
                    recents: const [],
                    savedMeals: const [],
                    onSnap: () async {
                      snaps += 1;
                      return null;
                    },
                    onRestaurant: () async => null,
                    barcodeCamera: (_) => const ColoredBox(color: Color(0xFF000000)),
                  ),
                );
              },
              child: const Text("Open"),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, "Take a pic"));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("capture-mode-barcode")));
    await _until(tester, find.text("Hold the barcode inside the frame."));

    expect(snaps, 0);
    expect(find.text("Hold the barcode inside the frame."), findsOneWidget);
    expect(find.text("Type it in instead"), findsOneWidget);
  });

  testWidgets("logging screen circles Take a pic, then shows the chooser", (tester) async {
    _seenTips();
    await tester.binding.setSurfaceSize(_phone);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
        ),
        home: const Scaffold(
          backgroundColor: Color(0xFF000000),
          body: Align(
            alignment: Alignment.topCenter,
            child: _Phone(),
          ),
        ),
      ),
    ));
    await tester.pump();

    await tester.tap(find.widgetWithText(ChoiceChip, "Take a pic"));
    await tester.pump();

    final button = find.widgetWithText(OutlinedButton, "Take a pic");
    expect(button.evaluate().length, 1);
    final origin = tester.getTopLeft(find.byKey(const Key("shot")));
    tester.state<_PhoneState>(find.byType(_Phone)).ring(tester.getRect(button).shift(-origin));
    await tester.pump();
    final currentPath = await _capture(tester, "nutrition-take-photo-option.png");
    _expectFile(tester, currentPath, const ["Take a pic", "Add to Breakfast", "Log food"]);

    tester.state<_PhoneState>(find.byType(_Phone)).showChooser();
    await tester.pump();
    expect(find.text("Photo").evaluate().length, 1);
    expect(find.text("Scan barcode").evaluate().length, 1);
    final chooserPath = await _capture(tester, "nutrition-photo-barcode-chooser.png");
    _expectFile(tester, chooserPath, const ["Photo", "Scan barcode", "Take a photo"]);
  });
}

Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail("Timed out waiting for $finder");
}

class _Phone extends StatefulWidget {
  const _Phone();

  @override
  State<_Phone> createState() => _PhoneState();
}

class _PhoneState extends State<_Phone> {
  bool _chooser = false;
  Rect? _ring;

  void showChooser() => setState(() => _chooser = true);

  void ring(Rect rect) => setState(() => _ring = rect);

  @override
  Widget build(BuildContext context) {
    final ring = _ring;
    return RepaintBoundary(
      key: const Key("shot"),
      child: SizedBox(
        width: 375,
        height: 667,
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            children: [
              const _LogHeader(),
              const Align(
                alignment: Alignment.bottomCenter,
                child: AddFoodSheet(
                  mealLabel: "Breakfast",
                  mealSlot: "breakfast",
                  recents: [],
                  savedMeals: [],
                  onSnap: _noSnap,
                  onRestaurant: _noSnap,
                ),
              ),
              if (ring != null)
                Positioned(
                  left: ring.center.dx - ring.longestSide / 2 - 12,
                  top: ring.center.dy - ring.longestSide / 2 - 12,
                  width: ring.longestSide + 24,
                  height: ring.longestSide + 24,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFE0B84C), width: 4),
                      ),
                    ),
                  ),
                ),
              if (_chooser) ...[
                const ModalBarrier(color: Color(0x8A000000)),
                const Align(
                  alignment: Alignment.bottomCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                    child: CaptureModeSheet(),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<FoodLogItem?> _noSnap() async => null;

/// The top of Log food, the strip that stays visible above the add sheet.
class _LogHeader extends StatelessWidget {
  const _LogHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Text(
              "Today",
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColors.card,
              border: Border.all(color: AppColors.line),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                for (final label in ["Log food", "Meals", "Grocery list"])
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: label == "Log food" ? AppColors.gold : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: label == "Log food" ? AppColors.onGold : AppColors.mute,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            "Breakfast",
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.txt),
          ),
          const SizedBox(height: 2),
          Text("Nothing logged", style: TextStyle(fontSize: 13, color: AppColors.mute)),
        ],
      ),
    );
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

void _expectFile(WidgetTester tester, String path, List<String> labels) {
  final bytes = File(path).readAsBytesSync();
  final image = im.decodePng(bytes);
  expect(image, isNotNull);
  expect(image!.width, 375);
  expect(image.height, 667);
  expect(bytes.length, greaterThan(5000));
  final origin = tester.getTopLeft(find.byKey(const Key("shot")));
  for (final label in labels) {
    _expectGlyphs(image, tester.getRect(find.text(label).last).shift(-origin));
  }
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
