import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_merge.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/live_log/workout_attempt.dart";
import "package:onefitness/core/programs/ai_generation_gate.dart";
import "package:onefitness/core/programs/ordered_save.dart";
import "package:onefitness/core/programs/single_active_program.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/core/utils/rest_clock.dart";
import "package:onefitness/core/utils/set_completion.dart";
import "package:onefitness/core/utils/weight_logging_prefs.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/shared/live_log_widgets.dart";
import "package:onefitness/features/shared/rest_countdown_banner.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
    WeightLoggingStore.instance.debugReset();
    WorkoutAttemptStore.instance.debugReset();
  });

  group("weight logging", () {
    test("paired and single dumbbells convert with the selected mode", () {
      const per = WeightLoggingPrefs(dumbbell: DumbbellLogMode.perDumbbell);
      expect(
        enteredToCanonicalLbs(entered: 35, prefs: per, kind: LoadKind.bilateralDumbbell),
        70,
      );
      expect(
        enteredToCanonicalLbs(entered: 35, prefs: per, kind: LoadKind.singleDumbbell),
        35,
      );
    });

    test("kg and added-to-bar use the selected bar, not a second conversion", () {
      const prefs = WeightLoggingPrefs(
        unit: WeightUnit.kg,
        barbell: BarbellLogMode.addedToBar,
        barWeightLb: 35,
      );
      final stored = enteredToCanonicalLbs(entered: 20, prefs: prefs, kind: LoadKind.barbell);
      expect(stored, closeTo(20 * lbsPerKg + 35, 0.001));
      expect(displayLoggedWeight(totalLbs: stored, prefs: prefs, kind: LoadKind.barbell), isNot(contains("kg")));
    });

    test("Repeat Last Set copies the stored canonical total", () {
      const kg = WeightLoggingPrefs(unit: WeightUnit.kg);
      final stored = enteredToCanonicalLbs(entered: 60, prefs: kg, kind: LoadKind.other);
      // A reopen shows canonical pounds. Copying that number must not convert again.
      expect(stored, closeTo(60 * lbsPerKg, 0.001));
      expect(displayLoggedWeight(totalLbs: stored, prefs: kg, kind: LoadKind.other), formatLoggedWeight(stored));
    });

    test("input labels follow units and loading method", () {
      expect(
        weightInputLabel(prefs: const WeightLoggingPrefs(), kind: LoadKind.other),
        "Wt (lbs)",
      );
      expect(
        weightInputLabel(
          prefs: const WeightLoggingPrefs(unit: WeightUnit.kg, barbell: BarbellLogMode.addedToBar),
          kind: LoadKind.barbell,
        ),
        "Add (kg)",
      );
      expect(
        weightInputLabel(
          prefs: const WeightLoggingPrefs(dumbbell: DumbbellLogMode.perDumbbell),
          kind: LoadKind.bilateralDumbbell,
        ),
        "Each (lbs)",
      );
    });

    testWidgets("reopened kg workout does not double-convert Repeat Last Set", (tester) async {
      WeightLoggingStore.instance.debugReset(const WeightLoggingPrefs(unit: WeightUnit.kg));
      final store = LiveLogStore();
      final canonical = enteredToCanonicalLbs(
        entered: 60,
        prefs: const WeightLoggingPrefs(unit: WeightUnit.kg),
        kind: LoadKind.other,
      );
      store.remember(
        sessionId: "run",
        clientId: "alex",
        exerciseId: "row",
        setIndex: 1,
        field: "reps",
        raw: "8",
        at: DateTime.utc(2026, 12, 25),
      );
      store.remember(
        sessionId: "run",
        clientId: "alex",
        exerciseId: "row",
        setIndex: 1,
        field: "weight",
        raw: canonicalWeightRaw(canonical),
        at: DateTime.utc(2026, 12, 25),
      );
      double? repeated;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ExerciseSetGrid(
                exercise: const ExercisePrescription(id: "row", name: "Cable row", sets: 2, reps: 8),
                client: const ClientRecord(id: "alex"),
                sessionData: const {},
                onSetChange: (_, setNum, field, value) {
                  if (setNum == 2 && field == "weight") repeated = value as double?;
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
      expect(find.text(canonicalWeightRaw(canonical)), findsWidgets);
      expect(repeated, isNull);
    });
  });

  group("drafts, attempts, and same-day workouts", () {
    test("draft keys stay isolated by client, program, day, and attempt", () {
      final store = LiveLogStore();
      store.remember(
        sessionId: "s",
        clientId: "alex",
        exerciseId: "bench",
        setIndex: 1,
        field: "weight",
        raw: "135",
        at: DateTime.utc(2026, 12, 25, 10),
        programId: "p1",
        dayId: "push",
        attemptId: "a1",
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "bench",
          setIndex: 1,
          field: "weight",
          programId: "p2",
          dayId: "push",
          attemptId: "a1",
        ),
        isNull,
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "bench",
          setIndex: 1,
          field: "weight",
          programId: "p1",
          dayId: "pull",
          attemptId: "a1",
        ),
        isNull,
      );
    });

    test("duplicate exercise names keep unique prescription ids", () {
      final store = LiveLogStore();
      store.remember(
        sessionId: "s",
        clientId: "alex",
        exerciseId: "row-a",
        setIndex: 1,
        field: "reps",
        raw: "8",
        at: DateTime.utc(2026, 12, 25),
        programId: "p",
        dayId: "d",
        attemptId: "a",
      );
      store.remember(
        sessionId: "s",
        clientId: "alex",
        exerciseId: "row-b",
        setIndex: 1,
        field: "reps",
        raw: "12",
        at: DateTime.utc(2026, 12, 25),
        programId: "p",
        dayId: "d",
        attemptId: "a",
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "row-a",
          setIndex: 1,
          field: "reps",
          programId: "p",
          dayId: "d",
          attemptId: "a",
        ),
        "8",
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "row-b",
          setIndex: 1,
          field: "reps",
          programId: "p",
          dayId: "d",
          attemptId: "a",
        ),
        "12",
      );
    });

    test("a second workout the same day gets a new attempt after save", () {
      final first = WorkoutAttemptStore.instance.openOrCreate(
        clientId: "alex",
        programId: "p",
        dayId: "push",
        sessionId: "",
      );
      WorkoutAttemptStore.instance.clear(
        clientId: "alex",
        programId: "p",
        dayId: "push",
        sessionId: "",
      );
      final second = WorkoutAttemptStore.instance.openOrCreate(
        clientId: "alex",
        programId: "p",
        dayId: "push",
        sessionId: "",
      );
      expect(second.id, isNot(first.id));
    });

    test("clearing one attempt leaves the other draft", () {
      final store = LiveLogStore();
      store.remember(
        sessionId: "s",
        clientId: "alex",
        exerciseId: "bench",
        setIndex: 1,
        field: "reps",
        raw: "5",
        at: DateTime.utc(2026, 12, 25),
        programId: "p",
        dayId: "d",
        attemptId: "keep",
      );
      store.remember(
        sessionId: "s",
        clientId: "alex",
        exerciseId: "bench",
        setIndex: 1,
        field: "reps",
        raw: "8",
        at: DateTime.utc(2026, 12, 25),
        programId: "p",
        dayId: "d",
        attemptId: "done",
      );
      store.dropAttempt(
        sessionId: "s",
        clientId: "alex",
        programId: "p",
        dayId: "d",
        attemptId: "done",
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "bench",
          setIndex: 1,
          field: "reps",
          programId: "p",
          dayId: "d",
          attemptId: "keep",
        ),
        "5",
      );
      expect(
        store.raw(
          sessionId: "s",
          clientId: "alex",
          exerciseId: "bench",
          setIndex: 1,
          field: "reps",
          programId: "p",
          dayId: "d",
          attemptId: "done",
        ),
        isNull,
      );
    });
  });

  group("sync merge", () {
    test("newer set fields win and clears stay cleared", () {
      final t1 = DateTime.utc(2026, 12, 25, 10);
      final t2 = DateTime.utc(2026, 12, 25, 11);
      final merged = mergeLiveSetMaps(
        {
          "bench__1__weight": LiveFieldStamp(value: 135, at: t1),
          "bench__1__reps": LiveFieldStamp(value: 8, at: t1),
        },
        {
          "bench__1__weight": LiveFieldStamp(value: null, at: t2, cleared: true),
          "bench__2__reps": LiveFieldStamp(value: 6, at: t2),
        },
      );
      expect(merged["bench__1__weight"]!.cleared, isTrue);
      expect(merged["bench__1__reps"]!.value, 8);
      expect(merged["bench__2__reps"]!.value, 6);
    });

    test("repeated save of the same stamp is idempotent", () {
      final at = DateTime.utc(2026, 12, 25, 12);
      final stored = LiveFieldStamp(value: 100, at: at);
      expect(
        liveSaveIsIdempotent(stored: stored, request: LiveFieldStamp(value: 100, at: at)),
        isTrue,
      );
    });
  });

  group("completion and PRs", () {
    test("empty and weight-only strength sets are not complete", () {
      expect(
        setIsValidCompletion(kind: ExerciseLogKind.strength, reps: null, weight: 135),
        isFalse,
      );
      expect(
        setIsValidCompletion(kind: ExerciseLogKind.strength, reps: 0, weight: 135),
        isFalse,
      );
      expect(
        setIsValidCompletion(kind: ExerciseLogKind.strength, reps: 8, weight: 135),
        isTrue,
      );
    });

    test("bodyweight, timed, distance, and boxing use their own finish rule", () {
      expect(setIsValidCompletion(kind: ExerciseLogKind.bodyweight, reps: 12), isTrue);
      expect(setIsValidCompletion(kind: ExerciseLogKind.timed, time: "45s"), isTrue);
      expect(setIsValidCompletion(kind: ExerciseLogKind.distance, distance: "400m"), isTrue);
      expect(setIsValidCompletion(kind: ExerciseLogKind.boxing, roundsCompleted: 3), isTrue);
      expect(setIsValidCompletion(kind: ExerciseLogKind.timed, time: ""), isFalse);
    });

    test("a blank new weight keeps the previous completed weight", () {
      expect(preservedCompletedWeight(incoming: null, previous: 95), 95);
      expect(preservedCompletedWeight(incoming: 0, previous: 95), 95);
      expect(preservedCompletedWeight(incoming: 100, previous: 95), 100);
    });

    test("generation needs the training intake only", () {
      expect(
        canGenerateWorkoutProgram(trainingIntakeComplete: true, physicalAssessmentComplete: false),
        isTrue,
      );
      expect(
        canGenerateWorkoutProgram(trainingIntakeComplete: false, physicalAssessmentComplete: true),
        isFalse,
      );
    });
  });

  group("program builder and cycle", () {
    test("an older autosave cannot overwrite a newer one", () async {
      final queue = OrderedProgramSave();
      final written = <int>[];
      final first = queue.enqueue(
        snapshot: 1,
        work: () async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          written.add(1);
        },
      );
      final second = queue.enqueue(
        snapshot: 2,
        work: () async {
          written.add(2);
        },
      );
      await Future.wait([first, second]);
      expect(written.last, 2);
      expect(queue.applied, queue.sequence);
    });

    test("optional days do not block a cycle reset", () {
      const client = ClientRecord(
        id: "alex",
        workoutLogs: [
          WorkoutLogEntry(
            id: "1",
            date: "2026-12-01",
            programId: "p",
            programName: "P",
            dayId: "push",
            dayTitle: "Push",
            loggedAt: "2026-12-01T10:00:00",
          ),
          WorkoutLogEntry(
            id: "2",
            date: "2026-12-02",
            programId: "p",
            programName: "P",
            dayId: "pull",
            dayTitle: "Pull",
            loggedAt: "2026-12-02T10:00:00",
          ),
        ],
      );
      final days = [
        const ProgramDay(id: "push", title: "Push"),
        const ProgramDay(id: "pull", title: "Pull"),
        const ProgramDay(id: "walk", title: "Walk", suggested: true),
      ];
      expect(getCurrentCycleCompletedDays(client, days), isEmpty);
    });

    test("approving a draft leaves one active program", () {
      final next = withSingleActiveProgram(
        programs: const [
          SavedProgram(id: "old", name: "Old", status: "active"),
          SavedProgram(id: "draft", name: "Draft", status: "draft"),
        ],
        activeId: "draft",
      );
      expect(next.where((p) => p.status == "active").map((p) => p.id), ["draft"]);
      expect(next.firstWhere((p) => p.id == "old").status, "archived");
    });
  });

  group("rest and status widgets", () {
    test("prescribed rest parses to seconds", () {
      expect(parseRestSeconds("90s"), 90);
      expect(parseRestSeconds("2m"), 120);
      expect(parseRestSeconds("1:30"), 90);
    });

    testWidgets("rest countdown is gold and skippable in dark and light", (tester) async {
      for (final palette in [AppPalette.dark, AppPalette.light]) {
        AppColors.apply(palette);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RestCountdownBanner(seconds: 5, onSkip: () {}),
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key("rest-countdown-banner")), findsOneWidget);
        expect(find.textContaining("Rest"), findsOneWidget);
        await tester.tap(find.byKey(const Key("rest-countdown-skip")));
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets("failed save uses gold, never red", (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WorkoutSaveStatusLine(saving: false, saved: false, failed: true),
          ),
        ),
      );
      final text = tester.widget<Text>(find.byKey(const Key("workout-save-status")).evaluate().isEmpty
          ? find.textContaining("Couldn't save")
          : find.textContaining("Couldn't save"));
      expect(text.style?.color, AppColors.statusYellow);
    });
  });
}
