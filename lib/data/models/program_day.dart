import "boxing_program.dart";
import "exercise_prescription.dart";

/// Keys this build reads on a program day. Anything else is kept and written
/// back, so a newer field is not stripped when an older screen saves.
const kProgramDayKnownKeys = {
  "id",
  "title",
  "exercises",
  "kind",
  "rationale",
  "boxing",
  "suggestionType",
  "minutes",
  "effort",
  "priority",
  "startHere",
  "countsTowardFive",
};

/// Fields this build does not model, copied through on save.
Map<String, dynamic> unknownDayFields(Map json) {
  final extra = <String, dynamic>{};
  json.forEach((key, value) {
    final name = key.toString();
    if (!kProgramDayKnownKeys.contains(name)) extra[name] = value;
  });
  return extra;
}

int? dayJsonInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  final match = RegExp(r"\d+").firstMatch("$value");
  return match == null ? null : int.tryParse(match.group(0)!);
}

/// The known day fields, with any unknown keys underneath them.
Map<String, dynamic> programDayFieldsJson(ProgramDay day) => {
      ...day.extra,
      "id": day.id,
      "title": day.title,
      "kind": day.suggested ? "suggested" : "committed",
      if (day.suggested && day.rationale != null) "rationale": day.rationale,
      if (day.suggested && day.suggestionType != null) "suggestionType": day.suggestionType,
      if (day.suggested && day.minutes != null) "minutes": day.minutes,
      if (day.suggested && day.effort != null) "effort": day.effort,
      if (day.suggested && day.priority != null) "priority": day.priority,
      if (day.suggested && day.startHere) "startHere": true,
      if (day.suggested && !day.countsTowardFive) "countsTowardFive": false,
    };

/// Mirrors one entry in `savedProgram.programDays`.
class ProgramDay {
  const ProgramDay({
    required this.id,
    required this.title,
    this.exercises = const [],
    this.suggested = false,
    this.rationale,
    this.suggestionType,
    this.minutes,
    this.effort,
    this.priority,
    this.startHere = false,
    this.countsTowardFive = true,
    this.extra = const {},
    this.boxing,
    this.boxingPayload,
    this.boxingClocksUnset = false,
  });

  final String id;
  final String title;
  final List<ExercisePrescription> exercises;

  /// A suggested day rather than a committed gym day.
  ///
  /// Committed days are what the client signed up for. Suggested days are
  /// extra gym sessions that show what reaching the goal takes. They stay
  /// optional: skipping one never leaves the client behind on the week.
  final bool suggested;

  /// On a suggested day, one sentence on why it earns a place. Null once the
  /// day is committed.
  final String? rationale;

  /// lift, practice_lift, zone2, intervals, walk, mobility, or recovery_walk.
  /// Null on committed days and on suggested days written before this field.
  final String? suggestionType;

  /// Slot length in minutes. Null when the day was saved without one.
  final int? minutes;

  /// easy, steady, or hard. Null when the day was saved without one.
  final String? effort;

  /// 1 is the first suggestion to promote. Null on older days.
  final int? priority;

  /// The top suggestion, tagged so the client knows where to begin.
  final bool startHere;

  /// False on a light extra that does not fill a segment of the 5-day meter.
  /// Missing on older suggested days, which do count.
  final bool countsTowardFive;

  /// Keys this build does not read. Written back unchanged.
  final Map<String, dynamic> extra;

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

  bool get isLiftSlot => suggestionType == "lift" || suggestionType == "practice_lift";

  /// The same day, now committed. The id, exercises, and weights stay so
  /// logs and history keep pointing at it. The suggestion label comes off.
  ProgramDay promoteToCommitted() {
    return ProgramDay(
      id: id,
      title: title,
      exercises: exercises,
      suggested: false,
      extra: extra,
      boxing: boxing,
      boxingPayload: boxingPayload,
      boxingClocksUnset: boxingClocksUnset,
    );
  }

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
      suggestionType: suggestionType,
      minutes: minutes,
      effort: effort,
      priority: priority,
      startHere: startHere,
      countsTowardFive: countsTowardFive,
      extra: extra,
      boxing: clearBoxing ? null : (boxing ?? this.boxing),
      boxingPayload: nextPayload,
      boxingClocksUnset: clearBoxing ? false : (boxingClocksUnset ?? (replacingBoxing ? false : this.boxingClocksUnset)),
    );
  }
}
