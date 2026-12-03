import "../../data/models/exercise_prescription.dart";

/// A catalog or peer movement, used only to tell whether a stored sentence
/// was written about this exercise or a different one.
class ExerciseLabel {
  const ExerciseLabel({required this.name, this.id, this.muscle});

  final String? id;
  final String name;
  final String? muscle;
}

/// What the logger may print under an exercise.
///
/// [rationale] is the generated reason, when it still belongs to this
/// movement. [coachNote] is the coach's own cue. They are never the same
/// string twice, and a generated line is never returned as [coachNote].
class ShownExerciseNote {
  const ShownExerciseNote({this.rationale, this.coachNote});

  final String? rationale;
  final String? coachNote;
}

/// Blank prescription text is "not set". The generator stores `""` for
/// time and distance on a lift that only has a rest interval.
bool prescriptionDetailSet(String? value) {
  final text = value?.trim();
  return text != null && text.isNotEmpty;
}

String? filledText(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty) return null;
  return text;
}

/// The italic line under one exercise, plus the coach's own cue if they
/// wrote one. A sentence whose stored exercise id or name does not match
/// this row is omitted. So is a leftover generated sentence that clearly
/// describes a different movement.
ShownExerciseNote shownExerciseNote({
  required ExercisePrescription exercise,
  String? muscle,
  List<ExercisePrescription> peers = const [],
  List<ExerciseLabel> catalog = const [],
}) {
  final resolvedMuscle = filledText(muscle) ?? filledText(exercise.group) ?? _catalogMuscle(exercise, catalog);
  final dedicated = filledText(exercise.rationale);
  String? rationale;
  if (dedicated != null &&
      _sourceMatches(
        sourceId: exercise.rationaleExerciseId,
        sourceName: exercise.rationaleExerciseName,
        exerciseId: exercise.exerciseId,
        exerciseName: exercise.name,
      )) {
    rationale = dedicated;
  }

  final notes = filledText(exercise.notes);
  String? coach;
  if (notes != null && notes != rationale) {
    if (exercise.notesByCoach) {
      if (_sourceMatches(
        sourceId: exercise.notesExerciseId,
        sourceName: exercise.notesExerciseName,
        exerciseId: exercise.exerciseId,
        exerciseName: exercise.name,
      )) {
        coach = notes;
      }
    } else if (dedicated == null) {
      final tagged = filledText(exercise.notesExerciseId) != null || filledText(exercise.notesExerciseName) != null;
      final belongs = tagged
          ? _sourceMatches(
              sourceId: exercise.notesExerciseId,
              sourceName: exercise.notesExerciseName,
              exerciseId: exercise.exerciseId,
              exerciseName: exercise.name,
            )
          : !legacyNoteBelongsElsewhere(
              note: notes,
              exerciseName: exercise.name,
              exerciseId: exercise.exerciseId,
              muscle: resolvedMuscle,
              peers: peers,
              catalog: catalog,
            );
      if (belongs) rationale = notes;
    }
  }
  return ShownExerciseNote(rationale: rationale, coachNote: coach);
}

/// True when [note] is still sitting on a row whose movement changed out
/// from under it. Used for programs saved before each sentence recorded
/// which exercise it was written for.
bool legacyNoteBelongsElsewhere({
  required String note,
  required String exerciseName,
  String? exerciseId,
  String? muscle,
  List<ExercisePrescription> peers = const [],
  List<ExerciseLabel> catalog = const [],
}) {
  if (_mentionsExercise(note, exerciseName, muscle)) return false;
  if (_leadingForeignMuscle(note, muscle)) return true;
  if (_namesADifferentExercise(note, exerciseName, catalog, peers)) return true;
  if (_peerOwnsSentence(note, exerciseName, exerciseId, muscle, peers)) return true;
  if (_onlyForeignMuscle(note, exerciseName, muscle)) return true;
  return false;
}

bool _sourceMatches({
  String? sourceId,
  String? sourceName,
  String? exerciseId,
  required String exerciseName,
}) {
  final id = filledText(sourceId);
  final name = filledText(sourceName);
  if (id == null && name == null) return true;
  if (id != null) {
    final current = filledText(exerciseId);
    if (current != null && current != id) return false;
    if (current == null && name == null) return false;
  }
  if (name != null && _norm(name) != _norm(exerciseName)) return false;
  return true;
}

bool _mentionsExercise(String note, String exerciseName, String? muscle) {
  if (_nameInNote(note, exerciseName)) return true;
  return _noteHasMuscle(note, muscle);
}

bool _nameInNote(String note, String name) {
  final normalizedNote = _norm(note);
  final normalizedName = _norm(name);
  if (normalizedName.length >= 4 && normalizedNote.contains(normalizedName)) return true;
  for (final phrase in _phrases(name)) {
    if (normalizedNote.contains(phrase)) return true;
  }
  return false;
}

bool _leadingForeignMuscle(String note, String? muscle) {
  final words = _norm(note).split(" ").where((word) => word.isNotEmpty).toList();
  if (words.length < 2) return false;
  const seconds = {
    "volume",
    "work",
    "emphasis",
    "priority",
    "strength",
    "hypertrophy",
    "isolation",
    "focus",
    "focused",
    "accessory",
    "accessories",
  };
  if (!seconds.contains(words[1])) return false;
  final lead = _muscleFamily(words[0]);
  if (lead == null) return false;
  return lead != _muscleFamily(muscle);
}

bool _namesADifferentExercise(
  String note,
  String exerciseName,
  List<ExerciseLabel> catalog,
  List<ExercisePrescription> peers,
) {
  final names = <String>[
    for (final item in catalog) item.name,
    for (final peer in peers) peer.name,
  ];
  for (final name in names) {
    if (_norm(name) == _norm(exerciseName)) continue;
    if (_nameInNote(note, name)) return true;
  }
  return false;
}

bool _peerOwnsSentence(
  String note,
  String exerciseName,
  String? exerciseId,
  String? muscle,
  List<ExercisePrescription> peers,
) {
  final mine = _norm(note);
  final myScore = _mentionScore(note, exerciseName, muscle);
  var best = 0;
  for (final peer in peers) {
    if (_sameMovement(peer, exerciseId, exerciseName)) continue;
    final peerNote = filledText(peer.notes) ?? filledText(peer.rationale);
    if (peerNote == null || _norm(peerNote) != mine) continue;
    final score = _mentionScore(peerNote, peer.name, peer.group);
    if (score > best) best = score;
  }
  return best > myScore;
}

bool _onlyForeignMuscle(String note, String exerciseName, String? muscle) {
  if (_formCue(note)) return false;
  if (_nameInNote(note, exerciseName) || _noteHasMuscle(note, muscle)) return false;
  final families = <String>{};
  for (final word in _norm(note).split(" ")) {
    final family = _muscleFamily(word);
    if (family != null) families.add(family);
  }
  final mine = _muscleFamily(muscle);
  if (mine != null) families.remove(mine);
  return families.length == 1;
}

bool _formCue(String note) {
  final padded = " ${_norm(note)} ";
  const marks = [
    " keep ",
    " dont ",
    " do not ",
    " brace ",
    " pause ",
    " squeeze ",
    " control ",
    " drive ",
    " hinge ",
    " tuck ",
    " slow ",
    " lowering ",
    " elbow ",
    " wrist ",
    " spine ",
    " ribs ",
    " exhale ",
    " inhale ",
    " tempo ",
    " stay ",
  ];
  return marks.any(padded.contains);
}

int _mentionScore(String note, String name, String? muscle) {
  var score = 0;
  final normalizedNote = _norm(note);
  final normalizedName = _norm(name);
  if (normalizedName.length >= 4 && normalizedNote.contains(normalizedName)) score += 10;
  for (final phrase in _phrases(name)) {
    if (normalizedNote.contains(phrase)) score += 8;
  }
  if (_noteHasMuscle(note, muscle)) score += 5;
  return score;
}

bool _noteHasMuscle(String note, String? muscle) {
  final family = _muscleFamily(muscle);
  if (family == null) return false;
  for (final word in _norm(note).split(" ")) {
    if (_muscleFamily(word) == family) return true;
  }
  return false;
}

bool _sameMovement(ExercisePrescription peer, String? exerciseId, String exerciseName) {
  final id = filledText(exerciseId);
  final peerId = filledText(peer.exerciseId);
  if (id != null && peerId != null) return id == peerId;
  return _norm(peer.name) == _norm(exerciseName);
}

String? _catalogMuscle(ExercisePrescription exercise, List<ExerciseLabel> catalog) {
  for (final item in catalog) {
    final id = filledText(exercise.exerciseId);
    if (id != null && item.id == id) return filledText(item.muscle);
    if (_norm(item.name) == _norm(exercise.name)) return filledText(item.muscle);
  }
  return null;
}

const _generic = {
  "a",
  "an",
  "the",
  "of",
  "and",
  "with",
  "bar",
  "dumbbell",
  "barbell",
  "cable",
  "machine",
  "db",
  "seated",
  "incline",
  "decline",
  "flat",
  "grip",
  "single",
  "arm",
  "low",
  "high",
  "mid",
  "foot",
  "supported",
  "neutral",
  "close",
  "wide",
  "one",
  "two",
  "standing",
  "lying",
  "bent",
  "over",
  "assisted",
};

List<String> _phrases(String name) {
  final parts = _norm(name).split(" ").where((word) => word.isNotEmpty).toList();
  final out = <String>[];
  final full = parts.join(" ");
  if (full.length >= 8) out.add(full);
  for (var i = 0; i < parts.length - 1; i++) {
    final a = parts[i];
    final b = parts[i + 1];
    if (_generic.contains(a) && _generic.contains(b)) continue;
    if (_generic.contains(a) && b.length < 4) continue;
    if (_generic.contains(b) && a.length < 4) continue;
    final phrase = "$a $b";
    if (phrase.length >= 6) out.add(phrase);
  }
  return out;
}

String? _muscleFamily(String? raw) {
  if (raw == null) return null;
  const map = {
    "quad": "quads",
    "quads": "quads",
    "quadricep": "quads",
    "quadriceps": "quads",
    "hamstring": "hamstrings",
    "hamstrings": "hamstrings",
    "glute": "glutes",
    "glutes": "glutes",
    "chest": "chest",
    "pec": "chest",
    "pecs": "chest",
    "pectoral": "chest",
    "back": "back",
    "lat": "back",
    "lats": "back",
    "bicep": "biceps",
    "biceps": "biceps",
    "tricep": "triceps",
    "triceps": "triceps",
    "shoulder": "shoulders",
    "shoulders": "shoulders",
    "delt": "shoulders",
    "delts": "shoulders",
    "deltoid": "shoulders",
    "trap": "traps",
    "traps": "traps",
    "trapezius": "traps",
    "core": "core",
    "ab": "core",
    "abs": "core",
    "calf": "calves",
    "calves": "calves",
  };
  for (final word in _norm(raw).split(" ")) {
    final family = map[word];
    if (family != null) return family;
  }
  return null;
}

String _norm(String value) =>
    value.toLowerCase().replaceAll("'", "").replaceAll(RegExp(r"[^a-z0-9]+"), " ").trim();
