import "dart:math" as math;

import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";

/// Committed days from the intake answer. Missing or vague falls back to 3.
/// Capped at 6.
int committedDayCount(String? stated) {
  final match = RegExp(r"\d+").firstMatch(stated ?? "");
  final n = match == null ? null : int.tryParse(match.group(0)!);
  if (n == null || n < 1) return 3;
  return math.min(6, n);
}

/// Weekly pace of a monthly membership. Packages and a membership with no
/// sessions have no pace.
int? weeklyDaysFromMembership({required String? kind, required int? maxSessions}) {
  if (kind?.toLowerCase() != "membership") return null;
  if (maxSessions == null || maxSessions <= 0) return null;
  return maxSessions ~/ 4;
}

/// The higher of the intake answer and the membership pace, still capped at 6.
int resolveCommittedDays({required String? stated, required String? kind, required int? maxSessions}) {
  final intake = committedDayCount(stated);
  final fromMembership = weeklyDaysFromMembership(kind: kind, maxSessions: maxSessions);
  if (fromMembership == null) return intake;
  return math.min(6, math.max(intake, fromMembership));
}

int committedDayTotal(List<ProgramDay> days) => days.where((day) => !day.suggested).length;

int countedSuggestedDays(List<ProgramDay> days) =>
    days.where((day) => day.suggested && day.countsTowardFive).length;

/// Hidden on a safety stop. Shown when there is a suggested day, and shown
/// full once the client is already at 5 committed days.
bool showSuggestedMeter({
  required int committed,
  required bool hasSuggestedDays,
  required bool hardStop,
}) {
  if (hardStop) return false;
  if (committed >= 5) return true;
  return hasSuggestedDays;
}

enum MeterSegment { committed, suggested, empty }

/// Five segments. Committed days fill from the left. Suggested days take the
/// next segments. At 5 or more committed days the bar is full and solid.
List<MeterSegment> meterSegments({required int committed, required int suggested}) {
  final solid = committed >= 5 ? 5 : committed.clamp(0, 5);
  final gold = committed >= 5 ? 0 : suggested.clamp(0, 5 - solid);
  return [
    for (var i = 0; i < 5; i++)
      if (i < solid)
        MeterSegment.committed
      else if (i < solid + gold)
        MeterSegment.suggested
      else
        MeterSegment.empty,
  ];
}

String suggestedMeterLabel({required int committed, required int suggested}) {
  if (committed >= 5) return "$committed committed";
  final active = committed + suggested;
  return "$committed committed + $suggested suggested = $active active days";
}

String suggestedMeterDetail({required int committed, String? goalPhrase}) {
  if (committed >= 5) {
    return "You're at your active days. Anything else is optional.";
  }
  final goal = (goalPhrase == null || goalPhrase.trim().isEmpty) ? "reach your goal" : goalPhrase.trim();
  final unit = committed == 1 ? "day" : "days";
  return "You're committed to $committed $unit a week. These extra gym days are what it takes to $goal. They're optional. Your committed sessions always come first.";
}

String? suggestedEffortLine(ProgramDay day) {
  if (!day.suggested) return null;
  final parts = <String>[];
  if (day.minutes != null) parts.add("${day.minutes} min");
  final feel = switch (day.effort) {
    "easy" => "Easy (you can talk in full sentences)",
    "steady" => "Steady (you can talk, a few words at a time)",
    "hard" => "Hard (only a few words)",
    _ => null,
  };
  if (feel != null) parts.add(feel);
  if (parts.isEmpty) return null;
  return parts.join(" · ");
}

String coachDraftCount(SavedProgram program) {
  final committed = committedDayTotal(program.programDays);
  final suggested = countedSuggestedDays(program.programDays);
  final when = program.createdAt != null ? " · generated ${program.createdAt}" : "";
  if (program.suggestionsHidden || (suggested == 0 && committed < 5)) {
    return "$committed day split$when";
  }
  return "${suggestedMeterLabel(committed: committed, suggested: suggested)}$when";
}

class ProgramResize {
  const ProgramResize({required this.draft, required this.daysStillNeeded});

  /// A new draft. The program it was built from is not changed.
  final SavedProgram draft;

  /// Committed days the generator still has to write. Zero when every added
  /// day was a suggestion that could be promoted.
  final int daysStillNeeded;
}

bool _isLift(ProgramDay day) => day.suggestionType == "lift" || day.suggestionType == "practice_lift";

/// Promotes the top lift suggestions up to [targetDays] and saves that as a
/// draft. Day ids, exercises, and weights stay. A focus case does not promote
/// a lift; those days are left for the generator.
ProgramResize resizeProgramDraft({
  required SavedProgram active,
  required int targetDays,
  bool focusNamed = false,
  String? draftId,
}) {
  final current = committedDayTotal(active.programDays);
  final target = math.min(6, math.max(current, targetDays));
  final toAdd = target - current;
  final lifts = active.programDays.where((day) => day.suggested && _isLift(day)).toList()
    ..sort((a, b) => (a.priority ?? 99).compareTo(b.priority ?? 99));
  final promote = <String>{};
  var stillNeeded = toAdd;
  if (!focusNamed && toAdd > 0) {
    final take = math.min(lifts.length, toAdd);
    for (var i = 0; i < take; i++) {
      promote.add(lifts[i].id);
    }
    stillNeeded = toAdd - take;
  }
  final promoteSet = promote;
  final remaining = active.programDays.where((day) => day.suggested && !promoteSet.contains(day.id)).toList();
  final drop = <String>{};
  if (target >= 6) {
    drop.addAll(remaining.map((day) => day.id));
  } else {
    final maxCounted = target >= 5 ? 0 : 5 - target;
    final counted = remaining.where((day) => day.countsTowardFive).toList()
      ..sort((a, b) => (a.priority ?? 99).compareTo(b.priority ?? 99));
    for (var i = maxCounted; i < counted.length; i++) {
      drop.add(counted[i].id);
    }
    final extras = remaining.where((day) => !day.countsTowardFive).toList()
      ..sort((a, b) => (a.priority ?? 99).compareTo(b.priority ?? 99));
    if (target >= 4) {
      for (var i = 1; i < extras.length; i++) {
        drop.add(extras[i].id);
      }
    } else {
      drop.addAll(extras.map((day) => day.id));
    }
  }

  final next = <ProgramDay>[];
  for (final day in active.programDays) {
    if (drop.contains(day.id)) continue;
    next.add(promoteSet.contains(day.id) ? day.promoteToCommitted() : day);
  }
  final committed = committedDayTotal(next);
  final renamed = active.name.replaceAll(RegExp(r"\(\d+\)"), "($committed)");
  return ProgramResize(
    daysStillNeeded: stillNeeded,
    draft: SavedProgram(
      id: draftId ?? "${active.id}-draft",
      name: renamed,
      status: "draft",
      source: "ai",
      coachName: active.coachName,
      programDays: next,
      createdAt: active.createdAt,
      modifiedAt: active.modifiedAt,
      assignedClientId: active.assignedClientId,
      assignedClientName: active.assignedClientName,
      programNote: active.programNote,
      tips: active.tips,
      suggestedNote: active.suggestedNote,
      stepsNote: active.stepsNote,
      goalPhrase: active.goalPhrase,
      repGoalWarning: active.repGoalWarning,
      extra: active.extra,
    ),
  );
}
