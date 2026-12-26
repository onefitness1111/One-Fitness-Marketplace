import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/exchange_exercise.dart";
import "package:onefitness/core/programs/superset_blocks.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";

ExercisePrescription _ex(String id, {String? supersetId}) {
  return ExercisePrescription(id: id, name: id, sets: 3, reps: 8, supersetId: supersetId);
}

void main() {
  test("consecutive matching ids form one step; singles stay singles", () {
    final steps = groupWorkoutSteps([
      _ex("a"),
      _ex("b", supersetId: "ss-1"),
      _ex("c", supersetId: "ss-1"),
      _ex("d"),
    ]);
    expect(steps, hasLength(3));
    expect(steps[0].start, 0);
    expect(steps[0].isSuperset, isFalse);
    expect(steps[1].start, 1);
    expect(steps[1].end, 2);
    expect(steps[1].isSuperset, isTrue);
    expect(steps[2].start, 3);
    expect(workoutStepHeader(step: steps[0], exerciseTotal: 4), "EXERCISE 1 OF 4");
    expect(workoutStepHeader(step: steps[1], exerciseTotal: 4), "EXERCISES 2–3 OF 4");
    expect(workoutSupersetLabel(2), "SUPERSET · 2 EXERCISES");
  });

  test("a three-exercise triset is one step", () {
    final steps = groupWorkoutSteps([
      _ex("a", supersetId: "tri"),
      _ex("b", supersetId: "tri"),
      _ex("c", supersetId: "tri"),
    ]);
    expect(steps, hasLength(1));
    expect(steps.single.length, 3);
    expect(workoutStepHeader(step: steps.single, exerciseTotal: 3), "EXERCISES 1–3 OF 3");
    expect(workoutSupersetLabel(3), "SUPERSET · 3 EXERCISES");
  });

  test("null, empty, and whitespace superset ids are not groups", () {
    final steps = groupWorkoutSteps([
      _ex("a"),
      _ex("b", supersetId: ""),
      _ex("c", supersetId: "   "),
      _ex("d", supersetId: "ss"),
      _ex("e", supersetId: "ss"),
    ]);
    expect(steps.map((s) => (s.start, s.end)).toList(), [(0, 0), (1, 1), (2, 2), (3, 4)]);
  });

  test("a single orphaned superset id renders as a normal exercise", () {
    final steps = groupWorkoutSteps([
      _ex("a", supersetId: "lonely"),
      _ex("b"),
    ]);
    expect(steps, hasLength(2));
    expect(steps[0].isSuperset, isFalse);
    expect(workoutStepHeader(step: steps[0], exerciseTotal: 2), "EXERCISE 1 OF 2");
  });

  test("the same id on non-consecutive rows does not join them", () {
    final steps = groupWorkoutSteps([
      _ex("a", supersetId: "ss"),
      _ex("b"),
      _ex("c", supersetId: "ss"),
    ]);
    expect(steps, hasLength(3));
    expect(steps.every((s) => !s.isSuperset), isTrue);
  });

  test("focus inside a block maps to that step", () {
    final steps = groupWorkoutSteps([
      _ex("a"),
      _ex("b", supersetId: "ss"),
      _ex("c", supersetId: "ss"),
      _ex("d"),
    ]);
    expect(workoutStepIndexForExercise(steps, 0), 0);
    expect(workoutStepIndexForExercise(steps, 1), 1);
    expect(workoutStepIndexForExercise(steps, 2), 1);
    expect(workoutStepIndexForExercise(steps, 3), 2);
    expect(workoutStepIndexForExercise(steps, 99), 2);
  });

  test("swapping a movement keeps the row's superset id", () {
    const day = ProgramDay(
      id: "day",
      title: "Push",
      exercises: [
        ExercisePrescription(id: "a1", name: "Curl", sets: 3, reps: 10, supersetId: "ss-1"),
        ExercisePrescription(id: "a2", name: "Pushdown", sets: 3, reps: 12, supersetId: "ss-1"),
      ],
    );
    final next = exchangeExerciseOnDay(
      days: const [day],
      dayId: "day",
      prescriptionId: "a1",
      name: "Hammer Curl",
      exerciseId: "hammer",
      group: "Biceps",
      swappedIn: true,
    );
    expect(next.single.exercises[0].name, "Hammer Curl");
    expect(next.single.exercises[0].supersetId, "ss-1");
    expect(next.single.exercises[1].supersetId, "ss-1");
    expect(groupWorkoutSteps(next.single.exercises).single.isSuperset, isTrue);
  });
}
