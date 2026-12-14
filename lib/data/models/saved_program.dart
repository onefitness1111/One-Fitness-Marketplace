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
    this.stepsNote,
    this.goalPhrase,
    this.suggestionsHidden = false,
    this.extra = const {},
    this.repGoalWarning,
    this.sourceLibraryId,
    this.sourceTemplateId,
    this.tips,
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

  /// Why this client got the suggested days they did, including why they got
  /// none. Shown on the owner's draft card.
  final String? suggestedNote;

  /// Daily steps recommendation. Not tracked. Null when a safety stop added
  /// no suggestions, and on programs saved before this field existed.
  final String? stepsNote;

  /// Short goal phrase for the client line under the meter, such as
  /// "build muscle". Null on older programs.
  final String? goalPhrase;

  /// True when a safety stop added no suggested days. The client meter stays
  /// hidden. A full week with no gap is not this flag.
  final bool suggestionsHidden;

  /// Keys this build does not read. Written back unchanged.
  final Map<String, dynamic> extra;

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

  /// Hand-written tips the client sees. Separate from any coach-only note.
  /// Null when the coach left it blank.
  final String? tips;

  SavedProgram copyWith({
    String? name,
    String? status,
    List<ProgramDay>? programDays,
    String? modifiedAt,
    String? sourceLibraryId,
    String? sourceTemplateId,
    String? coachName,
    bool updateCoachName = false,
    String? tips,
    bool updateTips = false,
  }) =>
      SavedProgram(
        id: id,
        name: name ?? this.name,
        status: status ?? this.status,
        source: source,
        coachName: updateCoachName ? coachName : this.coachName,
        programDays: programDays ?? this.programDays,
        createdAt: createdAt,
        modifiedAt: modifiedAt ?? this.modifiedAt,
        assignedClientId: assignedClientId,
        assignedClientName: assignedClientName,
        programNote: programNote,
        suggestedNote: suggestedNote,
        stepsNote: stepsNote,
        goalPhrase: goalPhrase,
        suggestionsHidden: suggestionsHidden,
        extra: extra,
        repGoalWarning: repGoalWarning,
        sourceLibraryId: sourceLibraryId ?? this.sourceLibraryId,
        sourceTemplateId: sourceTemplateId ?? this.sourceTemplateId,
        tips: updateTips ? tips : this.tips,
      );
}
