import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
  });

  testWidgets(
    "unlogged Reps Cmpl. starts blank while Target reps and Last Wt stay visible",
    (tester) async {
      await _pumpGrid(tester);

      expect(find.text("Target reps"), findsOneWidget);
      expect(find.text("Reps Cmpl."), findsOneWidget);
      expect(find.text("8"), findsOneWidget);
      expect(find.text("90×8"), findsOneWidget);

      final reps = tester.widget<TextField>(find.byType(TextField).first);
      expect(reps.controller!.text, isEmpty);
      expect(reps.decoration?.hintText ?? "", isEmpty);
      expect(find.text("8"), findsOneWidget);
    },
  );

  testWidgets(
    "coach-led grid also leaves unlogged Reps Cmpl. blank",
    (tester) async {
      await _pumpGrid(tester, coachLed: true);

      final reps = tester.widget<TextField>(find.byType(TextField).first);
      expect(reps.controller!.text, isEmpty);
      expect(reps.decoration?.hintText ?? "", isEmpty);
      expect(find.text("8"), findsOneWidget);
      expect(find.text("90×8"), findsOneWidget);
    },
  );

  testWidgets(
    "focusing an empty dark Reps Cmpl. box uses a light cursor",
    (tester) async {
      await _pumpGrid(tester);

      final fieldFinder = find.byType(TextField).first;
      await tester.tap(fieldFinder);
      await tester.pump();

      final field = tester.widget<TextField>(fieldFinder);
      expect(field.showCursor, isTrue);
      expect(field.cursorColor, isNotNull);
      expect(field.cursorColor!.computeLuminance(), greaterThan(0.5));
      expect(_fillOf(tester, fieldFinder).computeLuminance(), lessThan(0.5));
    },
  );

  testWidgets(
    "typing target reps turns Reps Cmpl. white and switches the cursor to black",
    (tester) async {
      final sessionData = <String, SetDraft>{};
      await _pumpGrid(tester, sessionData: sessionData);

      final fieldFinder = find.byType(TextField).first;
      await tester.tap(fieldFinder);
      await tester.pump();
      await tester.enterText(fieldFinder, "8");
      await tester.pump();

      final field = tester.widget<TextField>(fieldFinder);
      expect(field.controller!.text, "8");
      expect(field.showCursor, isTrue);
      expect(_fillOf(tester, fieldFinder), AppColors.grn);
      expect(_fillOf(tester, fieldFinder).computeLuminance(), greaterThan(0.5));
      expect(field.cursorColor, isNotNull);
      expect(field.cursorColor!.computeLuminance(), lessThan(0.5));
      expect(field.style?.color, AppColors.onGold);
    },
  );

  testWidgets(
    "focusing an empty Wt box uses a high-contrast cursor",
    (tester) async {
      await _pumpGrid(tester);

      final fieldFinder = find.byType(TextField).last;
      await tester.tap(fieldFinder);
      await tester.pump();

      final field = tester.widget<TextField>(fieldFinder);
      expect(field.showCursor, isTrue);
      expect(field.cursorColor, isNotNull);
      expect(
        (field.cursorColor!.computeLuminance() - _fillOf(tester, fieldFinder).computeLuminance()).abs(),
        greaterThan(0.4),
      );
    },
  );
}

Future<void> _pumpGrid(
  WidgetTester tester, {
  bool coachLed = false,
  Map<String, SetDraft>? sessionData,
}) async {
  final drafts = sessionData ?? <String, SetDraft>{};
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ExerciseSetGrid(
            exercise: const ExercisePrescription(
              id: "bench",
              name: "Bench Press",
              sets: 1,
              reps: 8,
              weight: "90",
            ),
            client: ClientRecord(
              id: "alex",
              workoutLogs: [
                WorkoutLogEntry(
                  id: "log-1",
                  date: "2026-12-01",
                  programId: "p",
                  programName: "Program",
                  dayId: "day",
                  dayTitle: "Push",
                  exercises: [
                    LoggedExercise(
                      name: "Bench Press",
                      sets: const [
                        LoggedSet(
                          setNum: 1,
                          completed: true,
                          completedWeight: 90,
                          completedReps: 8,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            sessionData: drafts,
            onSetChange: (name, setNum, field, value) {
              final draft = drafts.putIfAbsent("${name}__$setNum", () => SetDraft());
              if (field == "reps") draft.reps = value as int?;
              if (field == "weight") draft.weight = value as double?;
            },
            dayId: "day",
            coachLed: coachLed,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Color _fillOf(WidgetTester tester, Finder field) {
  final container = tester.widget<Container>(
    find.ancestor(of: field, matching: find.byType(Container)).first,
  );
  final decoration = container.decoration;
  expect(decoration, isA<BoxDecoration>());
  return (decoration! as BoxDecoration).color!;
}
