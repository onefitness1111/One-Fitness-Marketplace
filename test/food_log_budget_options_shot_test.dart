import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";

import "food_log_budget_mock.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("coach food log budget design options", (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(
      tester,
      const FoodLogBudgetPreview(option: FoodLogBudgetOption.mirror),
    );
    expect(find.text("Eaten 1,940 of 2,200 kcal"), findsOneWidget);
    expect(find.text("260 / 220g"), findsOneWidget);
    expect(find.text("73 / 73g"), findsOneWidget);
    expect(find.text("Greek yogurt"), findsOneWidget);
    expect(find.textContaining("73.33"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/option-a.png");

    await _pump(
      tester,
      const FoodLogBudgetPreview(option: FoodLogBudgetOption.rings),
    );
    expect(find.text("142 / 165 g"), findsOneWidget);
    expect(find.text("40 g over"), findsOneWidget);
    expect(find.text("on target"), findsOneWidget);
    expect(find.text("260 left"), findsOneWidget);
    expect(find.textContaining("73.33"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/option-b.png");

    await _pump(
      tester,
      const FoodLogBudgetPreview(option: FoodLogBudgetOption.status),
    );
    expect(find.text("1,940 of 2,200 kcal · 260 left"), findsOneWidget);
    expect(find.text("86% · 23 g left"), findsOneWidget);
    expect(find.text("118% · 40 g over"), findsOneWidget);
    expect(find.text("100% · on target"), findsOneWidget);
    expect(find.textContaining("73.33"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/option-c.png");

    await _pump(tester, const FoodLogOverCloseup());
    expect(find.textContaining("40 g over"), findsWidgets);
    expect(find.textContaining("73.33"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/over-budget-closeup.png");
  });
}

Future<void> _pump(WidgetTester tester, Widget page) async {
  final theme = AppTheme.current;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: "Inter"),
        primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Inter"),
      ),
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: RepaintBoundary(key: const Key("shot"), child: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _loadFonts() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final loader = FontLoader("Inter");
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(
      Future.value(
        ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync())),
      ),
    );
  }
  await loader.load();

  final icons = File(
    "${Platform.environment["HOME"]}/flutter/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/MaterialIcons-Regular.otf",
  );
  if (!icons.existsSync()) fail("Material Icons font is missing");
  final iconLoader = FontLoader("MaterialIcons");
  iconLoader.addFont(
    Future.value(
      ByteData.sublistView(Uint8List.fromList(icons.readAsBytesSync())),
    ),
  );
  await iconLoader.load();
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key("shot")),
  );
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 3));
  if (image == null) fail("Could not capture $path");
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  if (bytes == null) fail("Could not encode $path");
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
