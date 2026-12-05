import "boxing_program.dart";
import "exercise_prescription.dart";

/// Mirrors one entry in `savedProgram.programDays`.
class ProgramDay {
  const ProgramDay({
    required this.id,
    required this.title,
    this.exercises = const [],
    this.suggested = false,
    this.rationale,
    this.boxing,
    this.boxingPayload,
    this.boxingClocksUnset = false,
  });

  final String id;
  final String title;
  final List<ExercisePrescription> exercises;

  /// A suggested active day rather than a committed gym day.
  ///
  /// Committed days are what the client signed up for — their 2, 3 or 4
  /// strength sessions. Suggested days are optional movement and conditioning
  /// shown alongside them, so a client can see what reaching their goal
  /// actually takes without it changing what they committed to. They are
  /// shorter (30-45 minutes, often a single walk or run) and are always
  /// labelled, never silently mixed in with the committed sessions.
  ///
  /// Defaults to false, which is what every program written before suggested
  /// days existed correctly reads back as.
  final bool suggested;

  /// On a suggested day, one sentence on why it earns a place for this
  /// client's goal. Null on committed days.
  final String? rationale;

  /// Set when this day is a boxing program inside the client's existing
  /// split. Null on every ordinary gym day.
  final BoxingProgram? boxing;

  /// The boxing object as stored, including keys this build does not read
  /// (a later list of round blocks, for example). [boxing] is the round-count
  /// reading of the same object. Null on a gym day.
  final Map<String, dynamic>? boxingPayload;

  /// True when the round length and the break were saved blank. The typed
  /// clocks are then only placeholders so the day still counts as boxing.
  final bool boxingClocksUnset;

  bool get isBoxingDay => boxing != null || (boxingPayload != null && boxingPayload!.isNotEmpty);

  ProgramDay copyWith({
    String? title,
    List<ExercisePrescription>? exercises,
    BoxingProgram? boxing,
    bool clearBoxing = false,
    bool? boxingClocksUnset,
    Map<String, dynamic>? boxingPayload,
  }) {
    final replacingBoxing = clearBoxing || boxing != null;
    final Map<String, dynamic>? nextPayload;
    if (clearBoxing) {
      nextPayload = null;
    } else if (boxingPayload != null) {
      nextPayload = boxingPayload;
    } else if (boxing != null) {
      nextPayload = {...?this.boxingPayload, ...boxing.toJson()};
    } else {
      nextPayload = this.boxingPayload;
    }
    return ProgramDay(
      id: id,
      title: title ?? this.title,
      exercises: exercises ?? this.exercises,
      suggested: suggested,
      rationale: rationale,
      boxing: clearBoxing ? null : (boxing ?? this.boxing),
      boxingPayload: nextPayload,
      boxingClocksUnset: clearBoxing ? false : (boxingClocksUnset ?? (replacingBoxing ? false : this.boxingClocksUnset)),
    );
  }
}
