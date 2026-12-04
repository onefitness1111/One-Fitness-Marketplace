import "../../data/models/client_record.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "../../data/models/workout_log.dart";

/// One person booked into the session the coach is running.
class SessionBoxingSeat {
  const SessionBoxingSeat({
    required this.clientId,
    required this.firstName,
    required this.record,
  });

  final String clientId;
  final String firstName;
  final ClientRecord record;
}

/// Same day, same date: opening the timer again updates this card.
String boxingLogId({required String date, required String dayId}) => "boxing-$date-$dayId";

bool workoutLogIsBoxing(WorkoutLogEntry log) => log.exercises.any((exercise) => exercise.roundsPlanned != null);

/// The lines a coach reads after a boxing timer, matching workout history.
List<String> boxingRoundLines(WorkoutLogEntry log) => [
      for (final exercise in log.exercises)
        if (exercise.roundsPlanned != null)
          "${exercise.name} — ${exercise.roundsCompleted ?? 0} of ${exercise.roundsPlanned} rounds",
    ];

/// The program the coach's Start Session should log against.
///
/// A boxing day is added on the Training tab, which writes the live split
/// (`programDays`). The session logger reads the client's existing saved
/// program. This folds boxing days into that program. It does not create
/// a second program. When nothing on the live split is boxing, the saved
/// programs are returned untouched.
List<SavedProgram> programsForCoachSession(ClientRecord client) {
  final liveBoxing = client.programDays.where((d) => d.boxing != null).toList();
  if (liveBoxing.isEmpty) {
    if (client.savedPrograms.every((p) => p.status == "active")) return client.savedPrograms;
    return client.savedPrograms.where((p) => p.status == "active").toList();
  }
  final saved = client.savedPrograms.where((p) => p.status == "active").toList();
  if (saved.isEmpty) {
    final days = client.programDays.isNotEmpty ? client.programDays : liveBoxing;
    return [
      SavedProgram(
        id: "stored-program",
        name: "Your program",
        status: "active",
        programDays: days,
      ),
    ];
  }
  final first = saved.first;
  final liveById = {for (final day in liveBoxing) day.id: day};
  final ordered = <ProgramDay>[];
  final seen = <String>{};
  for (final day in first.programDays) {
    ordered.add(liveById[day.id] ?? day);
    seen.add(day.id);
  }
  for (final day in liveBoxing) {
    if (seen.add(day.id)) ordered.add(day);
  }
  return [first.copyWith(programDays: ordered), ...saved.skip(1)];
}

/// A workout-history entry for the rounds that actually finished.
/// Skipping a round or ending mid-round does not count that round.
WorkoutLogEntry boxingSessionLog({
  required String id,
  required String date,
  required String programId,
  required String programName,
  required ProgramDay day,
  required Map<String, int> roundsCompleted,
  required String loggedBy,
  String? loggedByName,
  String? loggedAt,
  int? durationMin,
}) {
  return WorkoutLogEntry(
    id: id.isEmpty ? boxingLogId(date: date, dayId: day.id) : id,
    date: date,
    programId: programId,
    programName: programName,
    dayId: day.id,
    dayTitle: day.title,
    loggedAt: loggedAt,
    loggedBy: loggedBy,
    loggedByName: loggedByName,
    durationMin: durationMin,
    exercises: [
      for (final item in day.exercises)
        LoggedExercise(
          name: item.name,
          roundsPlanned: item.rounds ?? 0,
          roundsCompleted: roundsCompleted[item.id] ?? 0,
        ),
    ],
  );
}
