import "../../data/models/workout_log.dart";
import "../motion/pr_logic.dart";
import "workout_logging.dart";

/// Story image the client sends after a workout. 9:16, in pixels.
const storyCardWidth = 1080.0;
const storyCardHeight = 1920.0;

/// How many personal records the story lists before "+N more".
const storyPrLimit = 4;

/// Brightness slider. 1 leaves the photo unchanged.
const storyBrightnessMin = 0.45;
const storyBrightnessMax = 1.7;
const storyBrightnessDefault = 1.0;

/// Scale the capture so a card laid out at [laidOutWidth] exports at 1080px.
double storyExportPixelRatio(double laidOutWidth) {
  if (laidOutWidth <= 0) return 1;
  return storyCardWidth / laidOutWidth;
}

/// RGB scale matrix. 1 is the identity, so the photo keeps its colors.
List<double> storyBrightnessMatrix(double brightness) {
  final b = brightness.clamp(storyBrightnessMin, storyBrightnessMax);
  return <double>[
    b, 0, 0, 0, 0,
    0, b, 0, 0, 0,
    0, 0, b, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// "lb" unless the platform is set to kilograms. Numbers are not converted.
String storyWeightUnit(String raw) {
  final unit = raw.trim().toLowerCase();
  if (unit == "kg" || unit == "kgs" || unit == "kilogram" || unit == "kilograms") {
    return "kg";
  }
  return "lb";
}

/// Word after a weight on the card: "225 lbs" or "100 kg".
String storyUnitWord(String unit) => storyWeightUnit(unit) == "kg" ? "kg" : "lbs";

/// Label under the volume ring.
String storyVolumeLabel(String unit) =>
    storyWeightUnit(unit) == "kg" ? "Kg Lifted" : "Lbs Lifted";

/// Whole numbers stay whole. A tenth is kept. Thousands get commas.
String formatStoryNumber(double n) {
  final rounded = (n * 10).round() / 10;
  final whole = (rounded - rounded.roundToDouble()).abs() < 0.001;
  final negative = rounded < 0;
  final abs = negative ? -rounded : rounded;
  final body = whole ? abs.round().toString() : abs.toStringAsFixed(1);
  final dot = body.indexOf(".");
  final digits = dot == -1 ? body : body.substring(0, dot);
  final frac = dot == -1 ? "" : body.substring(dot);
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(",");
    grouped.write(digits[i]);
  }
  grouped.write(frac);
  return negative ? "-$grouped" : grouped.toString();
}

String storyWeightText(double weight, String unit) =>
    "${formatStoryNumber(weight)} ${storyUnitWord(unit)}";

/// A set the client marked done. Leftover numbers on an unfinished set
/// stay out of the story.
bool storySetCompleted(LoggedSet set) => set.completed;

class StoryPr {
  const StoryPr({required this.name, required this.weight});

  final String name;
  final double weight;
}

class SessionStory {
  const SessionStory({
    required this.title,
    required this.exercises,
    required this.sets,
    required this.volume,
    required this.unit,
    required this.prs,
  });

  final String title;
  final int exercises;
  final int sets;
  final double volume;

  /// "lb" or "kg". The figures are whatever the client logged.
  final String unit;
  final List<StoryPr> prs;

  List<StoryPr> get visiblePrs =>
      prs.length <= storyPrLimit ? prs : prs.sublist(0, storyPrLimit);

  int get hiddenPrCount {
    final extra = prs.length - storyPrLimit;
    return extra > 0 ? extra : 0;
  }

  String get volumeText => formatStoryNumber(volume);

  String get volumeLabel => storyVolumeLabel(unit);

  bool get hasPrs => prs.isNotEmpty;
}

/// Counts and personal records for one finished session.
///
/// Volume is weight times reps on completed sets. A personal record is the
/// heaviest completed weight that beats the best logged before this session,
/// the same comparison the live logger uses. The first time an exercise is
/// logged is not a record. Names, emails, phone numbers, and handles are
/// not part of this model.
SessionStory buildSessionStory({
  required WorkoutLogEntry log,
  List<WorkoutLogEntry> earlierLogs = const [],
  String weightUnit = "lb",
}) {
  final earlier = [
    for (final other in earlierLogs)
      if (_isBefore(other, log)) other,
  ];
  var exercises = 0;
  var sets = 0;
  var volume = 0.0;
  final prs = <StoryPr>[];
  final seen = <String>{};

  for (final exercise in log.exercises) {
    var didExercise = false;
    double? heaviest;
    for (final set in exercise.sets) {
      if (!storySetCompleted(set)) continue;
      didExercise = true;
      sets++;
      final reps = set.completedReps ?? 0;
      final weight = set.completedWeight ?? 0;
      if (reps > 0 && weight > 0) volume += reps * weight;
      if (weight > 0 && (heaviest == null || weight > heaviest)) heaviest = weight;
    }
    if (didExercise) exercises++;

    final key = exercise.name.trim().toLowerCase();
    if (key.isEmpty || heaviest == null || !seen.add(key)) continue;
    final prior = bestLoggedWeightNamed(earlier, exercise.name);
    if (!weightIsPersonalRecord(previousBest: prior, weight: heaviest)) continue;
    prs.add(StoryPr(name: exercise.name.trim(), weight: heaviest));
  }

  final dayTitle = log.dayTitle.trim();
  final programName = log.programName.trim();
  final title = dayTitle.isNotEmpty
      ? dayTitle
      : (programName.isNotEmpty ? programName : "Workout");

  return SessionStory(
    title: title,
    exercises: exercises,
    sets: sets,
    volume: volume,
    unit: storyWeightUnit(weightUnit),
    prs: prs,
  );
}

bool _isBefore(WorkoutLogEntry other, WorkoutLogEntry session) {
  if (other.id == session.id) return false;
  final otherDate = other.date.trim();
  final sessionDate = session.date.trim();
  if (otherDate.isNotEmpty && sessionDate.isNotEmpty && otherDate != sessionDate) {
    return otherDate.compareTo(sessionDate) < 0;
  }
  return _stamp(other).compareTo(_stamp(session)) < 0;
}

String _stamp(WorkoutLogEntry log) {
  final at = log.loggedAt?.trim();
  if (at != null && at.isNotEmpty) return at;
  return log.date;
}
