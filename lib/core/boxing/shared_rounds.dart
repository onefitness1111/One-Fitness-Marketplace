import "../../data/models/boxing_program.dart";
import "../../data/models/exercise_prescription.dart";
import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "boxing_session.dart";
import "boxing_timer_engine.dart";

/// The synthetic exercise the shared clock counts. Not a client's drill.
const sharedClockItemId = "shared-clock";

/// One drill on a client's boxing day, in program order.
class ClientDrillPlan {
  const ClientDrillPlan({
    required this.id,
    required this.name,
    required this.plannedRounds,
  });

  final String id;
  final String name;
  final int plannedRounds;
}

/// One client's drills for the shared session clock.
class ClientBoxingPlan {
  const ClientBoxingPlan({
    required this.clientId,
    required this.firstName,
    required this.programId,
    required this.programName,
    required this.day,
    required this.drills,
  });

  final String clientId;
  final String firstName;
  final String programId;
  final String programName;
  final ProgramDay day;
  final List<ClientDrillPlan> drills;

  int get plannedRounds => drills.fold(0, (sum, drill) => sum + drill.plannedRounds);

  /// The drill this client is on for [round] (1-based).
  /// Null when their programmed rounds are already used up.
  ClientDrillPlan? drillForRound(int round) {
    if (round < 1) return null;
    var cursor = round;
    for (final drill in drills) {
      if (cursor <= drill.plannedRounds) return drill;
      cursor -= drill.plannedRounds;
    }
    return null;
  }

  bool isDoneForRound(int round) => drillForRound(round) == null;
}

/// A clock-only day. Round length and the break come from [program].
/// Client drills are not on this day.
ProgramDay sharedClockDay(BoxingProgram program) {
  return ProgramDay(
    id: "shared-clock",
    title: "Session",
    boxing: program,
    exercises: [
      ExercisePrescription(id: sharedClockItemId, name: "Round", rounds: program.totalRounds),
    ],
  );
}

/// Shared rounds whose work clock ran out. A skipped round is not included.
int finishedSharedRounds(Map<String, int> completed) => completed[sharedClockItemId] ?? 0;

/// Each finished shared round adds one to the drill that client was on.
/// Rounds after their program ends add nothing.
Map<String, int> roundsCompletedFor(ClientBoxingPlan plan, int finishedRounds) {
  final counts = {for (final drill in plan.drills) drill.id: 0};
  final last = finishedRounds < 0 ? 0 : finishedRounds;
  for (var round = 1; round <= last; round++) {
    final drill = plan.drillForRound(round);
    if (drill == null) continue;
    counts[drill.id] = (counts[drill.id] ?? 0) + 1;
  }
  return counts;
}

/// The round the tiles should highlight.
/// A break highlights the upcoming round. When the clock is done, the
/// number sits past the last round so a finished program reads as done.
int highlightedRound({
  required BoxingPhase phase,
  required int stepIndex,
  required int stepCount,
}) {
  if (phase == BoxingPhase.done) return stepCount + 1;
  if (phase == BoxingPhase.breakTime) return stepIndex + 2;
  final round = stepIndex + 1;
  if (round < 1) return 1;
  return round;
}

/// Boxing plans for everyone in the slot who has drills.
/// [preferredDayId] picks the day for [activeClientId] when the coach
/// started the timer from a specific day. Everyone else uses their
/// boxing day. Order follows [seats], which is the booking order.
List<ClientBoxingPlan> boxingPlansForSession({
  required List<SessionBoxingSeat> seats,
  required String activeClientId,
  String? preferredDayId,
}) {
  final plans = <ClientBoxingPlan>[];
  for (final seat in seats) {
    final plan = planForSeat(
      seat,
      preferredDayId: seat.clientId == activeClientId ? preferredDayId : null,
    );
    if (plan != null) plans.add(plan);
  }
  return plans;
}

ClientBoxingPlan? planForSeat(SessionBoxingSeat seat, {String? preferredDayId}) {
  final programs = programsForCoachSession(seat.record);
  SavedProgram? program;
  ProgramDay? day;
  for (final candidateProgram in programs) {
    for (final candidate in candidateProgram.programDays) {
      if (candidate.boxing == null || expandBoxingSteps(candidate).isEmpty) continue;
      final matchesPreferred = preferredDayId != null && candidate.id == preferredDayId;
      if (matchesPreferred) {
        program = candidateProgram;
        day = candidate;
        break;
      }
      program ??= candidateProgram;
      day ??= candidate;
    }
    if (preferredDayId != null && day?.id == preferredDayId) break;
  }
  if (program == null || day == null) return null;
  final drills = [
    for (final item in day.exercises)
      if ((item.rounds ?? 0) > 0)
        ClientDrillPlan(id: item.id, name: item.name, plannedRounds: item.rounds!),
  ];
  if (drills.isEmpty) return null;
  final name = seat.firstName.trim();
  return ClientBoxingPlan(
    clientId: seat.clientId,
    firstName: name.isEmpty ? "Client" : name,
    programId: program.id,
    programName: program.name,
    day: day,
    drills: drills,
  );
}
