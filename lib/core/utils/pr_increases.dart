import "../../data/models/workout_log.dart";
import "session_share.dart";

/// How many sets must beat the previous session before a lift counts.
const prSetMinimum = 3;

/// One exercise that went up against the previous time it was logged.
class PrLift {
  const PrLift({
    required this.name,
    required this.previousTop,
    required this.newWeight,
  });

  final String name;

  /// Heaviest completed working weight in the previous session.
  final double previousTop;

  /// Lightest of the sets that beat [previousTop]. Those sets are the
  /// weight the client actually repeated, so a single heavier top set
  /// does not become the number on the card.
  final double newWeight;

  String get line =>
      "$name ${formatShareWeight(previousTop)} -> ${formatShareWeight(newWeight)} lb";
}

/// A coach-logged session the client can share, when at least one lift
/// went up. Null when the newest log was not logged by a coach, or when
/// nothing cleared the three-set bar.
class CoachPrSession {
  const CoachPrSession(this.log, this.lifts);

  final WorkoutLogEntry log;
  final List<PrLift> lifts;
}

/// Increases on [session] versus each exercise's most recent earlier log.
///
/// An exercise counts only when at least [prSetMinimum] completed sets
/// this session are heavier than that earlier log's top working weight.
/// One or two heavier sets do not count. The weight shown is the lowest
/// of the sets that did beat it.
///
/// No earlier log, a bodyweight log, and a zero-weight log are skipped.
/// The first time an exercise is logged is not an increase.
List<PrLift> prIncreases({
  required WorkoutLogEntry session,
  required List<WorkoutLogEntry> logs,
}) {
  final earlier = [
    for (final log in logs)
      if (log.id != session.id && _isEarlier(log, session)) log,
  ]..sort((a, b) => _key(b).compareTo(_key(a)));

  final lifts = <PrLift>[];
  final seen = <String>{};
  for (final exercise in session.exercises) {
    final key = exercise.name.trim().toLowerCase();
    if (key.isEmpty || !seen.add(key)) continue;
    final top = _previousTop(earlier, key);
    if (top == null) continue;
    final qualifying = <double>[];
    for (final set in _setsNamed(session, key)) {
      final weight = _workingWeight(set);
      if (weight != null && weight > top) qualifying.add(weight);
    }
    if (qualifying.length < prSetMinimum) continue;
    var lowest = qualifying.first;
    for (final weight in qualifying.skip(1)) {
      if (weight < lowest) lowest = weight;
    }
    lifts.add(
      PrLift(name: exercise.name.trim(), previousTop: top, newWeight: lowest),
    );
  }
  return lifts;
}

/// The client's card. A session they logged themselves does not produce one,
/// and a coach session with no qualifying lifts does not either.
List<PrLift> visibleCoachPrs(
  WorkoutLogEntry session,
  List<WorkoutLogEntry> logs,
) {
  if (session.loggedBy != "coach") return const [];
  return prIncreases(session: session, logs: logs);
}

/// The newest log, when a coach wrote it and at least one lift went up.
CoachPrSession? newestCoachPr(List<WorkoutLogEntry> logs) {
  if (logs.isEmpty) return null;
  final sorted = [...logs]..sort((a, b) => _key(b).compareTo(_key(a)));
  final newest = sorted.first;
  final lifts = visibleCoachPrs(newest, logs);
  if (lifts.isEmpty) return null;
  return CoachPrSession(newest, lifts);
}

double? _previousTop(List<WorkoutLogEntry> newestFirst, String name) {
  for (final log in newestFirst) {
    final sets = _setsNamed(log, name);
    if (sets.isEmpty) continue;
    return _topWeight(sets);
  }
  return null;
}

double? _topWeight(List<LoggedSet> sets) {
  double? best;
  for (final set in sets) {
    final weight = _workingWeight(set);
    if (weight == null) continue;
    if (best == null || weight > best) best = weight;
  }
  return best;
}

/// A completed set with a real load. Bodyweight and empty plates are not
/// a working weight, so they cannot start or beat a comparison.
double? _workingWeight(LoggedSet set) {
  if (!set.completed) return null;
  final weight = set.completedWeight;
  if (weight == null || weight <= 0) return null;
  return weight;
}

List<LoggedSet> _setsNamed(WorkoutLogEntry log, String name) {
  final sets = <LoggedSet>[];
  for (final exercise in log.exercises) {
    if (exercise.name.trim().toLowerCase() != name) continue;
    sets.addAll(exercise.sets);
  }
  return sets;
}

bool _isEarlier(WorkoutLogEntry other, WorkoutLogEntry session) =>
    _key(other).compareTo(_key(session)) < 0;

String _key(WorkoutLogEntry log) => log.loggedAt ?? log.date;
