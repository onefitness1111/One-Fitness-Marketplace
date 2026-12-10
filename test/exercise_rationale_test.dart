import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/exchange_exercise.dart";
import "package:onefitness/core/programs/exercise_rationale.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_theme.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";

const _quad = "Quad volume with low spinal load after the deadlifts.";
const _trap = "Trap bar keeps the spine in a friendlier position than a straight bar. Push the floor away, finish tall.";
const _chest = "Second chest session of the week — chest is a stated priority, so it gets hit twice.";
const _biceps = "Biceps are a stated priority — no swinging, control the lowering for 2 seconds.";
const _rowCue = "Paired with bench to save time. Torso near 45 degrees, pull to belly button, no jerking with the low back.";

const _catalog = [
  ExerciseLabel(id: "ex-trap-bar-deadlift", name: "Trap-bar deadlift", muscle: "Back"),
  ExerciseLabel(id: "ex-low-foot-leg-press", name: "Low-foot leg press", muscle: "Quads"),
  ExerciseLabel(id: "ex-dumbbell-flat-bench-press", name: "Dumbbell flat bench press", muscle: "Chest"),
  ExerciseLabel(id: "ex-chest-supported-t-bar-row", name: "Chest-supported T-bar row", muscle: "Back"),
  ExerciseLabel(id: "ex-close-grip-seated-cable-row", name: "Close-grip seated cable row", muscle: "Back"),
  ExerciseLabel(id: "ex-ez-bar-curl", name: "EZ-bar curl", muscle: "Biceps"),
  ExerciseLabel(id: "ex-barbell-bent-over-row", name: "Barbell bent-over row", muscle: "Back"),
];

ExercisePrescription _row({
  required String id,
  required String name,
  required String exerciseId,
  required String group,
  String? notes,
  String? rationale,
  String? rationaleExerciseId,
  String? rationaleExerciseName,
  bool notesByCoach = false,
  String? time,
  String? distance,
  String? rest,
}) {
  return ExercisePrescription(
    id: id,
    name: name,
    exerciseId: exerciseId,
    group: group,
    sets: 3,
    reps: 12,
    time: time,
    distance: distance,
    rest: rest,
    notes: notes,
    notesByCoach: notesByCoach,
    notesExerciseId: notesByCoach ? exerciseId : null,
    notesExerciseName: notesByCoach ? name : null,
    rationale: rationale,
    rationaleExerciseId: rationaleExerciseId,
    rationaleExerciseName: rationaleExerciseName,
  );
}

void main() {
  test("a generated line follows the exercise, and a replaced row loses it", () {
    final legPress = _row(
      id: "slot",
      name: "Low-foot leg press",
      exerciseId: "ex-low-foot-leg-press",
      group: "Quads",
      notes: _quad,
      rationale: _quad,
      rationaleExerciseId: "ex-low-foot-leg-press",
      rationaleExerciseName: "Low-foot leg press",
    );
    final curl = _row(
      id: "other",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      notes: _biceps,
      rationale: _biceps,
      rationaleExerciseId: "ex-ez-bar-curl",
      rationaleExerciseName: "EZ-bar curl",
    );
    final days = [
      ProgramDay(id: "c", title: "Back & Legs", exercises: [legPress, curl]),
    ];

    final reordered = [
      days.first.copyWith(exercises: [curl, legPress]),
    ];
    expect(reordered.first.exercises.first.rationale, _biceps);
    expect(reordered.first.exercises.last.rationale, _quad);

    final exchanged = exchangeExerciseOnDay(
      days: days,
      dayId: "c",
      prescriptionId: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
    );
    final swapped = exchanged.first.exercises.first;
    expect(swapped.name, "EZ-bar curl");
    expect(swapped.exerciseId, "ex-ez-bar-curl");
    expect(swapped.sets, 3);
    expect(swapped.reps, 12);
    expect(swapped.rationale, isNull);
    expect(swapped.notes, isNull);
    expect(exchanged.first.exercises.last.rationale, _biceps);
  });

  test("renaming or swapping clears a generated line and keeps the coach's own notes", () {
    final coach = _row(
      id: "a",
      name: "Bench Press",
      exerciseId: "bench",
      group: "Chest",
      notes: "Pause at the bottom",
      notesByCoach: true,
      rationale: "Extra chest volume",
      rationaleExerciseId: "bench",
      rationaleExerciseName: "Bench Press",
    );
    final renamed = coach.copyWith(name: "Incline Press", exerciseId: "incline", setExerciseId: true);
    expect(renamed.rationale, isNull);
    expect(renamed.rationaleByCoach, isFalse);
    expect(renamed.notes, "Pause at the bottom");
    expect(renamed.notesByCoach, isTrue);
    expect(renamed.notesExerciseName, "Incline Press");
    expect(renamed.notesExerciseId, "incline");
    final hand = coach.copyWith(
      setRationale: true,
      rationale: coach.rationale,
      rationaleExerciseId: "bench",
      rationaleExerciseName: "Bench Press",
      rationaleByCoach: true,
    );
    final moved = hand.copyWith(name: "Incline Press", exerciseId: "incline", setExerciseId: true);
    expect(moved.rationale, isNull);
    expect(moved.rationaleByCoach, isFalse);
    expect(moved.notesByCoach, isTrue);

    final added = [
      coach,
      const ExercisePrescription(id: "new", name: "Fly", exerciseId: "fly"),
    ];
    expect(added.last.rationale, isNull);
    expect(added.last.notes, isNull);
    expect(added.first.rationale, "Extra chest volume");
  });

  test("a stored source that names a different exercise is hidden", () {
    final curl = _row(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      rationale: _quad,
      rationaleExerciseId: "ex-low-foot-leg-press",
      rationaleExerciseName: "Low-foot leg press",
    );
    final shown = shownExerciseNote(exercise: curl, catalog: _catalog);
    expect(shown.rationale, isNull);
    expect(shown.coachNote, isNull);

    final owned = curl.copyWith(
      setRationale: true,
      rationale: _biceps,
      rationaleExerciseId: "ex-ez-bar-curl",
      rationaleExerciseName: "EZ-bar curl",
    );
    expect(shownExerciseNote(exercise: owned, catalog: _catalog).rationale, _biceps);
  });

  test("an already-saved sentence that describes another movement is hidden", () {
    final legPress = _row(
      id: "leg",
      name: "Low-foot leg press",
      exerciseId: "ex-low-foot-leg-press",
      group: "Quads",
      notes: _quad,
    );
    final deadlift = _row(
      id: "dl",
      name: "Trap-bar deadlift",
      exerciseId: "ex-trap-bar-deadlift",
      group: "Back",
      notes: _trap,
    );
    final bench = _row(
      id: "bench",
      name: "Dumbbell flat bench press",
      exerciseId: "ex-dumbbell-flat-bench-press",
      group: "Chest",
      notes: _chest,
    );
    final curl = _row(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      notes: _quad,
      time: "",
      distance: "",
      rest: "90s",
    );
    final tBar = _row(
      id: "dl",
      name: "Chest-supported T-bar row",
      exerciseId: "ex-chest-supported-t-bar-row",
      group: "Back",
      notes: _trap,
    );
    final cable = _row(
      id: "bench",
      name: "Close-grip seated cable row",
      exerciseId: "ex-close-grip-seated-cable-row",
      group: "Back",
      notes: _chest,
    );
    final peers = [legPress, deadlift, bench, curl, tBar, cable];

    expect(shownExerciseNote(exercise: curl, peers: peers, catalog: _catalog).rationale, isNull);
    expect(shownExerciseNote(exercise: tBar, peers: peers, catalog: _catalog).rationale, isNull);
    expect(shownExerciseNote(exercise: cable, peers: peers, catalog: _catalog).rationale, isNull);
    expect(shownExerciseNote(exercise: legPress, peers: peers, catalog: _catalog).rationale, _quad);
    expect(shownExerciseNote(exercise: deadlift, peers: peers, catalog: _catalog).rationale, _trap);
    expect(shownExerciseNote(exercise: bench, peers: peers, catalog: _catalog).rationale, _chest);

    final realCurl = _row(
      id: "curl",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      notes: _biceps,
    );
    expect(shownExerciseNote(exercise: realCurl, catalog: _catalog).rationale, _biceps);

    final row = _row(
      id: "row",
      name: "Barbell bent-over row",
      exerciseId: "ex-barbell-bent-over-row",
      group: "Back",
      notes: _rowCue,
    );
    expect(shownExerciseNote(exercise: row, catalog: _catalog).rationale, _rowCue);

    final squatCue = _row(
      id: "squat",
      name: "Barbell back squat",
      exerciseId: "ex-barbell-back-squat",
      group: "Quads",
      notes: "Don't let the chest collapse.",
      notesByCoach: true,
    );
    expect(shownExerciseNote(exercise: squatCue, catalog: _catalog).coachNote, "Don't let the chest collapse.");
  });

  test("blank time and distance count as unset", () {
    expect(prescriptionDetailSet(""), isFalse);
    expect(prescriptionDetailSet("   "), isFalse);
    expect(prescriptionDetailSet(null), isFalse);
    expect(prescriptionDetailSet("90s"), isTrue);
    expect(prescriptionDetailSet("40s"), isTrue);
  });

  test("rationale round-trips on the exercise and not by list position", () {
    final curl = _row(
      id: "curl",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      notes: "Pause at the bottom",
      notesByCoach: true,
      rationale: _biceps,
      rationaleExerciseId: "ex-ez-bar-curl",
      rationaleExerciseName: "EZ-bar curl",
    );
    final encoded = SupabaseService.exercisePrescriptionJson(curl);
    final record = SupabaseService.parseStoredRecord("client", {
      "savedPrograms": [
        {
          "id": "p",
          "name": "Week",
          "status": "active",
          "programDays": [
            {
              "id": "c",
              "title": "Back & Biceps",
              "exercises": [
                {
                  "id": "old-slot",
                  "name": "Low-foot leg press",
                  "exerciseId": "ex-low-foot-leg-press",
                  "why": _quad,
                  "whyExerciseId": "ex-low-foot-leg-press",
                  "whyExerciseName": "Low-foot leg press",
                },
                encoded,
              ],
            },
          ],
        },
      ],
    });
    final exercises = record.savedPrograms.single.programDays.single.exercises;
    expect(exercises.first.rationale, _quad);
    expect(exercises.first.rationaleExerciseId, "ex-low-foot-leg-press");
    expect(exercises.last.rationale, _biceps);
    expect(exercises.last.notes, "Pause at the bottom");
    expect(exercises.last.notesByCoach, isTrue);
    expect(exercises.last.notesExerciseId, "ex-ez-bar-curl");
    expect(encoded.containsKey("rationaleExerciseId"), isTrue);
    expect(encoded["notes"], "Pause at the bottom");
  });

  testWidgets("the logger row hides an empty time and distance and a stale line", (tester) async {
    AppTheme.themeFor(ThemeMode.dark, Brightness.dark);
    final exercise = _row(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      group: "Biceps",
      notes: _quad,
      time: "",
      distance: "",
      rest: "90s",
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.current,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ExerciseSetGrid(
                exercise: exercise,
                client: ClientRecord(
                  id: "c",
                  savedPrograms: [
                    SavedProgram(
                      id: "old",
                      name: "Back & Legs",
                      programDays: [
                        ProgramDay(
                          id: "old-c",
                          title: "Back & Legs",
                          exercises: [
                            _row(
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
                ),
                sessionData: const {},
                onSetChange: (_, _, _, _) {},
                dayId: "c",
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text("EZ-bar curl"), findsOneWidget);
    expect(find.text("Rest: 90s"), findsOneWidget);
    expect(find.textContaining("Time:"), findsNothing);
    expect(find.textContaining("Distance:"), findsNothing);
    expect(find.textContaining("Quad volume"), findsNothing);
  });
}
