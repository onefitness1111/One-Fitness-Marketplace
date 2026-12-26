import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/live_log/live_log_store.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/widgets/tap_highlight.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/client/plans/exercise_set_grid.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:onefitness/features/shared/workout_full_list.dart";
import "package:shared_preferences/shared_preferences.dart";

ClientRecord _person(
  String id, {
  required List<ExercisePrescription> exercises,
  List<ProgramDay>? extraDays,
}) {
  return ClientRecord(
    id: id,
    savedPrograms: [
      SavedProgram(
        id: "prog-$id",
        name: "Strength",
        status: "active",
        programDays: [
          ProgramDay(id: "day-$id", title: "Push", exercises: exercises),
          ...?extraDays,
        ],
      ),
    ],
  );
}

const _pairDay = [
  ExercisePrescription(id: "e1", name: "Bench Press", sets: 3, reps: 8),
  ExercisePrescription(id: "e2", name: "Curl", sets: 3, reps: 10, supersetId: "ss-1"),
  ExercisePrescription(id: "e3", name: "Pushdown", sets: 3, reps: 12, supersetId: "ss-1"),
  ExercisePrescription(id: "e4", name: "Plank", sets: 3, reps: 1),
];

void main() {
  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  for (final loggedBy in ["client", "coach"]) {
    testWidgets("a 2-exercise superset is one One at a time step for $loggedBy", (tester) async {
      await _open(tester, loggedBy: loggedBy, exercises: _pairDay);
      expect(find.text("EXERCISE 1 OF 4"), findsOneWidget);
      expect(find.text("Bench Press"), findsOneWidget);
      expect(find.byKey(const Key("workout-superset-block")), findsNothing);

      await _next(tester);
      expect(find.text("EXERCISES 2–3 OF 4"), findsOneWidget);
      expect(find.text("SUPERSET · 2 EXERCISES"), findsOneWidget);
      expect(find.byKey(const Key("workout-superset-block")), findsOneWidget);
      expect(find.text("Curl"), findsOneWidget);
      expect(find.text("Pushdown"), findsOneWidget);
      expect(find.text("Bench Press"), findsNothing);
      expect(find.byType(ExerciseSetGrid), findsNWidgets(2));

      await _next(tester);
      expect(find.text("EXERCISE 4 OF 4"), findsOneWidget);
      expect(find.text("Plank"), findsOneWidget);
      expect(find.byKey(const Key("workout-superset-block")), findsNothing);

      await _previous(tester);
      expect(find.text("EXERCISES 2–3 OF 4"), findsOneWidget);
      expect(find.text("Curl"), findsOneWidget);
      expect(find.text("Pushdown"), findsOneWidget);
    });
  }

  testWidgets("a 3-exercise triset stays on one screen", (tester) async {
    await _open(
      tester,
      loggedBy: "client",
      exercises: const [
        ExercisePrescription(id: "t1", name: "Fly", sets: 3, reps: 12, supersetId: "tri"),
        ExercisePrescription(id: "t2", name: "Raise", sets: 3, reps: 12, supersetId: "tri"),
        ExercisePrescription(id: "t3", name: "Push-up", sets: 3, reps: 15, supersetId: "tri"),
      ],
    );
    expect(find.text("EXERCISES 1–3 OF 3"), findsOneWidget);
    expect(find.text("SUPERSET · 3 EXERCISES"), findsOneWidget);
    expect(find.text("Fly"), findsOneWidget);
    expect(find.text("Raise"), findsOneWidget);
    expect(find.text("Push-up"), findsOneWidget);
    expect(find.byType(ExerciseSetGrid), findsNWidgets(3));
    final next = tester.widget<ElevatedButton>(
      find.ancestor(of: find.text("Next"), matching: find.byType(ElevatedButton)),
    );
    expect(next.onPressed, isNull);
    final previous = tester.widget<OutlinedButton>(
      find.ancestor(of: find.text("Previous"), matching: find.byType(OutlinedButton)),
    );
    expect(previous.onPressed, isNull);
  });

  testWidgets("an orphaned single superset id is a normal exercise", (tester) async {
    await _open(
      tester,
      loggedBy: "coach",
      exercises: const [
        ExercisePrescription(id: "o1", name: "Solo Move", sets: 3, reps: 8, supersetId: "lonely"),
        ExercisePrescription(id: "o2", name: "Next Move", sets: 3, reps: 8),
      ],
    );
    expect(find.text("EXERCISE 1 OF 2"), findsOneWidget);
    expect(find.text("Solo Move"), findsOneWidget);
    expect(find.byKey(const Key("workout-superset-block")), findsNothing);
    expect(find.textContaining("SUPERSET"), findsNothing);

    await tester.tap(find.text("Full list"));
    await _settle(tester);
    expect(find.byKey(const Key("full-list-superset-0")), findsNothing);
    expect(find.text("Solo Move"), findsOneWidget);
  });

  testWidgets("non-consecutive matching ids are not grouped", (tester) async {
    await _open(
      tester,
      loggedBy: "client",
      exercises: const [
        ExercisePrescription(id: "n1", name: "First", sets: 3, reps: 8, supersetId: "ss"),
        ExercisePrescription(id: "n2", name: "Middle", sets: 3, reps: 8),
        ExercisePrescription(id: "n3", name: "Last", sets: 3, reps: 8, supersetId: "ss"),
      ],
    );
    expect(find.text("EXERCISE 1 OF 3"), findsOneWidget);
    expect(find.text("First"), findsOneWidget);
    expect(find.text("Last"), findsNothing);
    expect(find.byKey(const Key("workout-superset-block")), findsNothing);

    await _next(tester);
    expect(find.text("EXERCISE 2 OF 3"), findsOneWidget);
    expect(find.text("Middle"), findsOneWidget);
    await _next(tester);
    expect(find.text("EXERCISE 3 OF 3"), findsOneWidget);
    expect(find.text("Last"), findsOneWidget);
  });

  testWidgets("empty and whitespace superset ids stay single exercises", (tester) async {
    await _open(
      tester,
      loggedBy: "client",
      exercises: const [
        ExercisePrescription(id: "w1", name: "Blank", sets: 3, reps: 8, supersetId: ""),
        ExercisePrescription(id: "w2", name: "Spaces", sets: 3, reps: 8, supersetId: "  "),
      ],
    );
    expect(find.text("EXERCISE 1 OF 2"), findsOneWidget);
    expect(find.byKey(const Key("workout-superset-block")), findsNothing);
    await _next(tester);
    expect(find.text("EXERCISE 2 OF 2"), findsOneWidget);
    expect(find.text("Spaces"), findsOneWidget);
  });

  testWidgets("Full list groups a superset and tapping either row opens the block", (tester) async {
    await _open(tester, loggedBy: "client", exercises: _pairDay);
    await tester.tap(find.text("Full list"));
    await _settle(tester);

    expect(find.byKey(const Key("full-list-superset-1")), findsOneWidget);
    expect(find.text("SUPERSET · 2 EXERCISES"), findsOneWidget);
    expect(find.byKey(const Key("full-list-exercise-1")), findsOneWidget);
    expect(find.byKey(const Key("full-list-exercise-2")), findsOneWidget);

    await tester.tap(find.byKey(const Key("full-list-exercise-2")));
    await _settle(tester);

    expect(find.text("EXERCISES 2–3 OF 4"), findsOneWidget);
    expect(find.text("Curl"), findsOneWidget);
    expect(find.text("Pushdown"), findsOneWidget);
    expect(find.byType(ExerciseSetGrid), findsNWidgets(2));
    expect(find.byKey(const Key("workout-full-list")), findsNothing);

    await tester.tap(find.text("Full list"));
    await _settle(tester);
    final tapped = tester.widget<TapHighlight>(find.byKey(const Key("full-list-exercise-2")));
    expect(tapped.selected, isTrue);
    final partner = tester.widget<TapHighlight>(find.byKey(const Key("full-list-exercise-1")));
    expect(partner.selected, isFalse);
  });

  testWidgets("Beep Your Coach names the focused movement inside a superset", (tester) async {
    var focused = -1;
    await _open(
      tester,
      loggedBy: "client",
      exercises: _pairDay,
      beepBarBuilder: (names, focusIndex, fullView) {
        focused = focusIndex;
        return Text("BEEP ${names[focusIndex]}");
      },
    );
    await _next(tester);
    expect(find.text("BEEP Curl"), findsOneWidget);
    expect(focused, 1);

    final pushdown = find.ancestor(
      of: find.text("Pushdown"),
      matching: find.byType(ExerciseSetGrid),
    );
    await tester.enterText(
      find.descendant(of: pushdown, matching: find.byType(TextField)).first,
      "12",
    );
    await _settle(tester);
    expect(find.text("BEEP Pushdown"), findsOneWidget);
    expect(focused, 2);
  });

  testWidgets("a saved place on the second partner reopens the whole superset", (tester) async {
    final store = LiveLogStore();
    store.rememberSessionPlace(
      key: "place-ss",
      clientId: "resume",
      programId: "prog-resume",
      dayId: "day-resume",
      exerciseIndex: 2,
      started: true,
    );
    await _open(
      tester,
      loggedBy: "coach",
      exercises: _pairDay,
      clientId: "resume",
      store: store,
      sessionPlaceKey: "place-ss",
      initialDayId: null,
    );
    expect(find.text("EXERCISES 2–3 OF 4"), findsOneWidget);
    expect(find.text("Curl"), findsOneWidget);
    expect(find.text("Pushdown"), findsOneWidget);
    expect(store.sessionPlace("place-ss")?.exerciseIndex, 2);
  });

  testWidgets("switching days resets to the first step of the new day", (tester) async {
    await _open(
      tester,
      loggedBy: "client",
      exercises: _pairDay,
      extraDays: const [
        ProgramDay(
          id: "day-pull",
          title: "Pull",
          exercises: [
            ExercisePrescription(id: "p1", name: "Row", sets: 3, reps: 8, supersetId: "pull"),
            ExercisePrescription(id: "p2", name: "Face Pull", sets: 3, reps: 12, supersetId: "pull"),
          ],
        ),
      ],
    );
    await _next(tester);
    expect(find.text("Curl"), findsOneWidget);

    await tester.tap(find.text("Pull"));
    await _settle(tester);
    expect(find.text("EXERCISES 1–2 OF 2"), findsOneWidget);
    expect(find.text("Row"), findsOneWidget);
    expect(find.text("Face Pull"), findsOneWidget);
    expect(find.text("Curl"), findsNothing);
  });

  testWidgets("light mode still shows the grouped superset", (tester) async {
    AppColors.apply(AppPalette.light);
    await _open(tester, loggedBy: "client", exercises: _pairDay);
    await _next(tester);
    expect(find.text("SUPERSET · 2 EXERCISES"), findsOneWidget);
    expect(find.text("Curl"), findsOneWidget);
    expect(find.text("Pushdown"), findsOneWidget);
    final label = tester.widget<Text>(find.text("SUPERSET · 2 EXERCISES"));
    expect(label.style?.color, kWorkoutGoldHint);
  });
}

Future<void> _open(
  WidgetTester tester, {
  required String loggedBy,
  required List<ExercisePrescription> exercises,
  String? clientId,
  LiveLogStore? store,
  String? sessionPlaceKey,
  String? initialDayId,
  List<ProgramDay>? extraDays,
  Widget Function(List<String> exerciseNames, int focusIndex, bool fullView)? beepBarBuilder,
}) async {
  tester.view.physicalSize = const Size(390, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final id = clientId ?? loggedBy;
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          );
        },
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: SessionLoggerView(
            key: ValueKey("$id-${exercises.length}-${sessionPlaceKey ?? "fresh"}"),
            initialDayId: sessionPlaceKey == null ? (initialDayId ?? "day-$id") : initialDayId,
            client: _person(id, exercises: exercises, extraDays: extraDays),
            loggedBy: loggedBy,
            loggedByName: loggedBy == "client" ? "Alex" : "Coach",
            liveSync: false,
            offerBoxingTimer: false,
            logStore: store ?? LiveLogStore(),
            sessionPlaceKey: sessionPlaceKey,
            beepBarBuilder: beepBarBuilder,
            onSave: (_) async {},
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _next(WidgetTester tester) async {
  await tester.ensureVisible(find.text("Next"));
  await tester.pump();
  await tester.tap(find.text("Next"));
  await _settle(tester);
}

Future<void> _previous(WidgetTester tester) async {
  await tester.ensureVisible(find.text("Previous"));
  await tester.pump();
  await tester.tap(find.text("Previous"));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}
