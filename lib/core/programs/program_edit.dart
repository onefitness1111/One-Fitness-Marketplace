import "../../data/models/program_day.dart";
import "../../data/models/saved_program.dart";
import "../utils/ai_visibility.dart";
import "client_tips.dart";

/// Who may change a client's workout program.
///
/// The same rule as the program builder: the owner always may, and a coach
/// may only when coaches are allowed to edit client workouts. A client is
/// not signed in as staff, so [trainerAuth] is empty and this is false.
bool mayEditClientWorkouts({
  required String? trainerAuth,
  required bool coachCanEditClientWorkouts,
}) {
  final auth = trainerAuth?.trim() ?? "";
  if (auth.isEmpty) return false;
  if (auth == "owner") return true;
  return coachCanEditClientWorkouts;
}

/// How a coach's edit lands on the client's current program.
///
/// Adding a day, removing a day, editing a day, an AI-draft review, and
/// Save program all go through here. The program keeps its id, on the client
/// record and on the library row it came from. A new id is minted only for
/// an explicit new program (Save as new, or the first save when the client
/// has none).
class ProgramWrite {
  const ProgramWrite({
    required this.programs,
    required this.days,
    this.updated,
    this.libraryUpdate,
    this.created = false,
    this.persistDays = false,
    this.persistPrograms = false,
  });

  final List<SavedProgram> programs;
  final List<ProgramDay> days;

  /// The program that changed. Null when the edit did not touch a saved program.
  final SavedProgram? updated;

  /// Library row to upsert, under its existing id. Null when the library
  /// should be left alone.
  final SavedProgram? libraryUpdate;

  final bool created;
  final bool persistDays;
  final bool persistPrograms;
}

/// A library template placed on a client without minting a second id.
class AssignedProgram {
  const AssignedProgram({
    required this.programs,
    required this.program,
    required this.created,
  });

  final List<SavedProgram> programs;
  final SavedProgram program;

  /// True only the first time this template is on the client.
  final bool created;
}

/// False when [next] is empty and the client already has days, unless the
/// coach confirmed Clear or deleted the program.
bool shouldWriteProgramDays({
  required bool existingNonEmpty,
  required List<ProgramDay> next,
  required bool allowEmpty,
}) {
  if (next.isNotEmpty || allowEmpty) return true;
  return !existingNonEmpty;
}

/// The program this edit belongs to.
///
/// [preferredId] is the one Review & Edit or Assign just opened, used when
/// it still matches the days on screen (or the screen is empty). Otherwise
/// the program whose days overlap the live split. With nothing on screen,
/// the active program the client already trains from.
SavedProgram? currentProgram({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
  String? preferredId,
}) {
  SavedProgram? preferred;
  if (preferredId != null && preferredId.isNotEmpty) {
    for (final program in programs) {
      if (program.id == preferredId) {
        preferred = program;
        break;
      }
    }
  }
  if (preferred != null && (liveDays.isEmpty || _sharedDays(preferred.programDays, liveDays) > 0)) {
    return preferred;
  }

  final editable = programs.where((program) => program.status != "archived").toList();
  if (editable.isEmpty) return null;

  if (liveDays.isNotEmpty) {
    SavedProgram? best;
    var bestRank = 0;
    for (final program in editable) {
      final shared = _sharedDays(program.programDays, liveDays);
      if (shared == 0) continue;
      final rank = (_exactDays(program.programDays, liveDays) ? 1000 : 0) + shared;
      if (rank > bestRank) {
        bestRank = rank;
        best = program;
      }
    }
    if (best != null) return best;
  }

  final active = editable.where((program) => program.status == "active").toList();
  if (active.isNotEmpty) return active.first;
  if (editable.length == 1) return editable.first;
  return null;
}

/// Puts [template] on the client. A second Assign of the same template
/// updates the copy the client already has.
AssignedProgram assignLibraryProgram({
  required List<SavedProgram> programs,
  required SavedProgram template,
  String? modifiedAt,
  String? clientId,
  String? clientName,
}) {
  final existing = _heldCopy(programs, template);
  if (existing != null) {
    // Load the copy the client already has. Its days stay, so Assign does
    // not fork a second program and does not throw away edits.
    final updated = existing.copyWith(
      status: "active",
      modifiedAt: modifiedAt,
      sourceLibraryId: template.id == existing.id ? existing.sourceLibraryId : template.id,
    );
    return AssignedProgram(
      programs: [for (final program in programs) program.id == existing.id ? updated : program],
      program: updated,
      created: false,
    );
  }
  final assigned = SavedProgram(
    id: template.id,
    name: template.name,
    status: "active",
    source: template.source,
    coachName: template.coachName,
    programDays: template.programDays,
    createdAt: template.createdAt ?? modifiedAt,
    modifiedAt: modifiedAt ?? template.modifiedAt,
    assignedClientId: clientId ?? template.assignedClientId,
    assignedClientName: clientName ?? template.assignedClientName,
    programNote: template.programNote,
    tips: template.tips,
    suggestedNote: template.suggestedNote,
    stepsNote: template.stepsNote,
    goalPhrase: template.goalPhrase,
    suggestionsHidden: template.suggestionsHidden,
    extra: template.extra,
    repGoalWarning: template.repGoalWarning,
    sourceLibraryId: template.id,
  );
  return AssignedProgram(
    programs: [...programs, assigned],
    program: assigned,
    created: true,
  );
}

/// Applies [nextDays] to the current program.
///
/// [createNew] is Save as new. [createIfMissing] is the Save button when the
/// client does not have a program yet. [publishLibrary] upserts a library
/// row when the program was not in the library; day edits leave the library
/// alone unless a row is already there. [explicitClear] is the confirmed
/// Clear of the live split and does not erase the saved program.
ProgramWrite applyProgramEdit({
  required List<SavedProgram> programs,
  required List<SavedProgram> library,
  required List<ProgramDay> previousDays,
  required List<ProgramDay> nextDays,
  String? preferredId,
  bool explicitClear = false,
  bool createNew = false,
  bool createIfMissing = false,
  bool publishLibrary = false,
  String? name,
  String? coachName,
  String? clientId,
  String? clientName,
  String? newId,
  String? modifiedAt,
  String? createdAt,
  String? sourceTemplateId,
  String? tips,
  bool updateTips = false,
}) {
  if (explicitClear) {
    return ProgramWrite(programs: programs, days: const [], persistDays: true);
  }

  if (nextDays.isEmpty && previousDays.isNotEmpty) {
    return ProgramWrite(programs: programs, days: previousDays);
  }

  final live = nextDays.isNotEmpty ? nextDays : previousDays;
  final current = createNew ? null : currentProgram(programs: programs, liveDays: live, preferredId: preferredId);
  final makeNew = createNew || (createIfMissing && current == null);

  if (!makeNew && current == null) {
    return ProgramWrite(programs: programs, days: nextDays, persistDays: true);
  }

  if (makeNew) {
    final id = (newId == null || newId.isEmpty) ? "program-${programs.length + 1}" : newId;
    final trimmed = name?.trim();
    final createdProgram = SavedProgram(
      id: id,
      name: (trimmed == null || trimmed.isEmpty) ? "Program" : trimmed,
      status: "active",
      coachName: coachName,
      programDays: nextDays,
      createdAt: createdAt ?? modifiedAt,
      modifiedAt: modifiedAt,
      assignedClientId: clientId,
      assignedClientName: clientName,
      sourceTemplateId: sourceTemplateId,
      tips: updateTips ? clientProgramTips(tips) : null,
    );
    return ProgramWrite(
      programs: [...programs, createdProgram],
      days: nextDays,
      updated: createdProgram,
      libraryUpdate: createdProgram,
      created: true,
      persistDays: true,
      persistPrograms: true,
    );
  }

  final stored = mergeProgramDays(existing: current!.programDays, edited: nextDays);
  final source = librarySource(program: current, library: library);
  final updated = current.copyWith(
    name: _named(name),
    programDays: stored,
    modifiedAt: modifiedAt,
    sourceLibraryId: source != null && source.id != current.id ? source.id : current.sourceLibraryId,
    tips: clientProgramTips(tips),
    updateTips: updateTips,
  );
  return ProgramWrite(
    programs: [for (final program in programs) program.id == updated.id ? updated : program],
    days: stored,
    updated: updated,
    libraryUpdate: _libraryWrite(source: source, updated: updated, publishLibrary: publishLibrary),
    persistDays: true,
    persistPrograms: true,
  );
}

/// The coach's list, folded onto the program they already have.
///
/// Shared day ids mean this is that program: additions, removals, and
/// edits replace its day list. A list that shares no day (a boxing day
/// added while the live split was empty) is appended, so the old days stay.
List<ProgramDay> mergeProgramDays({
  required List<ProgramDay> existing,
  required List<ProgramDay> edited,
}) {
  if (edited.isEmpty) return existing;
  if (existing.isEmpty) return edited;
  final existingIds = existing.map((day) => day.id).toSet();
  if (edited.every((day) => !existingIds.contains(day.id))) {
    return [...existing, ...edited];
  }
  return edited;
}

SavedProgram? librarySource({
  required SavedProgram program,
  required List<SavedProgram> library,
}) {
  for (final entry in library) {
    if (entry.id == program.id) return entry;
  }
  final sourceId = program.sourceLibraryId;
  if (sourceId != null) {
    for (final entry in library) {
      if (entry.id == sourceId) return entry;
    }
  }
  SavedProgram? best;
  var bestScore = 0;
  for (final entry in library) {
    if (!_sameProgram(entry.programDays, program.programDays)) continue;
    final score = _sharedDays(entry.programDays, program.programDays);
    if (score > bestScore) {
      bestScore = score;
      best = entry;
    }
  }
  return best;
}

/// True when [left] and [right] are the same split, including after a day
/// was added or removed. A single shared day is not enough.
bool _sameProgram(List<ProgramDay> left, List<ProgramDay> right) {
  final shared = _sharedDays(left, right);
  if (shared == 0) return false;
  if (shared == left.length || shared == right.length) return true;
  final larger = left.length > right.length ? left.length : right.length;
  return shared * 2 >= larger;
}

SavedProgram? _libraryWrite({
  required SavedProgram? source,
  required SavedProgram updated,
  required bool publishLibrary,
}) {
  // A client's assigned copy stays separate from the library template.
  // The library row changes only when that row itself is being edited, or
  // when the coach explicitly publishes.
  if (source != null) {
    if (source.id == updated.id) return updated;
    if (publishLibrary) {
      return source.copyWith(programDays: updated.programDays, modifiedAt: updated.modifiedAt);
    }
    return null;
  }
  if (publishLibrary) return updated;
  return null;
}

SavedProgram? _heldCopy(List<SavedProgram> programs, SavedProgram template) {
  for (final program in programs) {
    if (program.id == template.id || program.sourceLibraryId == template.id) return program;
  }
  if (template.programDays.isEmpty) return null;
  for (final program in programs) {
    if (program.status == "archived") continue;
    if (_exactDays(program.programDays, template.programDays)) return program;
  }
  return null;
}

String? _named(String? name) {
  final trimmed = name?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

int _sharedDays(List<ProgramDay> programDays, List<ProgramDay> liveDays) {
  if (programDays.isEmpty || liveDays.isEmpty) return 0;
  final liveIds = liveDays.map((day) => day.id).toSet();
  var count = 0;
  for (final day in programDays) {
    if (liveIds.contains(day.id)) count++;
  }
  return count;
}

bool _exactDays(List<ProgramDay> programDays, List<ProgramDay> liveDays) {
  if (programDays.length != liveDays.length || programDays.isEmpty) return false;
  final liveIds = liveDays.map((day) => day.id).toSet();
  return programDays.every((day) => liveIds.contains(day.id));
}

/// True when both lists are the same set of days, including two empty lists.
bool sameProgramDays(List<ProgramDay> a, List<ProgramDay> b) {
  if (a.isEmpty && b.isEmpty) return true;
  return _exactDays(a, b);
}

/// The one workout this client is on.
///
/// An active program whose days match the live split wins, so both Training
/// tabs stay on the same list. When an active program exists but its days
/// are a different set from the live split, that saved program is still the
/// one to show: the live split is a working copy (often a draft) and is not
/// what the client trains from. An empty live split does not hide an active
/// program. A live split that is still a draft is not borrowed onto an
/// empty active program. A live split with no active program is not returned.
SavedProgram? currentWorkoutProgram({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
}) {
  final activeWithDays = [
    for (final program in programs)
      if (program.status == "active" && program.programDays.isNotEmpty) program,
  ];
  if (liveDays.isNotEmpty) {
    for (final program in activeWithDays) {
      if (_exactDays(program.programDays, liveDays)) return program;
    }
  }
  if (activeWithDays.isNotEmpty) return activeWithDays.first;
  if (liveDays.isEmpty) return null;
  // The live split belongs to a draft. Do not hand those days to the client
  // by hanging them on an active program that has none of its own.
  if (programs.any((program) => program.status == "draft" && _exactDays(program.programDays, liveDays))) {
    return null;
  }
  for (final program in programs) {
    if (program.status == "active") return program.copyWith(programDays: liveDays);
  }
  return null;
}

/// Days a Training tab shows.
///
/// When [currentWorkoutProgram] returns a program, both the owner/coach tab
/// and the client tab use that program's saved days. That is the assignment.
/// If those days are a different set from the live split, the live split is
/// left off the card so the two tabs cannot disagree. With no assigned
/// program, the client sees nothing. The owner and coach still see the live
/// split, which may be a draft or unsaved work.
List<ProgramDay> visibleTrainingDays({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
  required bool forClient,
}) {
  final program = currentWorkoutProgram(programs: programs, liveDays: liveDays);
  if (program != null && program.programDays.isNotEmpty) return program.programDays;
  if (forClient) return const [];
  return liveDays;
}

/// The draft copied onto the live split, when no active program is that
/// split. Null when the client is already training from these days.
SavedProgram? liveDraftAwaitingApproval({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
}) {
  if (liveDays.isEmpty) return null;
  for (final program in programs) {
    if (program.status == "active" && program.programDays.isNotEmpty && _exactDays(program.programDays, liveDays)) {
      return null;
    }
  }
  for (final program in programs) {
    if (program.status == "draft" && _exactDays(program.programDays, liveDays)) return program;
  }
  return null;
}

/// "Assigned · current" on the program the client Training tab shows.
/// "Past" on every other saved program that is not still a draft.
const String kAssignedCurrentLabel = "Assigned · current";
const String kPastProgramLabel = "Past";

class ClientTrainingProgramLine {
  const ClientTrainingProgramLine({required this.program, required this.label});

  final SavedProgram program;
  final String label;

  bool get isCurrent => label == kAssignedCurrentLabel;
}

/// Every non-draft saved program for the Programs sub-tab.
///
/// The current line is the program [currentWorkoutProgram] returns, which
/// is the one the client trains from. Everything else is Past, the same
/// set the Training tab's Past programs section lists (drafts stay out).
List<ClientTrainingProgramLine> clientTrainingProgramLines({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
}) {
  final current = currentWorkoutProgram(programs: programs, liveDays: liveDays);
  final currentId = current != null && current.programDays.isNotEmpty ? current.id : null;
  final past = <ClientTrainingProgramLine>[];
  ClientTrainingProgramLine? currentLine;
  for (final program in programs) {
    if (program.status == "draft") continue;
    if (program.id == currentId) {
      currentLine = ClientTrainingProgramLine(program: program, label: kAssignedCurrentLabel);
    } else {
      past.add(ClientTrainingProgramLine(program: program, label: kPastProgramLabel));
    }
  }
  if (currentLine == null) return past;
  return [currentLine, ...past];
}

/// Booking day card. Same rule as the client Training tab: a saved draft
/// or an empty list is not an assigned program.
String assignedWorkoutBookingLine({
  required List<SavedProgram> programs,
  required List<ProgramDay> liveDays,
}) {
  final days = visibleTrainingDays(programs: programs, liveDays: liveDays, forClient: true);
  return days.isEmpty ? "No program assigned yet" : "View full plan";
}

/// Approve & Assign: the program is active, and a stored "AI (draft)"
/// author becomes "AI".
SavedProgram withApprovedLabel(SavedProgram program) => program.copyWith(
      status: "active",
      coachName: createdByAfterApproval(program.coachName),
      updateCoachName: true,
    );
