import "../../data/models/program_day.dart";

/// Swap the library exercise in one row, on one day.
///
/// The row keeps its id and its sets, reps, weight, and rest, so the editor
/// opens already filled with the numbers the old exercise used. A generated
/// reason is dropped, because it described the movement that left. The
/// coach's own notes stay. Other days, including a row for the same
/// movement, are left alone.
List<ProgramDay> exchangeExerciseOnDay({
  required List<ProgramDay> days,
  required String dayId,
  required String prescriptionId,
  required String name,
  required String exerciseId,
  String? group,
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
                ),
          ],
        ),
  ];
}
