import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/data/providers/client_providers.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/client/plans/weight_logging_settings.dart";
import "package:onefitness/features/client/plans/workout_tab.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
  });

  testWidgets("the settings sheet shows all three toggles and saves them", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: WeightLoggingGearButton()),
      ),
    );
    await tester.tap(find.byKey(const Key("weight-logging-settings")));
    await tester.pumpAndSettle();

    expect(find.text("Weight logging"), findsOneWidget);
    expect(find.text("lbs"), findsOneWidget);
    expect(find.text("kg"), findsOneWidget);
    expect(find.text("Weight added to bar"), findsOneWidget);
    expect(find.text("Total weight including bar"), findsOneWidget);
    expect(find.text("Per dumbbell"), findsOneWidget);
    expect(find.text("Total weight"), findsOneWidget);
    expect(find.text("Total weight (incl. bar)"), findsNothing);

    await tester.tap(find.text("kg"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Weight added to bar"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text("Per dumbbell"));
    await tester.tap(find.text("Per dumbbell"));
    await tester.pumpAndSettle();

    expect(WeightLoggingStore.instance.prefs.unit, WeightUnit.kg);
    expect(WeightLoggingStore.instance.prefs.barbell, BarbellLogMode.addedToBar);
    expect(WeightLoggingStore.instance.prefs.dumbbell, DumbbellLogMode.perDumbbell);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(WeightLoggingStore.unitKey), "kg");
    expect(prefs.getString(WeightLoggingStore.barbellKey), "added");
    expect(prefs.getString(WeightLoggingStore.dumbbellKey), "per");
  });

  testWidgets("coach day picker shows the gear beside the program name", (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SessionLoggerView(
              client: ClientRecord(
                id: "alex",
                savedPrograms: [
                  SavedProgram(
                    id: "prog",
                    name: "Alex - (5) per week",
                    status: "active",
                    programDays: [
                      ProgramDay(
                        id: "d1",
                        title: "Push",
                        exercises: const [ExercisePrescription(id: "e1", name: "Bench Press")],
                      ),
                    ],
                  ),
                ],
              ),
              loggedBy: "coach",
              liveSync: false,
              logStore: LiveLogStore(),
              onSave: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Alex - (5) per week"), findsOneWidget);
    expect(find.byKey(const Key("weight-logging-settings")), findsOneWidget);
  });

  testWidgets("client program overview shows the gear beside the program name", (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(clientRecordProvider.notifier).update(
          (r) => r.copyWith(
            savedPrograms: [
              SavedProgram(
                id: "prog",
                name: "Alex - (5) per week",
                status: "active",
                programDays: [
                  ProgramDay(
                    id: "d1",
                    title: "Push Day",
                    exercises: const [ExercisePrescription(id: "e1", name: "Bench Press")],
                  ),
                ],
              ),
            ],
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: WorkoutTab())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text("Alex - (5) per week"), findsOneWidget);
    expect(find.byKey(const Key("weight-logging-settings")), findsOneWidget);
  });

  testWidgets("grid stores canonical total pounds from kg and per-dumbbell entry", (tester) async {
    WeightLoggingStore.instance.debugReset(
      const WeightLoggingPrefs(unit: WeightUnit.kg, dumbbell: DumbbellLogMode.perDumbbell),
    );
    final store = LiveLogStore();
    double? saved;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ExerciseSetGrid(
              exercise: const ExercisePrescription(
                id: "db",
                name: "Dumbbell bench press",
                sets: 1,
                reps: 8,
                laterality: "bilateral",
              ),
              client: const ClientRecord(id: "alex"),
              sessionData: const {},
              onSetChange: (_, _, field, value) {
                if (field == "weight") saved = value as double?;
              },
              dayId: "day",
              logStore: store,
              sessionId: "run",
              clientId: "alex",
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text("Each (kg)"), findsOneWidget);
    expect(find.text("Last Wt (lbs)"), findsOneWidget);
    expect(find.text("Wt (kg)"), findsNothing);
    expect(find.text("Last Wt (kg)"), findsNothing);

    await tester.enterText(find.byType(TextField).last, "16");
    await tester.pump();
    expect(saved, closeTo(16 * lbsPerKg * 2, 0.001));
    expect(
      store.raw(sessionId: "run", clientId: "alex", exerciseId: "db", setIndex: 1, field: "weight"),
      canonicalWeightRaw(16 * lbsPerKg * 2),
    );
  });

  testWidgets("unilateral dumbbells are not doubled", (tester) async {
    WeightLoggingStore.instance.debugReset(
      const WeightLoggingPrefs(dumbbell: DumbbellLogMode.perDumbbell),
    );
    double? saved;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ExerciseSetGrid(
              exercise: const ExercisePrescription(
                id: "row",
                name: "Dumbbell row",
                sets: 1,
                reps: 8,
                laterality: "unilateral",
              ),
              client: const ClientRecord(id: "alex"),
              sessionData: const {},
              onSetChange: (_, _, field, value) {
                if (field == "weight") saved = value as double?;
              },
              dayId: "day",
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, "35");
    await tester.pump();
    expect(saved, 35);
  });

  testWidgets("tapping last weight on a bilateral dumbbell shows each bell", (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ExerciseSetGrid(
              exercise: const ExercisePrescription(
                id: "db",
                name: "Dumbbell bench press",
                sets: 1,
                reps: 8,
                weight: "70",
              ),
              client: const ClientRecord(id: "alex"),
              sessionData: const {},
              onSetChange: (_, _, _, _) {},
              dayId: "day",
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text("Sugg. 70"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Per hand: 35 lb"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.text("35"), findsNWidgets(2));
  });

  testWidgets("tapping last weight on a bilateral dumbbell still shows the pair in pounds", (tester) async {
    WeightLoggingStore.instance.debugReset(const WeightLoggingPrefs(unit: WeightUnit.kg));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ExerciseSetGrid(
              exercise: const ExercisePrescription(
                id: "db",
                name: "Dumbbell bench press",
                sets: 1,
                reps: 8,
                weight: "70",
              ),
              client: const ClientRecord(id: "alex"),
              sessionData: const {},
              onSetChange: (_, _, _, _) {},
              dayId: "day",
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text("Sugg. 70"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text("Per hand: 35 lb"), findsOneWidget);
    expect(find.text("Exact pair"), findsOneWidget);
    expect(find.text("35"), findsNWidgets(2));
  });

  testWidgets("Last Wt stays canonical when barbell and dumbbell logging modes change", (tester) async {
    WeightLoggingStore.instance.debugReset(
      const WeightLoggingPrefs(
        barbell: BarbellLogMode.addedToBar,
        dumbbell: DumbbellLogMode.perDumbbell,
      ),
    );

    Future<void> pumpLift({
      required String id,
      required String name,
      required String lastWeight,
      required int lastReps,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ExerciseSetGrid(
                exercise: ExercisePrescription(
                  id: id,
                  name: name,
                  sets: 1,
                  reps: lastReps,
                  weight: lastWeight,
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
                      dayTitle: "Day",
                      exercises: [
                        LoggedExercise(
                          name: name,
                          sets: [
                            LoggedSet(
                              setNum: 1,
                              completed: true,
                              completedWeight: double.parse(lastWeight),
                              completedReps: lastReps,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                sessionData: const {},
                onSetChange: (_, _, _, _) {},
                dayId: "day",
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpLift(id: "dead-bug", name: "Dead bug", lastWeight: "8", lastReps: 12);
    expect(find.text("8×12"), findsOneWidget);
    expect(find.text("0×12"), findsNothing);

    await pumpLift(id: "goblet", name: "Goblet squat", lastWeight: "35", lastReps: 10);
    expect(find.text("35×10"), findsOneWidget);
    expect(find.text("0×10"), findsNothing);

    await pumpLift(id: "bench", name: "Barbell bench press", lastWeight: "135", lastReps: 5);
    expect(find.text("135×5"), findsOneWidget);
    expect(find.text("90×5"), findsNothing);

    await pumpLift(id: "curl", name: "Dumbbell curl", lastWeight: "20", lastReps: 10);
    expect(find.text("20×10"), findsOneWidget);
    expect(find.text("10×10"), findsNothing);

    WeightLoggingStore.instance.debugReset(const WeightLoggingPrefs());
    await tester.pump();
    expect(find.text("20×10"), findsOneWidget);
  });

  testWidgets("Dead bug and Goblet squat do not add 45 lb when logging added-to-bar", (tester) async {
    WeightLoggingStore.instance.debugReset(
      const WeightLoggingPrefs(barbell: BarbellLogMode.addedToBar),
    );
    double? saved;
    Future<void> pumpAndLog(String name, String typed) async {
      saved = null;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ExerciseSetGrid(
                exercise: ExercisePrescription(
                  id: name,
                  name: name,
                  sets: 1,
                  reps: 8,
                ),
                client: const ClientRecord(id: "alex"),
                sessionData: const {},
                onSetChange: (_, _, field, value) {
                  if (field == "weight") saved = value as double?;
                },
                dayId: "day",
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, typed);
      await tester.pump();
    }

    await pumpAndLog("Dead bug", "8");
    expect(saved, 8);
    await pumpAndLog("Goblet squat", "35");
    expect(saved, 35);
    await pumpAndLog("Barbell bench press", "90");
    expect(saved, 135);
  });
}
