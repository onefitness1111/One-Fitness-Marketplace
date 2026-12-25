import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/tap_highlight.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:onefitness/features/shared/workout_full_list.dart";
import "package:shared_preferences/shared_preferences.dart";

ClientRecord _person(String id) {
  return ClientRecord(
    id: id,
    savedPrograms: [
      SavedProgram(
        id: "prog-$id",
        name: "Strength",
        status: "active",
        programDays: [
          ProgramDay(
            id: "day-$id",
            title: "Push",
            exercises: const [
              ExercisePrescription(id: "e1", name: "Move 1", sets: 3, reps: 8, rest: "90s", weight: "135"),
              ExercisePrescription(id: "e2", name: "Move 2", sets: 4, reps: 6, rest: "2 min"),
              ExercisePrescription(id: "e3", name: "Move 3", sets: 3, reps: 10, weight: "40 lb"),
              ExercisePrescription(id: "e4", name: "Move 4", sets: 3, reps: 12),
              ExercisePrescription(id: "e5", name: "Move 5", sets: 2, reps: 15),
            ],
          ),
        ],
      ),
    ],
  );
}

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  test("target summary joins sets, reps, rest, and weight", () {
    expect(
      workoutExerciseTargetSummary(
        const ExercisePrescription(id: "e", name: "Bench", sets: 3, reps: 8, rest: "90s", weight: "135"),
      ),
      "3 × 8 · Rest 90s · 135",
    );
    expect(
      workoutExerciseTargetSummary(
        const ExercisePrescription(id: "e", name: "Row", sets: 4, reps: 6, rest: "Rest 2 min"),
      ),
      "4 × 6 · Rest 2 min",
    );
  });

  for (final loggedBy in ["client", "coach"]) {
    testWidgets("Full list shows every exercise as a tappable row for $loggedBy", (tester) async {
      await _open(tester, loggedBy: loggedBy);
      expect(find.text("EXERCISE 1 OF 5"), findsOneWidget);
      expect(find.byType(ExerciseSetGrid), findsOneWidget);

      await tester.tap(find.text("Full list"));
      await _settle(tester);

      expect(find.text("EXERCISE 1 OF 5"), findsNothing);
      expect(find.byType(ExerciseSetGrid), findsNothing);
      expect(find.byKey(const Key("workout-full-list")), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        expect(find.byKey(Key("full-list-exercise-$i")), findsOneWidget);
        expect(find.text("Move ${i + 1}"), findsOneWidget);
      }
      expect(find.text("3 × 8 · Rest 90s · 135"), findsOneWidget);
      expect(find.text("4 × 6 · Rest 2 min"), findsOneWidget);
      expect(find.text("3 × 10 · 40 lb"), findsOneWidget);
    });

    testWidgets("tapping the 3rd Full list exercise opens Single View on that exercise for $loggedBy", (tester) async {
      await _open(tester, loggedBy: loggedBy);

      await tester.tap(find.text("Full list"));
      await _settle(tester);
      expect(find.byKey(const Key("full-list-exercise-2")), findsOneWidget);

      await tester.tap(find.byKey(const Key("full-list-exercise-2")));
      await _settle(tester);

      expect(find.text("EXERCISE 3 OF 5"), findsOneWidget);
      expect(find.text("Move 3"), findsOneWidget);
      expect(find.text("Move 1"), findsNothing);
      expect(find.text("Move 2"), findsNothing);
      expect(find.text("EXERCISE 1 OF 5"), findsNothing);
      expect(find.byType(ExerciseSetGrid), findsOneWidget);
      expect(find.byKey(const Key("workout-full-list")), findsNothing);
      expect(find.text("One at a time"), findsOneWidget);
    });
  }

  testWidgets("Full list keeps the current exercise highlighted after paging", (tester) async {
    await _open(tester, loggedBy: "client");
    await tester.ensureVisible(find.text("Next"));
    await tester.pump();
    await tester.tap(find.text("Next"));
    await _settle(tester);
    await tester.tap(find.text("Next"));
    await _settle(tester);
    expect(find.text("EXERCISE 3 OF 5"), findsOneWidget);

    await tester.tap(find.text("Full list"));
    await _settle(tester);

    final current = tester.widget<TapHighlight>(find.byKey(const Key("full-list-exercise-2")));
    expect(current.selected, isTrue);
    final other = tester.widget<TapHighlight>(find.byKey(const Key("full-list-exercise-0")));
    expect(other.selected, isFalse);

    await tester.tap(find.byKey(const Key("full-list-exercise-0")));
    await _settle(tester);
    expect(find.text("EXERCISE 1 OF 5"), findsOneWidget);
    expect(find.text("Move 1"), findsOneWidget);
  });
}

Future<void> _open(WidgetTester tester, {required String loggedBy}) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          );
        },
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: SessionLoggerView(
            key: ValueKey(loggedBy),
            initialDayId: "day-$loggedBy",
            client: _person(loggedBy),
            loggedBy: loggedBy,
            loggedByName: loggedBy == "client" ? "Alex" : "Coach",
            liveSync: false,
            offerBoxingTimer: false,
            logStore: LiveLogStore(),
            onSave: (_) async {},
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}
