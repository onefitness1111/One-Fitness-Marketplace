import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/nutrition_plan.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/nutrition_tab.dart";
import "package:onefitness/features/client/plans/workout_tab.dart";
import "package:onefitness/features/trainer/programs/nutrition_builder_screen.dart";
import "package:onefitness/features/trainer/programs/program_builder_screen.dart";

void main() {
  setUp(() async {
    AppColors.apply(AppPalette.dark);
    await _loadFont();
  });

  testWidgets("coach and client tips, with sample text", (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const day = ProgramDay(id: "d1", title: "Push");

    await tester.pumpWidget(_frame(
      ProviderScope(
        overrides: [
          trainerClientRecordsProvider.overrideWith(() => _Records({
            "alex": const ClientRecord(
              id: "alex",
              programDays: [day],
              savedPrograms: [
                SavedProgram(
                  id: "p1",
                  name: "Push / Pull",
                  status: "active",
                  programDays: [day],
                  tips: "Rest the full time between sets. Stop a set if the last reps get sloppy.",
                ),
              ],
            ),
          })),
        ],
        child: const ProgramBuilderScreen(clientId: "alex"),
      ),
    ));
    await tester.pump();
    expect(find.text("TIPS FOR CLIENT"), findsOneWidget);
    expect(find.text("Tips, tricks and hints your client will see."), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/coach-workout-tips.png");

    await tester.pumpWidget(_frame(const NutritionBuilderScreen(
      existing: NutritionPlan(
        guidelines: "Only the coach sees this. Supplements stay in this box.",
        tips: "Drink a glass of water with every meal.",
      ),
    )));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key("tips-for-client")));
    await tester.pump();
    expect(find.text("TIPS FOR CLIENT"), findsOneWidget);
    expect(find.text("Drink a glass of water with every meal."), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/coach-nutrition-tips.png");

    await tester.pumpWidget(_frame(const WorkoutTab()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Tips"), findsOneWidget);
    expect(find.textContaining("Rest the full time"), findsOneWidget);
    await _save(tester, "/opt/cursor/artifacts/client-workout-tips.png");

    await tester.pumpWidget(_frame(const NutritionTab()));
    await tester.pump();
    expect(find.text("Tips"), findsOneWidget);
    expect(find.textContaining("Drink a glass of water"), findsOneWidget);
    expect(find.textContaining("TRAINING DAYS"), findsNothing);
    await _save(tester, "/opt/cursor/artifacts/client-nutrition-tips.png");
  });
}

Widget _frame(Widget body) {
  final base = AppTheme.current;
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: "Inter"),
        primaryTextTheme: base.primaryTextTheme.apply(fontFamily: "Inter"),
      ),
      builder: (context, child) => RepaintBoundary(
        key: const Key("shot"),
        child: DefaultTextStyle.merge(
          style: const TextStyle(fontFamily: "Inter", decoration: TextDecoration.none),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: Scaffold(backgroundColor: AppColors.bg, body: body),
    ),
  );
}

class _Records extends TrainerClientRecordsNotifier {
  _Records(this.data);
  final Map<String, ClientRecord> data;
  @override
  Map<String, ClientRecord> build() => data;
}

Future<void> _loadFont() async {
  const files = [
    "/usr/share/fonts/truetype/macos/Inter-Regular.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Medium.ttf",
    "/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf",
    "/usr/share/fonts/truetype/macos/Inter-Bold.ttf",
  ];
  final inter = FontLoader("Inter");
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    any = true;
    inter.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(file.readAsBytesSync()))));
  }
  if (any) await inter.load();
  final lucide = File("/home/ubuntu/.pub-cache/hosted/pub.dev/lucide_flutter-1.25.0/assets/lucide.ttf");
  if (lucide.existsSync()) {
    final icons = FontLoader("LucideIcons");
    icons.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(lucide.readAsBytesSync()))));
    await icons.load();
  }
}

Future<void> _save(WidgetTester tester, String path) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key("shot")));
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  if (image == null) return;
  final bytes = await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.png));
  if (bytes == null) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}
