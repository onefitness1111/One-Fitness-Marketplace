import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "rationale_queue.dart";

/// Swap the library exercise in one row, on one day.
///
/// The row keeps its id and its sets, reps, weight, and rest, so the editor
/// opens already filled with the numbers the old exercise used. A generated
/// reason is dropped, because it described the movement that left. The
/// coach's own notes stay. Other days, including a row for the same
/// movement, are left alone.
///
/// [swappedIn] marks a swap the person training made, so last weight comes
/// from every time they logged that exercise. A coach editing the program
/// leaves it off.
List<ProgramDay> exchangeExerciseOnDay({
  required List<ProgramDay> days,
  required String dayId,
  required String prescriptionId,
  required String name,
  required String exerciseId,
  String? group,
  bool swappedIn = false,
}) {
  return [
    for (final day in days)
      if (day.id != dayId)
        day
      else
        day.copyWith(
          exercises: [
            for (final exercise in day.exercises)
              if (exercise.id != prescriptionId)
                exercise
              else
                exercise.copyWith(
                  name: name,
                  exerciseId: exerciseId,
                  setExerciseId: true,
                  group: group,
                  setGroup: true,
                  boxingDrill: false,
                  swappedIn: swappedIn || exercise.swappedIn,
                ),
          ],
        ),
  ];
}

/// The client's own program after one swap.
///
/// [savedPrograms] is their copy. [programDays] is the live split on the
/// same record. The shared library is not part of this and is not changed.
class ClientProgramCopy {
  const ClientProgramCopy({
    required this.savedPrograms,
    required this.programDays,
    required this.changed,
  });

  final List<SavedProgram> savedPrograms;
  final List<ProgramDay> programDays;

  /// False when that row is missing, or it is already this exercise.
  final bool changed;
}

/// Puts [name] into the client's copy of the program, on [dayId] only.
///
/// The row keeps its sets, reps, and prescribed weight. Other programs and
/// other days stay as they are. A second swap to the same exercise does not
/// count as a change.
ClientProgramCopy adoptSwappedExercise({
  required List<SavedProgram> savedPrograms,
  required List<ProgramDay> programDays,
  required String programId,
  required String dayId,
  required String prescriptionId,
  required String name,
  required String exerciseId,
  String? group,
}) {
  final target = _programHolding(savedPrograms, programId: programId, dayId: dayId, prescriptionId: prescriptionId);
  final nextPrograms = [
    for (final program in savedPrograms)
      if (target != null && program.id == target.id)
        program.copyWith(
          programDays: exchangeExerciseOnDay(
            days: program.programDays,
            dayId: dayId,
            prescriptionId: prescriptionId,
            name: name,
            exerciseId: exerciseId,
            group: group,
            swappedIn: true,
          ),
        )
      else
        program,
  ];
  final live = _hasRow(programDays, dayId, prescriptionId);
  final nextDays = live
      ? exchangeExerciseOnDay(
          days: programDays,
          dayId: dayId,
          prescriptionId: prescriptionId,
          name: name,
          exerciseId: exerciseId,
          group: group,
          swappedIn: true,
        )
      : programDays;
  final afterSaved = target == null
      ? null
      : _rowOn(nextPrograms.firstWhere((program) => program.id == target.id).programDays, dayId, prescriptionId);
  final beforeSaved = target == null ? null : _rowOn(target.programDays, dayId, prescriptionId);
  return ClientProgramCopy(
    savedPrograms: nextPrograms,
    programDays: nextDays,
    changed: _differs(beforeSaved, afterSaved) || _differs(_rowOn(programDays, dayId, prescriptionId), _rowOn(nextDays, dayId, prescriptionId)),
  );
}

SavedProgram? _programHolding(
  List<SavedProgram> programs, {
  required String programId,
  required String dayId,
  required String prescriptionId,
}) {
  for (final program in programs) {
    if (program.id == programId && _hasRow(program.programDays, dayId, prescriptionId)) return program;
  }
  for (final program in programs) {
    if (program.status == "archived") continue;
    if (_hasRow(program.programDays, dayId, prescriptionId)) return program;
  }
  return null;
}

bool _hasRow(List<ProgramDay> days, String dayId, String prescriptionId) =>
    _rowOn(days, dayId, prescriptionId) != null;

ExercisePrescription? _rowOn(List<ProgramDay> days, String dayId, String prescriptionId) {
  for (final day in days) {
    if (day.id != dayId) continue;
    for (final exercise in day.exercises) {
      if (exercise.id == prescriptionId) return exercise;
    }
  }
  return null;
}

bool _differs(ExercisePrescription? before, ExercisePrescription? after) {
  if (identical(before, after)) return false;
  if (before == null || after == null) return true;
  return before.name != after.name ||
      before.exerciseId != after.exerciseId ||
      before.swappedIn != after.swappedIn ||
      before.group != after.group;
}

/// Writes a hand-edited cue onto the exercise, on the live split and on the
/// saved program that holds that row.
///
/// Other programs and other exercises stay as they are. The shared library
/// is not part of this. An empty [text] clears the line and still marks it
/// coach-set, so a later automatic sentence does not fill it back in.
ClientProgramCopy adoptExerciseRationale({
  required List<SavedProgram> savedPrograms,
  required List<ProgramDay> programDays,
  required String programId,
  required String dayId,
  required String prescriptionId,
  required String? text,
}) {
  List<ProgramDay> write(List<ProgramDay> days) => [
        for (final day in days)
          if (day.id != dayId)
            day
          else
            day.copyWith(
              exercises: [
                for (final exercise in day.exercises)
                  if (exercise.id != prescriptionId) exercise else withCoachRationale(exercise, text),
              ],
            ),
      ];

  final target = _programHolding(
    savedPrograms,
    programId: programId,
    dayId: dayId,
    prescriptionId: prescriptionId,
  );
  final nextPrograms = [
    for (final program in savedPrograms)
      if (target != null && program.id == target.id)
        program.copyWith(programDays: write(program.programDays))
      else
        program,
  ];
  final live = _hasRow(programDays, dayId, prescriptionId);
  final nextDays = live ? write(programDays) : programDays;
  final afterSaved = target == null
      ? null
      : _rowOn(nextPrograms.firstWhere((program) => program.id == target.id).programDays, dayId, prescriptionId);
  final beforeSaved = target == null ? null : _rowOn(target.programDays, dayId, prescriptionId);
  return ClientProgramCopy(
    savedPrograms: nextPrograms,
    programDays: nextDays,
    changed: _rationaleDiffers(beforeSaved, afterSaved) ||
        _rationaleDiffers(_rowOn(programDays, dayId, prescriptionId), _rowOn(nextDays, dayId, prescriptionId)),
  );
}

bool _rationaleDiffers(ExercisePrescription? before, ExercisePrescription? after) {
  if (identical(before, after)) return false;
  if (before == null || after == null) return true;
  return (before.rationale ?? "") != (after.rationale ?? "") ||
      before.rationaleByCoach != after.rationaleByCoach ||
      before.rationaleExerciseId != after.rationaleExerciseId ||
      before.rationaleExerciseName != after.rationaleExerciseName ||
      (before.notes ?? "") != (after.notes ?? "") ||
      before.notesByCoach != after.notesByCoach;
}
