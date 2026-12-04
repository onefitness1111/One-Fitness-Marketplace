import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "../../data/models/workout_log.dart";
import "../programs/exercise_rationale.dart";
import "date_utils.dart";
import "workout_logging.dart";

/// How many exercises the share image lists before it says "+N more".
const sessionShareVisibleExercises = 8;

/// Whole pounds stay whole. A half pound stays one decimal.
String formatShareWeight(double n) {
  final rounded = (n * 10).round() / 10;
  if ((rounded - rounded.roundToDouble()).abs() < 0.001) {
    return rounded.round().toString();
  }
  return rounded.toStringAsFixed(1);
}

/// The first word of a client's name. The rest of the name stays off the card.
String? shareFirstName(String? full) {
  final parts = (full ?? "")
      .trim()
      .split(RegExp(r"\s+"))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  return parts.first;
}

/// A coach's public first name. "Coach Chris" becomes "Chris". A title
/// with no name after it is left off the card.
String? coachShareFirstName(String? loggedByName) {
  final parts = (loggedByName ?? "")
      .trim()
      .split(RegExp(r"\s+"))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return null;
  if (parts.first.toLowerCase() == "coach") {
    if (parts.length < 2) return null;
    return parts[1];
  }
  return parts.first;
}

/// Minutes between opening a session and saving it. Under a minute is
/// treated as not logged, so the card does not claim a duration.
int? loggedDurationMinutes(DateTime? start, [DateTime? end]) {
  if (start == null) return null;
  final minutes = (end ?? DateTime.now()).difference(start).inMinutes;
  if (minutes < 1) return null;
  return minutes;
}

class SessionShareSet {
  const SessionShareSet({required this.setNum, this.reps, this.weight});

  final int setNum;
  final int? reps;
  final double? weight;

  String get line {
    final load = weight;
    final done = reps;
    if (load != null && load > 0 && done != null) {
      return "Set $setNum  ${formatShareWeight(load)} lb × $done";
    }
    if (load != null && load > 0) {
      return "Set $setNum  ${formatShareWeight(load)} lb";
    }
    if (done != null) return "Set $setNum  $done reps";
    return "Set $setNum";
  }
}

class SessionShareExercise {
  const SessionShareExercise({
    required this.name,
    this.sets = const [],
    this.time,
    this.distance,
    this.roundsPlanned,
    this.roundsCompleted,
  });

  final String name;
  final List<SessionShareSet> sets;
  final String? time;
  final String? distance;
  final int? roundsPlanned;
  final int? roundsCompleted;

  String? get roundsLine {
    if (roundsPlanned == null) return null;
    final done = roundsCompleted ?? 0;
    final rounds = roundsPlanned == 1 ? "round" : "rounds";
    return "$done of $roundsPlanned $rounds";
  }
}

class SessionShareModel {
  const SessionShareModel({
    required this.title,
    required this.dateLabel,
    required this.exercises,
    required this.volume,
    required this.setCount,
    required this.roundCount,
    this.clientFirstName,
    this.coachFirstName,
    this.durationMin,
  });

  final String title;
  final String dateLabel;
  final String? clientFirstName;
  final String? coachFirstName;
  final List<SessionShareExercise> exercises;
  final double volume;
  final int setCount;
  final int roundCount;
  final int? durationMin;

  List<SessionShareExercise> get visible {
    if (exercises.length <= sessionShareVisibleExercises) return exercises;
    return exercises.sublist(0, sessionShareVisibleExercises);
  }

  int get hiddenCount {
    final extra = exercises.length - sessionShareVisibleExercises;
    return extra > 0 ? extra : 0;
  }

  String get summary {
    final parts = <String>[];
    if (setCount == 1) {
      parts.add("1 set");
    } else if (setCount > 0) {
      parts.add("$setCount sets");
    }
    if (volume > 0) parts.add("${formatShareWeight(volume)} lb");
    if (roundCount == 1) {
      parts.add("1 round");
    } else if (roundCount > 0) {
      parts.add("$roundCount rounds");
    }
    return parts.join(" · ");
  }

  String? get durationLabel {
    final minutes = durationMin;
    if (minutes == null || minutes < 1) return null;
    return minutes == 1 ? "1 min" : "$minutes min";
  }
}

/// The card for one saved session. Names are reduced to a first name.
/// Time and distance come from the program day when that exercise still
/// has them. Exercises with nothing completed are left off.
SessionShareModel buildSessionShare({
  required WorkoutLogEntry log,
  List<SavedProgram> programs = const [],
  String? clientName,
}) {
  final exercises = <SessionShareExercise>[];
  var setCount = 0;
  var rounds = 0;
  for (final exercise in log.exercises) {
    final sets = <SessionShareSet>[
      for (final set in exercise.sets)
        if (set.completed)
          SessionShareSet(
            setNum: set.setNum,
            reps: set.completedReps,
            weight: set.completedWeight,
          ),
    ];
    final hasRounds = exercise.roundsPlanned != null;
    if (sets.isEmpty && !hasRounds) continue;
    setCount += sets.length;
    if (hasRounds) rounds += exercise.roundsCompleted ?? 0;
    final prescribed = _prescription(programs, log, exercise.name);
    final name = exercise.name.trim();
    exercises.add(
      SessionShareExercise(
        name: name.isEmpty ? "Exercise" : name,
        sets: sets,
        time: filledText(prescribed?.time),
        distance: filledText(prescribed?.distance),
        roundsPlanned: exercise.roundsPlanned,
        roundsCompleted: exercise.roundsCompleted,
      ),
    );
  }

  final dayTitle = log.dayTitle.trim();
  final programName = log.programName.trim();
  final title = dayTitle.isNotEmpty
      ? dayTitle
      : (programName.isNotEmpty ? programName : "Workout");
  final minutes = log.durationMin;
  return SessionShareModel(
    title: title,
    dateLabel: _dateLabel(log.date),
    clientFirstName: shareFirstName(clientName),
    coachFirstName: log.loggedBy == "coach"
        ? coachShareFirstName(log.loggedByName)
        : null,
    exercises: exercises,
    volume: sessionVolume(log),
    setCount: setCount,
    roundCount: rounds,
    durationMin: minutes != null && minutes > 0 ? minutes : null,
  );
}

ExercisePrescription? _prescription(
  List<SavedProgram> programs,
  WorkoutLogEntry log,
  String exerciseName,
) {
  final want = exerciseName.trim().toLowerCase();
  if (want.isEmpty) return null;
  final day = _day(programs, log);
  if (day == null) return null;
  for (final exercise in day.exercises) {
    if (exercise.name.trim().toLowerCase() == want) return exercise;
  }
  return null;
}

ProgramDay? _day(List<SavedProgram> programs, WorkoutLogEntry log) {
  ProgramDay? fallback;
  for (final program in programs) {
    for (final day in program.programDays) {
      if (day.id != log.dayId) continue;
      if (program.id == log.programId) return day;
      fallback ??= day;
    }
  }
  return fallback;
}

String _dateLabel(String iso) {
  if (iso.trim().isEmpty) return "";
  try {
    return niceDate(iso);
  } catch (_) {
    return iso;
  }
}
