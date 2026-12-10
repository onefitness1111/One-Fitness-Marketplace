import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/rationale_queue.dart";
import "package:onefitness/data/models/exercise_prescription.dart";

void main() {
  test("a burst of edits to one exercise asks once, for the latest movement", () {
    fakeAsync((async) {
      final seen = <String>[];
      final queue = RationaleQueue(
        delay: const Duration(milliseconds: 300),
        ask: (request) async {
          seen.add(request.exerciseName);
          return "EZ-bar curl adds biceps work while the back is fresh.";
        },
      );
      String? shown;
      void send(String name) {
        queue.schedule(
          key: "slot",
          request: RationaleAsk(dayTitle: "Back & Biceps", exerciseName: name, neighbors: const ["Chin-up"]),
          onPending: () {},
          onSentence: (sentence) => shown = sentence,
        );
      }

      send("Curl");
      send("EZ-bar curl");
      async.elapse(const Duration(milliseconds: 299));
      expect(seen, isEmpty);
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(seen, ["EZ-bar curl"]);
      expect(shown, contains("biceps"));

      queue.schedule(
        key: "other",
        request: const RationaleAsk(dayTitle: "Back & Biceps", exerciseName: "Chin-up"),
        onPending: () {},
        onSentence: (_) {},
      );
      async.elapse(const Duration(milliseconds: 300));
      async.flushMicrotasks();
      expect(seen, ["EZ-bar curl", "Chin-up"]);
      queue.dispose();
    });
  });

  test("a failed or missing function shows no line and does not block", () {
    fakeAsync((async) {
      final queue = RationaleQueue(
        delay: const Duration(milliseconds: 10),
        ask: (_) async => throw Exception("not deployed"),
      );
      String? shown = "untouched";
      var finished = false;
      queue.schedule(
        key: "slot",
        request: const RationaleAsk(dayTitle: "Back", exerciseName: "EZ-bar curl"),
        onPending: () {},
        onSentence: (sentence) {
          shown = sentence;
          finished = true;
        },
      );
      async.elapse(const Duration(milliseconds: 10));
      async.flushMicrotasks();
      expect(finished, isTrue);
      expect(shown, isNull);
      queue.dispose();
    });
  });

  test("the sentence is stored on the exercise and the coach's notes stay", () {
    const exercise = ExercisePrescription(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      notes: "Pause at the bottom",
      notesByCoach: true,
      notesExerciseId: "ex-ez-bar-curl",
      notesExerciseName: "EZ-bar curl",
    );
    final next = withGeneratedRationale(exercise, "EZ-bar curl adds biceps work while the back is fresh.");
    expect(next.rationale, contains("biceps"));
    expect(next.rationaleExerciseId, "ex-ez-bar-curl");
    expect(next.rationaleExerciseName, "EZ-bar curl");
    expect(next.notes, "Pause at the bottom");
    expect(next.notesByCoach, isTrue);
    expect(next.rationaleByCoach, isFalse);
    expect(withGeneratedRationale(exercise, "  "), same(exercise));
  });

  test("a hand-edited cue is not replaced, and clearing it stays cleared", () {
    const exercise = ExercisePrescription(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      rationale: "Keep the elbows quiet.",
      rationaleByCoach: true,
    );
    expect(
      withGeneratedRationale(exercise, "EZ-bar curl adds biceps work while the back is fresh."),
      same(exercise),
    );
    final cleared = withCoachRationale(exercise, "  ");
    expect(cleared.rationale, isNull);
    expect(cleared.rationaleByCoach, isTrue);
    expect(withGeneratedRationale(cleared, "A new sentence."), same(cleared));

    const legacy = ExercisePrescription(
      id: "slot",
      name: "EZ-bar curl",
      exerciseId: "ex-ez-bar-curl",
      notes: "EZ-bar curl stays strict at the bottom.",
    );
    final claimed = withCoachRationale(legacy, "Keep the elbows quiet.");
    expect(claimed.rationale, "Keep the elbows quiet.");
    expect(claimed.notes, isNull);
    expect(claimed.rationaleByCoach, isTrue);
    final emptied = withCoachRationale(claimed, "");
    expect(emptied.rationale, isNull);
    expect(emptied.notes, isNull);
    expect(withGeneratedRationale(emptied, "Filled back in."), same(emptied));
  });
}
