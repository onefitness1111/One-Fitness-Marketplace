import "dart:convert";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/workout_log.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";

ClientRecord person(String id, {double lastWeight = 0}) => ClientRecord(
      id: id,
      workoutLogs: lastWeight == 0
          ? const []
          : [
              WorkoutLogEntry(
                id: "log-$id",
                date: "2026-11-01",
                programId: "p",
                programName: "Program",
                dayId: "day",
                dayTitle: "Day",
                exercises: [
                  LoggedExercise(
                    name: "Dumbbell incline bench press",
                    sets: [
                      LoggedSet(setNum: 1, completed: true, completedWeight: lastWeight, completedReps: 10),
                    ],
                  ),
                ],
              ),
            ],
    );

ExercisePrescription bench() => const ExercisePrescription(
      id: "ex-bench",
      exerciseId: "catalog-bench",
      name: "Dumbbell incline bench press",
      sets: 4,
      reps: 10,
    );

ExercisePrescription row() => const ExercisePrescription(
      id: "ex-row",
      exerciseId: "catalog-row",
      name: "Seated row",
      sets: 4,
      reps: 8,
    );

void main() {
  test("20 stays 20, and an older 2 cannot replace it", () {
    final store = LiveLogStore();
    final first = DateTime.utc(2026, 11, 18, 12, 0, 1);
    final second = DateTime.utc(2026, 11, 18, 12, 0, 2);
    store.remember(
      sessionId: "run",
      clientId: "marine",
      exerciseId: "catalog-bench",
      setIndex: 1,
      field: "weight",
      raw: "2",
      at: first,
    );
    store.remember(
      sessionId: "run",
      clientId: "marine",
      exerciseId: "catalog-bench",
      setIndex: 1,
      field: "weight",
      raw: "20",
      at: second,
    );
    store.remember(
      sessionId: "run",
      clientId: "marine",
      exerciseId: "catalog-bench",
      setIndex: 1,
      field: "weight",
      raw: "2",
      at: first,
    );
    expect(
      store.raw(sessionId: "run", clientId: "marine", exerciseId: "catalog-bench", setIndex: 1, field: "weight"),
      "20",
    );
    expect(liveLogWeight("20"), 20);
    expect(liveLogWeight("20.5"), 20.5);
  });

  test("two clients and two exercises do not share a value", () {
    final store = LiveLogStore();
    final at = DateTime.utc(2026, 11, 18);
    store.remember(
      sessionId: "run",
      clientId: "marine",
      exerciseId: "catalog-bench",
      setIndex: 1,
      field: "weight",
      raw: "20",
      at: at,
    );
    store.remember(
      sessionId: "run",
      clientId: "violet",
      exerciseId: "catalog-row",
      setIndex: 1,
      field: "weight",
      raw: "110",
      at: at,
    );
    expect(
      store.raw(sessionId: "run", clientId: "violet", exerciseId: "catalog-row", setIndex: 1, field: "weight"),
      "110",
    );
    expect(
      store.raw(sessionId: "run", clientId: "marine", exerciseId: "catalog-row", setIndex: 1, field: "weight"),
      isNull,
    );
    expect(
      store.raw(sessionId: "run", clientId: "violet", exerciseId: "catalog-bench", setIndex: 1, field: "weight"),
      isNull,
    );
  });

  test("last weight comes from that client's own history", () {
    final marine = person("marine", lastWeight: 20);
    final violet = person("violet", lastWeight: 110);
    expect(getLastSetData(marine, "Dumbbell incline bench press", 1, "day").weight, 20);
    expect(getLastSetData(violet, "Dumbbell incline bench press", 1, "day").weight, 110);
    expect(getLastSetData(marine, "Seated row", 1, "day").weight, 0);
  });

  testWidgets("leaving the grid and coming back restores the full number for that client only", (tester) async {
    final store = LiveLogStore();
    Future<void> pump(String clientId, ExercisePrescription exercise) {
      return tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ExerciseSetGrid(
                exercise: exercise,
                client: person(clientId),
                sessionData: const {},
                onSetChange: (_, _, _, _) {},
                dayId: "day",
                logStore: store,
                sessionId: "run",
                clientId: clientId,
              ),
            ),
          ),
        ),
      );
    }

    await pump("marine", bench());
    await tester.enterText(find.byType(TextField).at(4), "20");
    await tester.pump();
    expect(
      store.raw(sessionId: "run", clientId: "marine", exerciseId: "catalog-bench", setIndex: 1, field: "weight"),
      "20",
    );

    await pump("violet", row());
    expect(tester.widget<TextField>(find.byType(TextField).at(4)).controller!.text, isNot("20"));

    await pump("marine", bench());
    expect(tester.widget<TextField>(find.byType(TextField).at(4)).controller!.text, "20");
  });

  test("a saved exercise page is not restored on the next open", () async {
    final old = jsonEncode({
      "cells": [],
      "ui": {
        "clientId": "a",
        "slot": 540,
        "exercise": {"a": 2},
      },
    });
    String? saved;
    final store = LiveLogStore(
      persist: (encoded) async {
        saved = encoded;
      },
      loadRaw: () async => old,
    );
    await store.ensureLoaded();
    expect(store.openClientId, "a");
    expect(store.openSlot, 540);
    await store.flush();
    final ui = (jsonDecode(saved!) as Map)["ui"] as Map;
    expect(ui.containsKey("exercise"), isFalse, reason: "the next open must not resume an exercise page");
    expect(ui["clientId"], "a");
    expect(ui["slot"], 540);
    expect(ui.containsKey("sessions"), isFalse);
  });

  test("each live session keeps its own day and exercise, and ending drops it", () async {
    String? saved;
    final store = LiveLogStore(
      persist: (encoded) async => saved = encoded,
      loadRaw: () async => null,
    );
    store.rememberSessionPlace(
      key: "2026-12-15|480|coach|alex",
      clientId: "alex",
      programId: "prog-alex",
      dayId: "upper",
      exerciseIndex: 1,
      started: true,
    );
    store.rememberSessionPlace(
      key: "2026-12-15|1200|coach|blair",
      clientId: "blair",
      programId: "prog-blair",
      dayId: "lower",
      exerciseIndex: 0,
      started: false,
    );
    await store.flush();
    final again = LiveLogStore(
      persist: (encoded) async {},
      loadRaw: () async => saved,
    );
    await again.ensureLoaded();
    final alex = again.sessionPlace("2026-12-15|480|coach|alex");
    expect(alex?.started, isTrue);
    expect(alex?.dayId, "upper");
    expect(alex?.exerciseIndex, 1);
    expect(again.sessionPlace("2026-12-15|1200|coach|blair")?.started, isFalse);
    final ui = (jsonDecode(saved!) as Map)["ui"] as Map;
    expect(ui.containsKey("exercise"), isFalse);

    again.dropSessionPlaces(prefix: "2026-12-15|480|coach|");
    expect(again.sessionPlace("2026-12-15|480|coach|alex"), isNull);
    expect(again.sessionPlace("2026-12-15|1200|coach|blair")?.dayId, "lower");
  });

  test("adopting a session copies sets onto the stable id without a second value", () {
    final store = LiveLogStore();
    final older = DateTime.utc(2026, 12, 15, 12);
    final newer = DateTime.utc(2026, 12, 15, 12, 1);
    store.remember(
      sessionId: "run-am",
      clientId: "alex",
      exerciseId: "e0",
      setIndex: 1,
      field: "weight",
      raw: "100",
      at: older,
    );
    store.remember(
      sessionId: "2026-12-15|480|coach",
      clientId: "alex",
      exerciseId: "e0",
      setIndex: 1,
      field: "weight",
      raw: "135",
      at: newer,
    );
    store.adoptSession(from: "run-am", to: "2026-12-15|480|coach");
    expect(
      store.raw(sessionId: "2026-12-15|480|coach", clientId: "alex", exerciseId: "e0", setIndex: 1, field: "weight"),
      "135",
    );
    store.adoptSession(from: "run-am", to: "2026-12-15|480|other");
    expect(
      store.raw(sessionId: "2026-12-15|480|other", clientId: "alex", exerciseId: "e0", setIndex: 1, field: "weight"),
      "100",
    );
  });
}
