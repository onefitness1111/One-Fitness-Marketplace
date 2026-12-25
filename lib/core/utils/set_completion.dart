import "../../data/models/exercise_prescription.dart";
import "../../data/models/workout_log.dart";

/// How a prescribed movement is finished.
enum ExerciseLogKind { strength, bodyweight, timed, distance, boxing }

/// Classify a prescription. Boxing drills win, then timed, then distance.
/// A loaded lift is strength. An unloaded rep lift is bodyweight.
ExerciseLogKind exerciseLogKind(ExercisePrescription exercise) {
  if (exercise.boxingDrill || (exercise.rounds != null && exercise.rounds! > 0)) {
    return ExerciseLogKind.boxing;
  }
  final time = (exercise.time ?? "").trim();
  if (time.isNotEmpty) return ExerciseLogKind.timed;
  final distance = (exercise.distance ?? "").trim();
  if (distance.isNotEmpty) return ExerciseLogKind.distance;
  final weight = (exercise.weight ?? "").trim();
  if (weight.isEmpty) return ExerciseLogKind.bodyweight;
  return ExerciseLogKind.strength;
}

/// True when this set has a valid finished entry for [kind].
///
/// Empty boxes, a weight with no reps on a strength lift, and a typed
/// number that is not a real completion never count.
bool setIsValidCompletion({
  required ExerciseLogKind kind,
  int? reps,
  double? weight,
  String? time,
  String? distance,
  int? roundsCompleted,
}) {
  switch (kind) {
    case ExerciseLogKind.strength:
      return (reps ?? 0) > 0 && (weight ?? 0) > 0;
    case ExerciseLogKind.bodyweight:
      return (reps ?? 0) > 0;
    case ExerciseLogKind.timed:
      return _hasPositiveMeasure(time) || (reps ?? 0) > 0;
    case ExerciseLogKind.distance:
      return _hasPositiveMeasure(distance) || (reps ?? 0) > 0;
    case ExerciseLogKind.boxing:
      return (roundsCompleted ?? 0) > 0 || (reps ?? 0) > 0;
  }
}

/// A saved set is complete only when the stored values meet the same rule.
bool loggedSetIsValidCompletion(LoggedSet set, ExerciseLogKind kind) {
  return setIsValidCompletion(
    kind: kind,
    reps: set.completedReps,
    weight: set.completedWeight,
    time: set.completedTime,
    distance: set.completedDistance,
  );
}

/// Keep a previously completed weight when the new entry has none.
double? preservedCompletedWeight({
  required double? incoming,
  required double? previous,
}) {
  if (incoming != null && incoming > 0) return incoming;
  if (previous != null && previous > 0) return previous;
  return incoming;
}

bool _hasPositiveMeasure(String? raw) {
  if (raw == null) return false;
  final match = RegExp(r"\d+(?:\.\d+)?").firstMatch(raw.trim());
  if (match == null) return false;
  final value = double.tryParse(match.group(0)!);
  return value != null && value > 0;
}
