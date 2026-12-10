/// One exercise row inside a ProgramDay — mirrors the `exercise` shape used
/// by ExerciseSetGrid.jsx (sets/reps/weight are the coach's PRESCRIPTION;
/// actual performance is logged separately in WorkoutLogEntry).
class ExercisePrescription {
  const ExercisePrescription({
    required this.id,
    required this.name,
    this.exerciseId,
    this.group,
    this.sets = 3,
    this.reps = 0,
    this.weight,
    this.time,
    this.distance,
    this.rest,
    this.notes,
    this.notesByCoach = false,
    this.notesExerciseId,
    this.notesExerciseName,
    this.rationale,
    this.rationaleExerciseId,
    this.rationaleExerciseName,
    this.rationaleByCoach = false,
    this.laterality = "bilateral",
    this.supersetId,
    this.clientNoteText,
    this.clientNoteAt,
    this.rounds,
    this.boxingDrill = false,
    this.swappedIn = false,
  });

  final String id;
  final String name;
  final String? exerciseId; // links back to the exercise catalog, null for a free-typed custom entry
  final String? group;
  final int sets;
  final int reps;
  final String? weight;
  final String? time;
  final String? distance;
  final String? rest;

  /// Coach's own cue. Distinct from [rationale] and from the client's
  /// [clientNoteText]. A generated line must never be written here.
  final String? notes;

  /// True once a coach typed [notes] themselves. Those words stay when the
  /// movement changes; a generated sentence does not.
  final bool notesByCoach;

  /// The exercise [notes] were written for, when a coach has claimed them.
  final String? notesExerciseId;
  final String? notesExerciseName;

  /// Short reason this movement is in the day. Travels on this object.
  /// Cleared when the movement is replaced or renamed. Hidden when
  /// [rationaleExerciseId] or [rationaleExerciseName] names a different
  /// exercise than the one this row currently is.
  final String? rationale;
  final String? rationaleExerciseId;
  final String? rationaleExerciseName;

  /// True once a coach or the owner typed [rationale] themselves, including
  /// when they cleared it. Automatic note writing leaves that row alone.
  /// Replacing the movement drops the flag with the old sentence.
  final bool rationaleByCoach;

  final String laterality; // "bilateral" | "unilateral"
  final String? supersetId; // shared id links consecutive exercises into a superset
  final String? clientNoteText;
  final String? clientNoteAt;

  /// How many rounds of the day's boxing program this drill or exercise
  /// takes. Null on an ordinary gym row.
  final int? rounds;

  /// True when this row was picked from the boxing drill library.
  final bool boxingDrill;

  /// The person training replaced the original exercise with this one.
  /// Last weight and reps then come from every time they logged this
  /// exercise, in any program. A row the coach wrote stays tied to this day.
  final bool swappedIn;

  ExercisePrescription copyWith({
    String? name,
    String? exerciseId,
    bool setExerciseId = false,
    String? group,
    bool setGroup = false,
    int? sets,
    int? reps,
    String? weight,
    bool setWeight = false,
    String? time,
    String? distance,
    String? rest,
    bool setRest = false,
    String? notes,
    bool setNotes = false,
    bool clearNotes = false,
    bool? notesByCoach,
    String? notesExerciseId,
    String? notesExerciseName,
    bool setNotesSource = false,
    String? rationale,
    String? rationaleExerciseId,
    String? rationaleExerciseName,
    bool? rationaleByCoach,
    bool setRationale = false,
    bool clearRationale = false,
    String? laterality,
    String? supersetId,
    bool clearSupersetId = false,
    String? clientNoteText,
    String? clientNoteAt,
    bool clearClientNote = false,
    int? rounds,
    bool? boxingDrill,
    bool? swappedIn,
  }) {
    final nextName = name ?? this.name;
    final nextExerciseId = setExerciseId ? exerciseId : this.exerciseId;
    final identityChanged = _norm(nextName) != _norm(this.name) ||
        (setExerciseId && nextExerciseId != this.exerciseId);
    // A generated sentence belongs to the movement it was written for.
    // Replacing or renaming the row drops it unless the caller is storing
    // a new one for the movement it just became.
    final dropRationale = clearRationale || (identityChanged && !setRationale);
    // Notes the coach did not write were the generated line stored in the
    // same field. They leave with the old movement. The coach's own cue stays.
    final dropLegacyNotes = clearNotes || (identityChanged && !this.notesByCoach && !setNotes);
    final nextNotesByCoach = dropLegacyNotes ? false : (notesByCoach ?? this.notesByCoach);
    final String? nextNotes = dropLegacyNotes
        ? null
        : (setNotes ? notes : (notes ?? this.notes));
    final String? nextNotesId;
    final String? nextNotesName;
    if (!nextNotesByCoach || nextNotes == null) {
      nextNotesId = null;
      nextNotesName = null;
    } else if (setNotesSource) {
      nextNotesId = notesExerciseId;
      nextNotesName = notesExerciseName;
    } else if (identityChanged) {
      nextNotesId = nextExerciseId ?? id;
      nextNotesName = nextName;
    } else {
      nextNotesId = this.notesExerciseId;
      nextNotesName = this.notesExerciseName;
    }

    return ExercisePrescription(
      id: id,
      name: nextName,
      exerciseId: nextExerciseId,
      group: setGroup ? group : this.group,
      sets: sets ?? this.sets,
      reps: reps ?? this.reps,
      weight: setWeight ? weight : (weight ?? this.weight),
      time: time ?? this.time,
      distance: distance ?? this.distance,
      rest: setRest ? rest : (rest ?? this.rest),
      notes: nextNotes,
      notesByCoach: nextNotesByCoach && nextNotes != null,
      notesExerciseId: nextNotesId,
      notesExerciseName: nextNotesName,
      rationale: dropRationale ? null : (setRationale ? rationale : this.rationale),
      rationaleExerciseId: dropRationale ? null : (setRationale ? rationaleExerciseId : this.rationaleExerciseId),
      rationaleExerciseName: dropRationale ? null : (setRationale ? rationaleExerciseName : this.rationaleExerciseName),
      rationaleByCoach: dropRationale ? false : (setRationale ? (rationaleByCoach ?? this.rationaleByCoach) : this.rationaleByCoach),
      laterality: laterality ?? this.laterality,
      supersetId: clearSupersetId ? null : (supersetId ?? this.supersetId),
      clientNoteText: clearClientNote ? null : (clientNoteText ?? this.clientNoteText),
      clientNoteAt: clearClientNote ? null : (clientNoteAt ?? this.clientNoteAt),
      rounds: rounds ?? this.rounds,
      boxingDrill: boxingDrill ?? this.boxingDrill,
      swappedIn: swappedIn ?? this.swappedIn,
    );
  }
}

String _norm(String value) => value.trim().toLowerCase();
