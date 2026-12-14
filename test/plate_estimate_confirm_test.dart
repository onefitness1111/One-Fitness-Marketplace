import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image/image.dart" as im;
import "package:onefitness/core/nutrition/plate_weight.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/core/widgets/app_buttons.dart";
import "package:onefitness/data/models/food_log.dart";
import "package:onefitness/features/client/plans/food_log_section.dart";

/// Photo logging and the hot-bar photo path both open this sheet.
const _salad = SettledPlateEstimate(
  name: "Mixed green salad with dressing",
  calories: 110,
  protein: 3,
  carbs: 6,
  fats: 8,
);

Future<void> _loadFonts() async {
  final base = "${Platform.environment["HOME"]}/flutter/bin/cache/artifacts/material_fonts";
  final loader = FontLoader("Roboto");
  for (final name in ["Roboto-Regular.ttf", "Roboto-Medium.ttf", "Roboto-Bold.ttf"]) {
    final bytes = await File("$base/$name").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets("a filled estimate still names food, calories, and macros", (tester) async {
    final logged = await _open(tester, _salad, const Size(390, 844));

    expect(find.text("ESTIMATE"), findsOneWidget);
    expect(find.text("Check the numbers and change anything that looks off, then log it."), findsOneWidget);
    for (final label in ["Food", "Calories", "Protein (g)", "Carbs (g)", "Fat (g)"]) {
      expect(find.text(label), findsOneWidget, reason: label);
      final labelBox = tester.getRect(find.text(label));
      final fieldBox = tester.getRect(_field(label));
      expect(labelBox.bottom, lessThanOrEqualTo(fieldBox.top), reason: "$label sits above its box");
      expect(fieldBox.top - labelBox.bottom, lessThan(8), reason: "$label stays close to its box");
      expect(labelBox.height, lessThan(16), reason: "$label stays on one line");
    }

    expect(_text(tester, "estimate-food"), "Mixed green salad with dressing");
    expect(_text(tester, "estimate-calories"), "110");
    expect(_text(tester, "estimate-protein"), "3");
    expect(_text(tester, "estimate-carbs"), "6");
    expect(_text(tester, "estimate-fat"), "8");
    expect(tester.getTopLeft(_field("Protein (g)")).dx, lessThan(tester.getTopLeft(_field("Carbs (g)")).dx));
    expect(tester.getTopLeft(_field("Carbs (g)")).dx, lessThan(tester.getTopLeft(_field("Fat (g)")).dx));

    expect(_hint(tester, "estimate-food"), "What you ate");
    expect(_hint(tester, "estimate-calories"), "kcal");
    expect(_hint(tester, "estimate-protein"), "grams");
    expect(_hint(tester, "estimate-carbs"), "grams");
    expect(_hint(tester, "estimate-fat"), "grams");
    expect(_shownHints(tester, "grams"), 0);
    expect(_shownHints(tester, "What you ate"), 0);
    expect(_shownHints(tester, "kcal"), 0);
    _expectClientWording(tester);

    await _shot(tester, "estimate-sheet-labeled.png");

    await tester.enterText(_field("Food"), "");
    await tester.enterText(_field("Calories"), "");
    await tester.enterText(_field("Protein (g)"), "");
    await tester.enterText(_field("Carbs (g)"), "");
    await tester.enterText(_field("Fat (g)"), "");
    await tester.pumpAndSettle();
    expect(_shownHints(tester, "What you ate"), 1);
    expect(_shownHints(tester, "kcal"), 1);
    expect(_shownHints(tester, "grams"), 3);

    await tester.enterText(_field("Food"), "Mixed green salad with dressing");
    await tester.enterText(_field("Calories"), "110");
    await tester.enterText(_field("Protein (g)"), "3");
    await tester.enterText(_field("Carbs (g)"), "6");
    await tester.enterText(_field("Fat (g)"), "9.5");
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Log this estimate")).onPressed!.call();
    await tester.pumpAndSettle();

    final item = logged.item!;
    expect(item.name, "Mixed green salad with dressing");
    expect(item.calories, 110);
    expect(item.protein, 3);
    expect(item.carbs, 6);
    expect(item.fats, 9.5);
    expect(item.qty, 1);
    expect(item.unit, "plate");
    expect(item.id, startsWith("snap-"));
  });

  testWidgets("labels stay on one row on a narrow phone with large text", (tester) async {
    await _open(
      tester,
      const SettledPlateEstimate(
        name: "Chicken rice bowl",
        calories: 640,
        protein: 42,
        carbs: 70,
        fats: 18,
        foods: [
          PlateFoodPortion(name: "Chicken", grams: 150, calories: 250, protein: 40, carbs: 0, fats: 8),
          PlateFoodPortion(name: "Rice", grams: 200, calories: 260, protein: 5, carbs: 58, fats: 1),
        ],
        matchedToWeight: true,
      ),
      const Size(320, 780),
      weightLabel: "8 oz",
      textScaler: const TextScaler.linear(1.4),
    );

    expect(find.text("Total weight 8 oz"), findsOneWidget);
    expect(find.textContaining("Matched to the weight you entered"), findsOneWidget);
    final protein = tester.getRect(find.text("Protein (g)"));
    final carbs = tester.getRect(find.text("Carbs (g)"));
    final fat = tester.getRect(find.text("Fat (g)"));
    expect((protein.top - carbs.top).abs(), lessThan(2));
    expect((carbs.top - fat.top).abs(), lessThan(2));
    expect(protein.width, lessThan(100));
    expect(fat.right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    _expectClientWording(tester);
  });

  testWidgets("an empty name or calories does not log", (tester) async {
    final logged = await _open(tester, _salad, const Size(390, 700));
    await tester.enterText(_field("Food"), "   ");
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Log this estimate")).onPressed!.call();
    await tester.pump();
    expect(logged.item, isNull);
    expect(find.text("Log this estimate"), findsOneWidget);

    await tester.enterText(_field("Food"), "Salad");
    await tester.enterText(_field("Calories"), "nope");
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Log this estimate")).onPressed!.call();
    await tester.pump();
    expect(logged.item, isNull);
  });

  testWidgets("a plate with more than one food keeps each food on the log", (tester) async {
    final logged = await _open(
      tester,
      const SettledPlateEstimate(
        name: "Chicken rice bowl",
        calories: 510,
        protein: 45,
        carbs: 58,
        fats: 9,
        foods: [
          PlateFoodPortion(name: "Chicken", grams: 150, calories: 250, protein: 40, carbs: 0, fats: 8),
          PlateFoodPortion(name: "Rice", grams: 200, calories: 260, protein: 5, carbs: 58, fats: 1),
        ],
      ),
      const Size(390, 844),
      weightLabel: "12 oz",
    );
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Log this estimate")).onPressed!.call();
    await tester.pumpAndSettle();
    final item = logged.item!;
    expect(item.unit, "plate");
    expect(item.lines.map((line) => line.name), ["Chicken", "Rice"]);
    expect(item.lines.first.unit, "oz");
    expect(item.lines.first.qty, greaterThan(0));
    expect(item.note, isEmpty);
    expect(item.toJson().containsKey("note"), isFalse);
  });

  testWidgets("the note typed with the photo is saved on the logged plate", (tester) async {
    final logged = await _open(
      tester,
      _salad,
      const Size(390, 700),
      note: "  2 tbsp ranch, rice under the chicken  ",
    );
    tester.widget<BtnGold>(find.widgetWithText(BtnGold, "Log this estimate")).onPressed!.call();
    await tester.pumpAndSettle();
    expect(logged.item!.note, "2 tbsp ranch, rice under the chicken");
    expect(logged.item!.toJson()["note"], "2 tbsp ranch, rice under the chicken");
    expect(logged.item!.unit, "plate");
  });
}

Finder _field(String label) {
  const keys = {
    "Food": "estimate-food",
    "Calories": "estimate-calories",
    "Protein (g)": "estimate-protein",
    "Carbs (g)": "estimate-carbs",
    "Fat (g)": "estimate-fat",
  };
  return find.descendant(of: find.byKey(Key(keys[label]!)), matching: find.byType(TextField));
}

String _text(WidgetTester tester, String key) {
  final field = find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));
  return tester.widget<TextField>(field).controller!.text;
}

String _hint(WidgetTester tester, String key) {
  final field = find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));
  return tester.widget<TextField>(field).decoration?.hintText ?? "";
}

/// Hints stay in the tree so the box does not jump, hidden while it has a value.
int _shownHints(WidgetTester tester, String hint) {
  var shown = 0;
  for (final element in find.text(hint).evaluate()) {
    var opacity = 1.0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is AnimatedOpacity) opacity = widget.opacity;
      return true;
    });
    if (opacity > 0) shown += 1;
  }
  return shown;
}

void _expectClientWording(WidgetTester tester) {
  final lines = tester.widgetList<Text>(find.byType(Text)).map((text) {
    return text.data ?? text.textSpan?.toPlainText() ?? "";
  });
  for (final line in lines) {
    expect(mentionsAi(line), isFalse, reason: line);
    final lower = line.toLowerCase();
    expect(lower.contains("generat"), isFalse, reason: line);
    expect(lower.contains("automatic"), isFalse, reason: line);
  }
}

class _Logged {
  FoodLogItem? item;
}

Future<_Logged> _open(
  WidgetTester tester,
  SettledPlateEstimate plate,
  Size size, {
  String? weightLabel,
  String? note,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  await tester.binding.setSurfaceSize(size);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final logged = _Logged();
  final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  await tester.pumpWidget(MediaQuery(
    data: MediaQueryData(size: size, textScaler: textScaler),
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
            onPressed: () async {
              logged.item = await showModalBottomSheet<FoodLogItem>(
                context: context,
                isScrollControlled: true,
                backgroundColor: AppColors.card,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                builder: (ctx) => Padding(
                  padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
                  child: RepaintBoundary(
                    key: const Key("estimate-shot"),
                    child: PlateEstimateConfirm(plate: plate, weightLabel: weightLabel, note: note),
                  ),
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
  return logged;
}

Future<void> _shot(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("estimate-shot")));
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final path = "${dir.path}/$name";
  await tester.runAsync(() async {
    final rendered = await boundary.toImage(pixelRatio: 2);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    rendered.dispose();
    final bytes = data!.buffer.asUint8List();
    await File(path).writeAsBytes(bytes);
    final image = im.decodePng(bytes);
    expect(image, isNotNull);
    expect(image!.width, greaterThan(600));
    expect(bytes.length, greaterThan(8000));
  });
}
