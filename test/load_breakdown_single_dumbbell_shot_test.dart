import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/load_breakdown.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/features/client/plans/load_breakdown_sheet.dart";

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
  final lucide = FontLoader("packages/lucide_flutter/LucideIcons");
  lucide.addFont(rootBundle.load("packages/lucide_flutter/assets/lucide.ttf"));
  await lucide.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() {
    AppColors.apply(AppPalette.dark);
    WeightLoggingStore.instance.debugReset();
  });

  testWidgets("single-dumbbell sheet screenshot for Coach Chris", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final theme = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final themed = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: "Roboto"),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: "Roboto"),
    );
    final breakdown = loadBreakdownFor(
      kind: LoadKind.singleDumbbell,
      totalLbs: 35,
      prefs: const WeightLoggingPrefs(),
    )!;

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: themed,
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: Align(
            alignment: Alignment.bottomCenter,
            child: RepaintBoundary(
              key: const Key("shot"),
              child: ColoredBox(
                color: AppColors.card,
                child: LoadBreakdownSheet(
                  kind: LoadKind.singleDumbbell,
                  totalLbs: 35,
                  breakdown: breakdown,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text("Dumbbell"), findsOneWidget);
    expect(find.text("One dumbbell · 35 lb"), findsOneWidget);
    expect(find.text("Exact dumbbell"), findsOneWidget);
    expect(find.byKey(const Key("single-dumbbell-diagram")), findsOneWidget);
    expect(find.text("Left"), findsNothing);
    expect(find.text("Right"), findsNothing);

    final dir = Directory("/opt/cursor/artifacts");
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final path = "${dir.path}/single_dumbbell_35lb.png";
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
    await tester.runAsync(() async {
      final rendered = await boundary.toImage(pixelRatio: 3);
      final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
      rendered.dispose();
      await File(path).writeAsBytes(data!.buffer.asUint8List());
    });
    expect(File(path).existsSync(), isTrue);
    expect(File(path).lengthSync(), greaterThan(4000));
  });
}
