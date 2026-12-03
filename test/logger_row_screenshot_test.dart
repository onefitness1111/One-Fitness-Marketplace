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
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";

/// iPhone 14 logical size. Screenshots are the one-at-a-time logger row.
const _phone = Size(390, 844);

const _quad = "Quad volume with low spinal load after the deadlifts.";

Future<void> _loadInter() async {
  final loader = FontLoader("Inter");
  for (final name in [
    "Inter-Regular.ttf",
    "Inter-Italic.ttf",
    "Inter-Medium.ttf",
    "Inter-SemiBold.ttf",
    "Inter-Bold.ttf",
  ]) {
    final bytes = await File("/usr/share/fonts/truetype/macos/$name").readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

void main() {
  testWidgets("logger row before and after, dark theme, iPhone size", (tester) async {
    final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
    if (inter.existsSync()) await tester.runAsync(_loadInter);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = inter.existsSync()
        ? base.copyWith(textTheme: base.textTheme.apply(fontFamily: "Inter"))
        : base;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final exercise = ExercisePrescription(
      id: "ygyxr2qz",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      sets: 3,
      reps: 12,
      time: "",
      distance: "",
      rest: "90s",
      notes: _quad,
    );
    final client = ClientRecord(
      id: "c",
      savedPrograms: [
        SavedProgram(
          id: "old",
          name: "Back & Legs",
          programDays: [
            ProgramDay(
              id: "old-c",
              title: "Full Body C — Back & Legs Emphasis",
              exercises: const [
                ExercisePrescription(
                  id: "leg",
                  name: "Low-foot leg press",
                  exerciseId: "ex-low-foot-leg-press",
                  group: "Quads",
                  notes: _quad,
                ),
              ],
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(_phoneApp(theme, _BeforeRow(exercise: exercise)));
    await tester.pump();
    if (Directory("/opt/cursor/artifacts").existsSync()) {
      await _save(tester, "/opt/cursor/artifacts/logger-row-before.png");
    }

    await tester.pumpWidget(_phoneApp(
      theme,
      ExerciseSetGrid(
        exercise: exercise,
        client: client,
        sessionData: const {},
        onSetChange: (_, _, _, _) {},
        dayId: "c",
      ),
    ));
    await tester.pump();
    if (Directory("/opt/cursor/artifacts").existsSync()) {
      await _save(tester, "/opt/cursor/artifacts/logger-row-after.png");
    }

    expect(find.text("EZ-bar curl"), findsOneWidget);
    expect(find.text("Rest: 90s"), findsOneWidget);
    expect(find.textContaining("Time:"), findsNothing);
    expect(find.textContaining("Quad volume"), findsNothing);
  });

  testWidgets("stale line and the new line after a swap", (tester) async {
    final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
    if (inter.existsSync()) await tester.runAsync(_loadInter);
    final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final theme = inter.existsSync()
        ? base.copyWith(textTheme: base.textTheme.apply(fontFamily: "Inter"))
        : base;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const stale = ExercisePrescription(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      sets: 3,
      reps: 12,
      rest: "90s",
      time: "",
      distance: "",
      rationale: _quad,
      rationaleExerciseId: "ex-ez-bar-curl",
      rationaleExerciseName: "EZ-bar curl",
    );
    await tester.pumpWidget(_phoneApp(theme, _grid(stale)));
    await tester.pump();
    if (Directory("/opt/cursor/artifacts").existsSync()) {
      await _save(tester, "/opt/cursor/artifacts/logger-rationale-before.png");
    }

    final fresh = stale.copyWith(
      setRationale: true,
      rationale: "EZ-bar curl adds biceps work while the back is fresh.",
      rationaleExerciseId: "ex-ez-bar-curl",
      rationaleExerciseName: "EZ-bar curl",
    );
    await tester.pumpWidget(_phoneApp(theme, _grid(fresh)));
    await tester.pump();
    if (Directory("/opt/cursor/artifacts").existsSync()) {
      await _save(tester, "/opt/cursor/artifacts/logger-rationale-after.png");
    }

    expect(find.text("EZ-bar curl"), findsOneWidget);
    expect(find.textContaining("biceps work"), findsOneWidget);
    expect(find.textContaining("Quad volume"), findsNothing);
    expect(find.text("Rest: 90s"), findsOneWidget);
  });
}

Widget _grid(ExercisePrescription exercise) {
  return ExerciseSetGrid(
    exercise: exercise,
    client: const ClientRecord(id: "c"),
    sessionData: const {},
    onSetChange: (_, _, _, _) {},
    dayId: "c",
  );
}

Widget _phoneApp(ThemeData theme, Widget row) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: RepaintBoundary(
          key: const ValueKey("shot"),
          child: SizedBox(
            width: _phone.width,
            height: _phone.height,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 54, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "EXERCISE 5 OF 8",
                    style: TextStyle(
                      fontSize: 10,
                      color: AppColors.mute,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w700,
                      fontFamily: "Inter",
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: List.generate(8, (i) {
                      return Expanded(
                        child: Container(
                          height: 3,
                          margin: EdgeInsets.only(right: i == 7 ? 0 : 3),
                          decoration: BoxDecoration(
                            color: i <= 4 ? AppColors.gold : AppColors.line,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  row,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The detail row as it rendered before this fix: empty Time and Distance
/// labels, and the previous movement's sentence still under the new name.
class _BeforeRow extends StatelessWidget {
  const _BeforeRow({required this.exercise});

  final ExercisePrescription exercise;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          exercise.name,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, fontFamily: "Inter"),
        ),
        if (exercise.weight != null || exercise.time != null || exercise.distance != null || exercise.rest != null)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (exercise.time != null)
                  Text(
                    "Time: ${exercise.time}",
                    style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600, fontFamily: "Inter"),
                  ),
                if (exercise.distance != null)
                  Text(
                    "Distance: ${exercise.distance}",
                    style: TextStyle(fontSize: 12, color: AppColors.gold, fontWeight: FontWeight.w600, fontFamily: "Inter"),
                  ),
                if (exercise.rest != null)
                  Text(
                    "Rest: ${exercise.rest}",
                    style: TextStyle(fontSize: 12, color: AppColors.mute, fontWeight: FontWeight.w600, fontFamily: "Inter"),
                  ),
              ],
            ),
          ),
        if (exercise.notes != null && exercise.notes!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              exercise.notes!,
              style: TextStyle(fontSize: 12, color: AppColors.mute, fontStyle: FontStyle.italic, fontFamily: "Inter", height: 1.35),
            ),
          ),
      ],
    );
  }
}

Future<void> _save(WidgetTester tester, String path) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey("shot")));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(bytes!.buffer.asUint8List());
  });
}
