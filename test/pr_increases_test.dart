import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/utils/pr_increases.dart";
import "package:onefitness/data/models/workout_log.dart";

WorkoutLogEntry entry({
  required String id,
  required String date,
  required List<LoggedExercise> exercises,
  String loggedBy = "coach",
  String? loggedByName = "Coach Chris",
}) {
  return WorkoutLogEntry(
    id: id,
    date: date,
    loggedAt: "${date}T10:00:00",
    programId: "prog",
    programName: "Strength",
    dayId: "d1",
    dayTitle: "Day 1",
    loggedBy: loggedBy,
    loggedByName: loggedByName,
    exercises: exercises,
  );
}

LoggedExercise lift(
  String name,
  List<double?> weights, {
  List<bool>? completed,
}) {
  return LoggedExercise(
    name: name,
    sets: [
      for (var i = 0; i < weights.length; i++)
        LoggedSet(
          setNum: i + 1,
          completed: completed == null ? true : completed[i],
          completedReps: 8,
          completedWeight: weights[i],
        ),
    ],
  );
}

void main() {
  test(
    "three heavier sets count, and the new weight is the lightest of them",
    () {
      final older = entry(
        id: "old",
        date: "2026-11-01",
        exercises: [
          lift("Bench Press", [100]),
        ],
      );
      final previous = entry(
        id: "prev",
        date: "2026-11-08",
        exercises: [
          lift("Bench Press", [125, 135]),
        ],
      );
      final session = entry(
        id: "now",
        date: "2026-11-15",
        exercises: [
          lift("Bench Press", [150, 140, 160, 130]),
          lift("Squat", [200, 210]),
        ],
      );
      final lifts = prIncreases(
        session: session,
        logs: [older, previous, session],
      );
      expect(lifts, hasLength(1));
      expect(lifts.single.name, "Bench Press");
      expect(lifts.single.previousTop, 135);
      expect(lifts.single.newWeight, 140);
      expect(lifts.single.line, "Bench Press 135 -> 140 lb");
    },
  );

  test("two heavier sets do not count", () {
    final previous = entry(
      id: "prev",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [135]),
      ],
    );
    final session = entry(
      id: "now",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [150, 160, 170], completed: [true, true, false]),
      ],
    );
    expect(prIncreases(session: session, logs: [previous, session]), isEmpty);

    final twoDone = entry(
      id: "two",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [150, 160, 135]),
      ],
    );
    expect(prIncreases(session: twoDone, logs: [previous, twoDone]), isEmpty);
  });

  test("three or more sets at the same weight do not count", () {
    final previous = entry(
      id: "prev",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [135]),
      ],
    );
    final session = entry(
      id: "now",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [135, 135, 135, 135]),
      ],
    );
    expect(prIncreases(session: session, logs: [previous, session]), isEmpty);
  });

  test("a lighter session does not count", () {
    final previous = entry(
      id: "prev",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [135]),
      ],
    );
    final session = entry(
      id: "now",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [100, 110, 120]),
      ],
    );
    expect(prIncreases(session: session, logs: [previous, session]), isEmpty);
  });

  test("no prior log does not count", () {
    final session = entry(
      id: "now",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [145, 145, 145]),
      ],
    );
    expect(prIncreases(session: session, logs: [session]), isEmpty);
  });

  test("bodyweight and zero-weight sets do not count", () {
    final weighted = entry(
      id: "prev",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [135]),
      ],
    );
    final bodyweightNow = entry(
      id: "bw",
      date: "2026-11-15",
      exercises: [
        lift("Bench Press", [0, null, 0]),
      ],
    );
    expect(
      prIncreases(session: bodyweightNow, logs: [weighted, bodyweightNow]),
      isEmpty,
    );

    final bodyweightBefore = entry(
      id: "prev-bw",
      date: "2026-11-08",
      exercises: [
        lift("Pull-up", [null, 0, null]),
      ],
    );
    final loadedNow = entry(
      id: "now",
      date: "2026-11-15",
      exercises: [
        lift("Pull-up", [25, 25, 25]),
      ],
    );
    expect(
      prIncreases(session: loadedNow, logs: [bodyweightBefore, loadedNow]),
      isEmpty,
    );
  });

  test("a client-logged session does not show the coach PR card", () {
    final previous = entry(
      id: "prev",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [135]),
      ],
    );
    final session = entry(
      id: "now",
      date: "2026-11-15",
      loggedBy: "client",
      loggedByName: null,
      exercises: [
        lift("Bench Press", [145, 145, 145]),
      ],
    );
    final logs = [previous, session];
    expect(prIncreases(session: session, logs: logs), hasLength(1));
    expect(visibleCoachPrs(session, logs), isEmpty);
    expect(newestCoachPr(logs), isNull);
  });

  test("home shows the card only for the newest coach session", () {
    final previous = entry(
      id: "prev",
      date: "2026-11-01",
      exercises: [
        lift("Bench Press", [100]),
      ],
    );
    final coach = entry(
      id: "coach",
      date: "2026-11-08",
      exercises: [
        lift("Bench Press", [120, 125, 130]),
      ],
    );
    final laterSelf = entry(
      id: "self",
      date: "2026-11-15",
      loggedBy: "client",
      exercises: [
        lift("Bench Press", [140, 140, 140]),
      ],
    );
    expect(newestCoachPr([previous, coach]), isNotNull);
    expect(newestCoachPr([previous, coach, laterSelf]), isNull);
  });
}
