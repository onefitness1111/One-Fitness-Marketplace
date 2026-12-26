import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/shared/live_log_widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset(
      const WeightLoggingPrefs(unit: WeightUnit.kg, dumbbell: DumbbellLogMode.perDumbbell),
    );
    await _loadFont();
  });

  testWidgets("sample logging, rest, and sync shots in dark and light", (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    for (final dark in [true, false]) {
      AppColors.apply(dark ? AppPalette.dark : AppPalette.light);
      final suffix = dark ? "dark" : "light";

      await tester.pumpWidget(_frame(
        dark: dark,
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("SAMPLE DATA — Alex · Dumbbell bench", style: TextStyle(fontWeight: FontWeight.w800)),
              SizedBox(height: 12),
              ExerciseSetGrid(
                exercise: ExercisePrescription(
                  id: "db",
                  name: "Dumbbell bench press",
                  sets: 3,
                  reps: 8,
                  rest: "90s",
                  laterality: "bilateral",
                ),
                client: ClientRecord(id: "alex"),
                sessionData: {},
                onSetChange: _noop,
                dayId: "push",
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await _save(tester, "/opt/cursor/artifacts/weight-input-labels-$suffix.png");

      await tester.pumpWidget(_frame(
        dark: dark,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              const Text("SAMPLE DATA — rest countdown", style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Container(
                key: const Key("rest-countdown-banner"),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: AppColors.card,
                  border: Border.all(color: AppColors.statusYellow.withValues(alpha: 0.45)),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text("Rest 1:30", style: TextStyle(color: AppColors.statusYellow, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 12),
              const LiveSyncBanner(otherParty: "your coach"),
              const WorkoutSaveStatusLine(saving: false, saved: false, failed: true),
            ],
          ),
        ),
      ));
      await tester.pump();
      await _save(tester, "/opt/cursor/artifacts/rest-and-sync-$suffix.png");
      await tester.pumpWidget(const SizedBox.shrink());
    }

    AppColors.apply(AppPalette.dark);
    await tester.pumpWidget(_frame(
      dark: true,
      child: const Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("SAMPLE DATA — intake-only generation", style: TextStyle(fontWeight: FontWeight.w800)),
            SizedBox(height: 8),
            Text("Personalized Training Intake: complete"),
            Text("Physical Assessment: not completed (optional)"),
            SizedBox(height: 8),
            Text("Draft stays hidden until a coach or the owner approves it."),
          ],
        ),
      ),
    ));
    await tester.pump();
    await _save(tester, "/opt/cursor/artifacts/ai-generation-intake-only.png");
  });
}

void _noop(String exercise, int setNum, String field, Object? value) {}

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
}

Widget _frame({required bool dark, required Widget child}) {
  return ProviderScope(
    child: MaterialApp(
      theme: AppTheme.current.copyWith(
        textTheme: AppTheme.current.textTheme.apply(fontFamily: "Inter"),
      ),
      home: RepaintBoundary(
        key: const Key("shot"),
        child: Scaffold(
          backgroundColor: AppColors.bg,
          body: child,
        ),
      ),
    ),
  );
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
