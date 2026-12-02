import "../../data/models/exercise_prescription.dart";

/// Rounds already assigned on the day.
int roundsUsed(Iterable<ExercisePrescription> items) =>
    items.fold(0, (sum, item) => sum + (item.rounds ?? 0));

/// Shown when the drills would go past the program total.
/// "16/15 isn't allowed" is the line a coach should be able to read.
String roundsOverMessage({required int total, required int used}) =>
    "$used/$total isn't allowed. These add up to more rounds than this program has ($total). Lower a drill or raise the total.";

/// Null when [used] fits in [total].
String? roundsFitMessage({required int total, required int used}) {
  if (total < 1) return "Set the total rounds first.";
  if (used > total) return roundsOverMessage(total: total, used: used);
  return null;
}
