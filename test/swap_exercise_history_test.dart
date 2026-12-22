import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/exchange_exercise.dart";
import "package:onefitness/core/widgets/slide_to_confirm_tile.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/core/utils/weight_suggestion.dart";
import "package:onefitness/core/utils/workout_logging.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:shared_preferences/shared_preferences.dart";

const _phone = Size(390, 844);

WorkoutLogEntry _log({
  required String id,
  required String date,
  required String dayId,
  required String programId,
  required String exercise,
  String? exerciseId,
  required List<LoggedSet> sets,
  String? loggedAt,
}) {
  return WorkoutLogEntry(
    id: id,
    date: date,
    programId: programId,
    programName: programId,
    dayId: dayId,
    dayTitle: dayId,
    loggedAt: loggedAt ?? "${date}T18:00:00",
    exercises: [
      LoggedExercise(name: exercise, exerciseId: exerciseId, sets: sets),
    ],
  );
}

LoggedSet _done(int setNum, int reps, double weight) => LoggedSet(
  setNum: setNum,
  completed: true,
  completedReps: reps,
  completedWeight: weight,
);

List<WorkoutLogEntry> _tricepHistory() => [
  _log(
    id: "old-arms",
    date: "2026-10-01",
    dayId: "arms",
    programId: "old-program",
    exercise: "Tricep Pushdown",
    sets: [_done(1, 10, 25), _done(2, 8, 25)],
  ),
  _log(
    id: "new-arms",
    date: "2026-11-12",
    dayId: "push",
    programId: "push-program",
    exercise: "Tricep Pushdown",
    sets: [_done(1, 12, 40), _done(2, 8, 35)],
  ),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test("a swap finds last weight by name from any day, and by library id", () {
    final logs = [
      ..._tricepHistory(),
      _log(
        id: "caps",
        date: "2026-11-18",
        dayId: "misc",
        programId: "other",
        exercise: "TRICEP PUSHDOWN",
        sets: [_done(1, 11, 41)],
      ),
      _log(
        id: "renamed",
        date: "2026-11-20",
        dayId: "misc",
        programId: "other",
        exercise: "Cable pushdown",
        exerciseId: "ex-pushdown",
        sets: [_done(1, 9, 42.5)],
      ),
    ];

    final byName = lastTimeFor(logs, "tricep pushdown", 1);
    expect(byName?.weight, 41);
    expect(byName?.reps, 11);
    expect(lastTimeFor(logs, "Tricep Pushdown", 2)?.weight, 35);

    final byId = lastTimeFor(logs, "Pushdown", 1, exerciseId: "ex-pushdown");
    expect(byId?.weight, 42.5);
    expect(byId?.reps, 9);

    // A different exercise on the same days is not this history.
    expect(lastTimeFor(logs, "Leg Press", 1, exerciseId: "ex-leg"), isNull);
  });

  test("a swap to an exercise with no logs is empty", () {
    expect(
      lastTimeFor(_tricepHistory(), "Face Pull", 1, exerciseId: "ex-face"),
      isNull,
    );
    expect(lastTimeFor(const [], "Tricep Pushdown", 1), isNull);
  });

  test(
    "a set logged on the swapped exercise becomes that exercise's latest history",
    () {
      final logged = _log(
        id: "leg-session",
        date: "2026-12-02",
        dayId: "legs",
        programId: "client-copy",
        exercise: "Tricep Pushdown",
        exerciseId: "ex-pushdown",
        sets: [_done(1, 10, 50), _done(2, 8, 45)],
      );
      final logs = [..._tricepHistory(), logged];

      final latest = lastTimeFor(
        logs,
        "Tricep Pushdown",
        1,
        exerciseId: "ex-pushdown",
      );
      expect(latest?.weight, 50);
      expect(latest?.reps, 10);
      expect(
        lastTimeFor(
          logs,
          "Cable pushdown",
          2,
          exerciseId: "ex-pushdown",
        )?.weight,
        45,
      );

      // This day's own log is unchanged for an exercise that was already there.
      // A different day does not borrow it until the exercise is swapped in.
      final before = ClientRecord(id: "c", workoutLogs: _tricepHistory());
      expect(getLastSetData(before, "Tricep Pushdown", 1, "push").weight, 40);
      expect(getLastSetData(before, "Tricep Pushdown", 1, "legs").weight, 0);
      final after = ClientRecord(id: "c", workoutLogs: logs);
      expect(getLastSetData(after, "Tricep Pushdown", 1, "legs").weight, 50);
    },
  );

  test("weight suggestion numbers are not part of this lookup", () {
    final logs = _tricepHistory();
    expect(
      suggestWeightIncrease(
        logs: logs,
        exerciseName: "Tricep Pushdown",
        targetReps: 12,
        targetWeight: 40,
        kind: PlateKind.machine,
      ),
      isNull,
    );
    expect(lastTimeFor(logs, "Tricep Pushdown", 1)?.weight, 40);
  });

  test(
    "the swap is stored on the client's copy and not on another program",
    () {
      final leg = ProgramDay(
        id: "legs",
        title: "Leg day",
        exercises: const [
          ExercisePrescription(
            id: "slot",
            name: "Leg Press",
            exerciseId: "ex-leg",
            group: "Quads",
            sets: 4,
            reps: 10,
            weight: "180",
            rest: "90s",
          ),
          ExercisePrescription(
            id: "squat",
            name: "Back Squat",
            sets: 3,
            reps: 5,
          ),
        ],
      );
      final push = const ProgramDay(
        id: "push",
        title: "Push",
        exercises: [ExercisePrescription(id: "bench", name: "Bench Press")],
      );
      final copy = SavedProgram(
        id: "client-copy",
        name: "His program",
        programDays: [leg, push],
        sourceLibraryId: "library",
      );
      final someoneElse = SavedProgram(
        id: "library",
        name: "Template",
        programDays: [leg, push],
      );
      final live = [leg, push];

      final adopted = adoptSwappedExercise(
        savedPrograms: [copy, someoneElse],
        programDays: live,
        programId: "client-copy",
        dayId: "legs",
        prescriptionId: "slot",
        name: "Tricep Pushdown",
        exerciseId: "ex-pushdown",
        group: "Triceps",
      );

      expect(adopted.changed, isTrue);
      final row = adopted.savedPrograms.first.programDays.first.exercises.first;
      expect(row.id, "slot");
      expect(row.name, "Tricep Pushdown");
      expect(row.exerciseId, "ex-pushdown");
      expect(row.swappedIn, isTrue);
      expect(row.sets, 4);
      expect(row.reps, 10);
      expect(row.weight, "180");
      expect(row.rest, "90s");
      expect(
        adopted.savedPrograms.first.programDays.first.exercises[1].name,
        "Back Squat",
      );
      expect(
        adopted.savedPrograms.first.programDays[1].exercises.single.name,
        "Bench Press",
      );
      expect(adopted.programDays.first.exercises.first.name, "Tricep Pushdown");
      expect(adopted.programDays.first.exercises.first.swappedIn, isTrue);
      expect(adopted.programDays[1].exercises.single.name, "Bench Press");
      expect(identical(adopted.savedPrograms[1], someoneElse), isTrue);

      final again = adoptSwappedExercise(
        savedPrograms: adopted.savedPrograms,
        programDays: adopted.programDays,
        programId: "client-copy",
        dayId: "legs",
        prescriptionId: "slot",
        name: "Tricep Pushdown",
        exerciseId: "ex-pushdown",
        group: "Triceps",
      );
      expect(again.changed, isFalse);

      final stored = SupabaseService.exercisePrescriptionJson(row);
      expect(stored["swappedIn"], isTrue);
      expect(stored["exerciseId"], "ex-pushdown");
      final plain = SupabaseService.exercisePrescriptionJson(
        const ExercisePrescription(id: "squat", name: "Back Squat"),
      );
      expect(plain.containsKey("swappedIn"), isFalse);
    },
  );

  testWidgets("a swapped exercise shows the earlier weight and reps", (
    tester,
  ) async {
    await _theme(tester);
    final client = ClientRecord(id: "chris", workoutLogs: _tricepHistory());
    final swapped = const ExercisePrescription(
      id: "slot",
      name: "Tricep Pushdown",
      exerciseId: "ex-pushdown",
      group: "Triceps",
      sets: 3,
      reps: 12,
      swappedIn: true,
    );

    await tester.pumpWidget(_phoneFrame(_grid(swapped, client)));
    await tester.pump();

    expect(find.text("Tricep Pushdown"), findsOneWidget);
    expect(find.text("40×12"), findsOneWidget);
    expect(find.text("35×8"), findsOneWidget);
    expect(find.text("—"), findsOneWidget);

    final shot = Directory("/opt/cursor/artifacts");
    if (!shot.existsSync()) shot.createSync(recursive: true);
    await _save(tester, "/opt/cursor/artifacts/swapped-exercise-history.png");
  });

  testWidgets("a swap to an exercise they have never logged stays blank", (
    tester,
  ) async {
    await _theme(tester);
    const fresh = ExercisePrescription(
      id: "slot",
      name: "Face Pull",
      exerciseId: "ex-face",
      sets: 3,
      reps: 15,
      swappedIn: true,
    );
    await tester.pumpWidget(
      _phoneFrame(
        _grid(fresh, ClientRecord(id: "chris", workoutLogs: _tricepHistory())),
      ),
    );
    await tester.pump();
    expect(find.text("Face Pull"), findsOneWidget);
    expect(find.text("40×12"), findsNothing);
    expect(find.text("—"), findsNWidgets(3));
  });

  testWidgets(
    "an exercise that was already in the day still uses that day's log only",
    (tester) async {
      await _theme(tester);
      const original = ExercisePrescription(
        id: "slot",
        name: "Tricep Pushdown",
        exerciseId: "ex-pushdown",
        sets: 3,
        reps: 12,
      );
      final client = ClientRecord(id: "chris", workoutLogs: _tricepHistory());
      await tester.pumpWidget(
        _phoneFrame(_grid(original, client, dayId: "legs")),
      );
      await tester.pump();
      expect(find.text("40×12"), findsNothing);

      await tester.pumpWidget(
        _phoneFrame(_grid(original, client, dayId: "push")),
      );
      await tester.pump();
      expect(find.text("40×12"), findsOneWidget);
    },
  );

  testWidgets("swapping during a workout keeps the exercise and its history", (
    tester,
  ) async {
    await _theme(tester);
    ClientProgramCopy? adopted;
    WorkoutLogEntry? saved;
    final leg = ProgramDay(
      id: "legs",
      title: "Leg day",
      exercises: const [
        ExercisePrescription(
          id: "slot",
          name: "Leg Press",
          exerciseId: "ex-leg",
          group: "Quads",
          sets: 3,
          reps: 10,
          weight: "180",
        ),
      ],
    );
    final other = const ProgramDay(
      id: "push",
      title: "Push",
      exercises: [
        ExercisePrescription(
          id: "bench",
          name: "Bench Press",
          exerciseId: "ex-bench",
        ),
      ],
    );
    final client = ClientRecord(
      id: "chris",
      savedPrograms: [
        SavedProgram(
          id: "client-copy",
          name: "His program",
          status: "active",
          programDays: [leg, other],
        ),
        SavedProgram(id: "library", name: "Template", programDays: [leg]),
      ],
      programDays: [leg, other],
      workoutLogs: _tricepHistory(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          exerciseCatalogProvider.overrideWith(
            () => _Catalog(const [
              ExerciseDef(
                id: "ex-leg",
                name: "Leg Press",
                movementPattern: "Squat",
                primaryMuscle: "Quads",
              ),
              ExerciseDef(
                id: "ex-pushdown",
                name: "Tricep Pushdown",
                movementPattern: "Push",
                primaryMuscle: "Triceps",
              ),
              ExerciseDef(
                id: "ex-face",
                name: "Face Pull",
                movementPattern: "Pull",
                primaryMuscle: "Shoulders",
              ),
            ]),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _darkTheme(),
          home: Scaffold(
            backgroundColor: AppColors.bg,
            body: SessionLoggerView(
              client: client,
              loggedBy: "client",
              liveSync: false,
              initialDayId: "legs",
              initialProgramId: "client-copy",
              onSave: (entry) async => saved = entry,
              onAdoptSwap: (copy) async => adopted = copy,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text("Leg Press"), findsOneWidget);
    expect(find.text("40×12"), findsNothing);

    await _fullSwipe(tester, find.text("SET 3"), -1);
    expect(
      find.text("This replaces the exercise in the program."),
      findsOneWidget,
    );
    await tester.tap(find.text("All"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Tricep Pushdown"));
    await tester.pumpAndSettle();

    expect(find.text("Tricep Pushdown"), findsOneWidget);
    expect(find.text("40×12"), findsOneWidget);
    expect(find.text("35×8"), findsOneWidget);
    expect(adopted, isNotNull);
    expect(adopted!.changed, isTrue);
    final kept =
        adopted!.savedPrograms.first.programDays.first.exercises.single;
    expect(kept.name, "Tricep Pushdown");
    expect(kept.exerciseId, "ex-pushdown");
    expect(kept.swappedIn, isTrue);
    expect(kept.sets, 3);
    expect(kept.reps, 10);
    expect(kept.weight, "180");
    expect(
      adopted!.savedPrograms.first.programDays[1].exercises.single.name,
      "Bench Press",
    );
    expect(
      adopted!.savedPrograms[1].programDays.single.exercises.single.name,
      "Leg Press",
    );
    expect(adopted!.programDays.first.exercises.single.name, "Tricep Pushdown");
    expect(adopted!.programDays[1].exercises.single.name, "Bench Press");

    await tester.enterText(find.byType(TextField).at(0), "10");
    await tester.pump();
    // Under the earlier 40 lb, so this is a normal set and not a record.
    await tester.enterText(find.byType(TextField).at(3), "30");
    await tester.pump();
    await tester.ensureVisible(find.text("Save session log"));
    final saveSlider = find.byKey(const Key("swipe-to-confirm"));
    final saveRect = tester.getRect(saveSlider);
    await tester.timedDrag(
      saveSlider,
      Offset(saveRect.width, 0),
      const Duration(milliseconds: 280),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    final line = saved!.exercises.single;
    expect(line.name, "Tricep Pushdown");
    expect(line.exerciseId, "ex-pushdown");
    expect(line.sets.first.completedWeight, 30);
    expect(line.sets.first.completedReps, 10);
    expect(saved!.swaps.single.fromName, "Leg Press");
    expect(saved!.swaps.single.toName, "Tricep Pushdown");
    final history = lastTimeFor(
      [...client.workoutLogs, saved!],
      "Cable pushdown",
      1,
      exerciseId: "ex-pushdown",
    );
    expect(history?.weight, 30);
    expect(history?.reps, 10);
  });
}

Widget _grid(
  ExercisePrescription exercise,
  ClientRecord client, {
  String dayId = "legs",
}) {
  return ExerciseSetGrid(
    exercise: exercise,
    client: client,
    sessionData: const {},
    onSetChange: (_, _, _, _) {},
    dayId: dayId,
  );
}

ThemeData _darkTheme() {
  final base = AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
  final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
  if (!inter.existsSync()) return base;
  return base.copyWith(textTheme: base.textTheme.apply(fontFamily: "Inter"));
}

Widget _phoneFrame(Widget row) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _darkTheme(),
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: RepaintBoundary(
          key: const ValueKey("shot"),
          child: SizedBox(
            width: _phone.width,
            height: 430,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 54, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "LEG DAY",
                    style: TextStyle(
                      fontSize: 10,
                      color: AppColors.mute,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w700,
                    ),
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

Future<void> _theme(WidgetTester tester) async {
  AppColors.apply(AppPalette.dark);
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final inter = File("/usr/share/fonts/truetype/macos/Inter-Regular.ttf");
  if (inter.existsSync()) await tester.runAsync(_loadInter);
}

Future<void> _loadInter() async {
  final loader = FontLoader("Inter");
  for (final name in [
    "Inter-Regular.ttf",
    "Inter-Italic.ttf",
    "Inter-Medium.ttf",
    "Inter-SemiBold.ttf",
    "Inter-Bold.ttf",
  ]) {
    final bytes = await File(
      "/usr/share/fonts/truetype/macos/$name",
    ).readAsBytes();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Future<void> _save(WidgetTester tester, String path) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey("shot")),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 3);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _fullSwipe(
  WidgetTester tester,
  Finder target,
  int direction,
) async {
  final tile = tester.getRect(find.byType(SlideToConfirmTile));
  final anchor = tester.getCenter(target);
  final start = direction > 0 ? anchor : Offset(tile.right - 36, anchor.dy);
  final endX = direction > 0 ? tile.right - 8 : tile.left + 8;
  final gesture = await tester.startGesture(start);
  await gesture.moveBy(
    Offset(endX - start.dx, 0),
    timeStamp: const Duration(milliseconds: 280),
  );
  await tester.pump();
  await gesture.up(timeStamp: const Duration(milliseconds: 420));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}
