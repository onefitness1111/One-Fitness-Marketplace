import "dart:async";

import "../../data/models/exercise_prescription.dart";

/// What the coach just changed. The server writes one sentence and nothing else.
class RationaleAsk {
  const RationaleAsk({
    this.clientId,
    this.dayId,
    required this.dayTitle,
    this.exerciseId,
    required this.exerciseName,
    this.muscle,
    this.neighbors = const [],
  });

  final String? clientId;
  final String? dayId;
  final String dayTitle;
  final String? exerciseId;
  final String exerciseName;
  final String? muscle;
  final List<String> neighbors;

  Map<String, dynamic> toJson() => {
        if (clientId != null && clientId!.trim().isNotEmpty) "clientId": clientId!.trim(),
        if (dayId != null && dayId!.trim().isNotEmpty) "dayId": dayId!.trim(),
        "dayTitle": dayTitle,
        if (exerciseId != null && exerciseId!.trim().isNotEmpty) "exerciseId": exerciseId!.trim(),
        "exerciseName": exerciseName,
        if (muscle != null && muscle!.trim().isNotEmpty) "muscle": muscle!.trim(),
        "neighbors": [for (final name in neighbors) if (name.trim().isNotEmpty) name.trim()],
      };
}

/// Stores a generated sentence on the exercise it was written for.
/// The coach's own notes stay. A hand-edited cue stays too: once
/// [ExercisePrescription.rationaleByCoach] is set, this returns the same row.
ExercisePrescription withGeneratedRationale(ExercisePrescription exercise, String? sentence) {
  if (exercise.rationaleByCoach) return exercise;
  final text = sentence?.trim() ?? "";
  if (text.isEmpty) return exercise;
  return exercise.copyWith(
    setRationale: true,
    rationale: text,
    rationaleExerciseId: (exercise.exerciseId != null && exercise.exerciseId!.trim().isNotEmpty)
        ? exercise.exerciseId
        : exercise.id,
    rationaleExerciseName: exercise.name,
    rationaleByCoach: false,
  );
}

/// A coach or the owner wrote this cue, or cleared it on purpose.
/// Empty text removes the line and still marks the row so a later
/// automatic sentence cannot fill it back in. A leftover line that was
/// stored in notes, and was not typed as the coach's own note, is cleared
/// so it does not reappear once the cue is gone.
ExercisePrescription withCoachRationale(ExercisePrescription exercise, String? text) {
  final trimmed = text?.trim() ?? "";
  final sourceId = (exercise.exerciseId != null && exercise.exerciseId!.trim().isNotEmpty)
      ? exercise.exerciseId
      : exercise.id;
  final next = exercise.copyWith(
    setRationale: true,
    rationale: trimmed.isEmpty ? null : trimmed,
    rationaleExerciseId: trimmed.isEmpty ? null : sourceId,
    rationaleExerciseName: trimmed.isEmpty ? null : exercise.name,
    rationaleByCoach: true,
  );
  final leftover = exercise.notes?.trim() ?? "";
  if (exercise.notesByCoach || leftover.isEmpty) return next;
  return next.copyWith(setNotes: true, notes: null, notesByCoach: false);
}

/// One in-flight request per exercise. A quick series of edits to the same
/// row waits and sends only the latest. A failure returns null so the row
/// shows no line and saving is never blocked.
class RationaleQueue {
  RationaleQueue({
    required this.ask,
    this.delay = const Duration(milliseconds: 450),
  });

  final Future<String?> Function(RationaleAsk request) ask;
  final Duration delay;

  final Map<String, Timer> _timers = {};
  final Map<String, int> _generation = {};

  void schedule({
    required String key,
    required RationaleAsk request,
    required void Function() onPending,
    required void Function(String? sentence) onSentence,
  }) {
    _timers[key]?.cancel();
    final generation = (_generation[key] ?? 0) + 1;
    _generation[key] = generation;
    onPending();
    _timers[key] = Timer(delay, () async {
      String? sentence;
      try {
        sentence = await ask(request);
        final text = sentence?.trim() ?? "";
        sentence = text.isEmpty ? null : text;
      } catch (_) {
        sentence = null;
      }
      if (_generation[key] != generation) return;
      _timers.remove(key);
      onSentence(sentence);
    });
  }

  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
