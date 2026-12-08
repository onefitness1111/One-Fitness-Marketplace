import "program_day.dart";

/// Mirrors one entry in `client.savedPrograms`.
class SavedProgram {
  const SavedProgram({
    required this.id,
    required this.name,
    this.status = "active",
    this.source,
    this.coachName,
    this.programDays = const [],
    this.createdAt,
    this.modifiedAt,
    this.assignedClientId,
    this.assignedClientName,
    this.programNote,
    this.suggestedNote,
    this.repGoalWarning,
    this.sourceLibraryId,
    this.sourceTemplateId,
  });

  final String id;
  final String name;
  final String status; // "draft" | "active" | "archived"

  /// "ai" | "coach" | null — mirrors NutritionProgramEntry's own `source`.
  /// Null for anything saved before this field existed.
  final String? source;

  /// Holds the coach's display *name*, not a user id — a naming quirk
  /// carried over verbatim from SaveProgramDialog.jsx's `createdBy` field.
  final String? coachName;
  final List<ProgramDay> programDays;
  final String? createdAt;
  final String? modifiedAt;
  final String? assignedClientId;
  final String? assignedClientName;

  /// On an AI draft, why a program with no stated focus muscle could not
  /// train every major muscle group twice. Written by
  /// generate-ai-workout-program only when that tradeoff was forced; null
  /// otherwise. A stated focus (those muscles twice, everything else once)
  /// does not produce this note.
  final String? programNote;

  /// On an AI draft, why this client got the number of suggested days they
  /// did — including, importantly, why they got none. The count is decided by
  /// a fixed ladder (goal demand capped by a recovery budget), so a coach
  /// looking at a program with no suggested days can read the reason rather
  /// than assume the generator forgot.
  final String? suggestedNote;

  /// Set when most rep-based exercises sit outside the range for this
  /// client's goal. Shown on the draft review card. The exercises are left
  /// as written; the reviewer decides.
  final String? repGoalWarning;

  /// Programs-library row this program was assigned from, when that row's id
  /// is not [id]. Edits update that row in place instead of inserting another.
  final String? sourceLibraryId;

  /// Structure template this program was copied from. The copy does not
  /// share days with that template, and editing one does not write the other.
  /// Null on programs that were not started from a template.
  final String? sourceTemplateId;

  SavedProgram copyWith({
    String? name,
    String? status,
    List<ProgramDay>? programDays,
    String? modifiedAt,
    String? sourceLibraryId,
    String? sourceTemplateId,
  }) =>
      SavedProgram(
        id: id,
        name: name ?? this.name,
        status: status ?? this.status,
        source: source,
        coachName: coachName,
        programDays: programDays ?? this.programDays,
        createdAt: createdAt,
        modifiedAt: modifiedAt ?? this.modifiedAt,
        assignedClientId: assignedClientId,
        assignedClientName: assignedClientName,
        programNote: programNote,
        suggestedNote: suggestedNote,
        repGoalWarning: repGoalWarning,
        sourceLibraryId: sourceLibraryId ?? this.sourceLibraryId,
        sourceTemplateId: sourceTemplateId ?? this.sourceTemplateId,
      );
}
