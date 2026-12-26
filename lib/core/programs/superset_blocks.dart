import "../../data/models/exercise_prescription.dart";

/// One One-at-a-time step: a single exercise, or a consecutive superset.
class WorkoutStep {
  const WorkoutStep({required this.start, required this.end});

  /// First exercise index in this step, inclusive.
  final int start;

  /// Last exercise index in this step, inclusive.
  final int end;

  bool get isSuperset => end > start;

  int get length => end - start + 1;

  bool contains(int index) => index >= start && index <= end;
}

/// Trimmed superset id, or null when the row is not in a group.
///
/// Empty and whitespace ids are treated as no group, matching how a coach
/// leaves a standalone movement.
String? workoutSupersetId(ExercisePrescription exercise) {
  final id = exercise.supersetId?.trim() ?? "";
  return id.isEmpty ? null : id;
}

/// Consecutive exercises that share a non-empty [ExercisePrescription.supersetId]
/// become one step. A lone row with a unique id stays a normal single exercise.
/// The same id on rows that are not next to each other does not join them.
List<WorkoutStep> groupWorkoutSteps(List<ExercisePrescription> exercises) {
  final steps = <WorkoutStep>[];
  var i = 0;
  while (i < exercises.length) {
    final id = workoutSupersetId(exercises[i]);
    if (id == null) {
      steps.add(WorkoutStep(start: i, end: i));
      i++;
      continue;
    }
    var j = i + 1;
    while (j < exercises.length && workoutSupersetId(exercises[j]) == id) {
      j++;
    }
    if (j - i >= 2) {
      steps.add(WorkoutStep(start: i, end: j - 1));
    } else {
      steps.add(WorkoutStep(start: i, end: i));
    }
    i = j;
  }
  return steps;
}

/// Which step holds [exerciseIndex]. Out-of-range indexes clamp to the first
/// or last step so a shorter day cannot throw.
int workoutStepIndexForExercise(List<WorkoutStep> steps, int exerciseIndex) {
  if (steps.isEmpty) return 0;
  for (var s = 0; s < steps.length; s++) {
    if (steps[s].contains(exerciseIndex)) return s;
  }
  if (exerciseIndex < steps.first.start) return 0;
  return steps.length - 1;
}

/// Progress label above One at a time. Days with no supersets keep the
/// existing `EXERCISE n OF N` wording.
String workoutStepHeader({
  required WorkoutStep step,
  required int exerciseTotal,
}) {
  if (step.isSuperset) {
    return "EXERCISES ${step.start + 1}–${step.end + 1} OF $exerciseTotal";
  }
  return "EXERCISE ${step.start + 1} OF $exerciseTotal";
}

/// Subtle group label inside the superset container.
String workoutSupersetLabel(int exerciseCount) {
  return "SUPERSET · $exerciseCount EXERCISES";
}
