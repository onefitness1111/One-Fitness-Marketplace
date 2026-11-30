class LoggedWorkout {
  const LoggedWorkout({required this.id, required this.loggedAt, required this.didWork});

  final String id;
  final String loggedAt;
  final bool didWork;
}

class WorkoutCompleteDecision {
  const WorkoutCompleteDecision({required this.showId, required this.seen, required this.seeded});

  /// Null when nothing should be shown.
  final String? showId;

  /// The seen list to store.
  final List<String> seen;
  final bool seeded;
}

List<String> _workedIds(List<LoggedWorkout> logs) => [
  for (final log in logs)
    if (log.didWork && log.id.isNotEmpty) log.id,
];

/// On app open, remember every workout already on the record and show
/// nothing. A finished workout must not replay when the app is launched.
WorkoutCompleteDecision baselineWorkoutComplete({
  required List<LoggedWorkout> logs,
  required List<String>? storedSeen,
}) {
  final ids = _workedIds(logs);
  if (storedSeen == null) {
    return WorkoutCompleteDecision(showId: null, seen: ids, seeded: true);
  }
  final seen = <String>{...storedSeen, ...ids};
  return WorkoutCompleteDecision(
    showId: null,
    seen: seen.toList(),
    seeded: seen.length != storedSeen.length,
  );
}

/// After the launch baseline, a newly logged workout may show its summary
/// once, immediately. It is not shown again on a later open.
WorkoutCompleteDecision nextWorkoutComplete({
  required List<LoggedWorkout> logs,
  required List<String>? storedSeen,
}) {
  final worked = logs.where((l) => l.didWork && l.id.isNotEmpty).toList();
  if (storedSeen == null) {
    return WorkoutCompleteDecision(
      showId: null,
      seen: worked.map((l) => l.id).toList(),
      seeded: true,
    );
  }
  final seen = storedSeen.toSet();
  final pending = worked.where((l) => !seen.contains(l.id)).toList()
    ..sort((a, b) => b.loggedAt.compareTo(a.loggedAt));
  return WorkoutCompleteDecision(
    showId: pending.isEmpty ? null : pending.first.id,
    seen: storedSeen,
    seeded: false,
  );
}
