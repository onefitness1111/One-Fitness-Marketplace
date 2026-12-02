import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/trainer/exercises/exercises_screen.dart";

void main() {
  setUp(() => AppColors.apply(AppPalette.dark));

  testWidgets("the exercise library switches to boxing drills and edits a custom one like a gym exercise", (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final catalog = [
      const ExerciseDef(id: "squat", name: "Back Squat", movementPattern: "Squat", primaryMuscle: "Quads"),
      const ExerciseDef(id: "bench", name: "Bench Press", movementPattern: "Push", primaryMuscle: "Chest"),
      const ExerciseDef(
        id: "boxing-custom-uppercuts",
        name: "Uppercuts",
        movementPattern: "Conditioning",
        primaryMuscle: "Boxing",
        library: "boxing",
        description: "Up the middle, then back to the guard.",
      ),
    ];

    await tester.pumpWidget(ProviderScope(
      overrides: [
        exerciseCatalogProvider.overrideWith(() => _Catalog(catalog)),
        exerciseCatalogStatusProvider.overrideWith(() => _Ready()),
      ],
      child: MaterialApp(theme: AppTheme.current, home: const Scaffold(body: ExercisesScreen())),
    ));
    await tester.pump();

    expect(find.text("Gym exercises"), findsOneWidget);
    expect(find.text("Boxing drills"), findsOneWidget);
    expect(find.text("Back Squat"), findsOneWidget);
    expect(find.text("Uppercuts"), findsNothing);
    expect(find.text("New exercise"), findsOneWidget);

    await tester.tap(find.text("Boxing drills"));
    await tester.pump();
    expect(find.text("Back Squat"), findsNothing);
    expect(find.text("Bench Press"), findsNothing);
    expect(find.text("Power Punches"), findsOneWidget);
    expect(find.text("Uppercuts"), findsOneWidget);
    expect(find.text("Create boxing drill"), findsOneWidget);
    expect(find.text("Up the middle, then back to the guard."), findsOneWidget);
    await _saveShot(tester, "exercise-library-boxing");

    await tester.ensureVisible(find.text("Uppercuts"));
    await tester.pump();
    await tester.tap(find.text("Uppercuts"));
    await tester.pumpAndSettle();
    expect(find.text("Edit boxing drill"), findsOneWidget);
    expect(find.text("Description"), findsOneWidget);
    expect(find.text("Setup"), findsOneWidget);
    expect(find.text("Delete exercise"), findsOneWidget);
    await _saveShot(tester, "exercise-library-edit-drill");
  });
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}

class _Ready extends ExerciseCatalogStatusNotifier {
  @override
  ExerciseCatalogStatus build() => ExerciseCatalogStatus.loaded;
}

Future<void> _saveShot(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File("${dir.path}/$name.png").writeAsBytesSync(data!.buffer.asUint8List());
}
