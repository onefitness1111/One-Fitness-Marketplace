import "dart:io";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/boxing/boxing_session.dart";
import "package:onefitness/core/boxing/boxing_sounds.dart";
import "package:onefitness/core/boxing/boxing_timer_engine.dart";
import "package:onefitness/core/boxing/shared_rounds.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/core/utils/workout_logging.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/features/shared/session_logger_view.dart";
import "package:onefitness/features/trainer/boxing/boxing_timer_screen.dart";
import "package:onefitness/features/trainer/boxing/boxing_blocks_editor.dart";
import "package:onefitness/features/trainer/boxing/session_timer_setup.dart";
import "package:onefitness/features/trainer/boxing/shared_boxing_timer_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  test("each shared round lands on that client's current drill", () {
    final alex = _alex();
    final jordan = _jordan();

    expect(alex.drillForRound(1)!.name, "Power Punches");
    expect(alex.drillForRound(2)!.name, "Jab-Cross");
    expect(alex.drillForRound(3)!.name, "Footwork");
    expect(alex.isDoneForRound(4), isTrue);

    expect(jordan.drillForRound(1)!.name, "Speed & Endurance");
    expect(jordan.drillForRound(2)!.name, "Heavy Bag");
    expect(jordan.isDoneForRound(3), isTrue);

    expect(roundsCompletedFor(alex, 3), {"a1": 1, "a2": 1, "a3": 1});
    expect(roundsCompletedFor(jordan, 3), {"j1": 1, "j2": 1});
    expect(roundsCompletedFor(alex, 1), {"a1": 1, "a2": 0, "a3": 0});
  });

  test("a drill with several rounds stays current until those rounds are used", () {
    final plan = ClientBoxingPlan(
      clientId: "sam",
      firstName: "Sam",
      programId: "p",
      programName: "Sam's boxing",
      day: _day("sam-box", "Boxing", 4, const [
        ExercisePrescription(id: "power", name: "Power Punches", rounds: 2, boxingDrill: true),
        ExercisePrescription(id: "jab", name: "Jab-Cross", rounds: 2, boxingDrill: true),
      ]),
      drills: const [
        ClientDrillPlan(id: "power", name: "Power Punches", plannedRounds: 2),
        ClientDrillPlan(id: "jab", name: "Jab-Cross", plannedRounds: 2),
      ],
    );
    expect(plan.drillForRound(1)!.id, "power");
    expect(plan.drillForRound(2)!.id, "power");
    expect(plan.drillForRound(3)!.id, "jab");
    expect(roundsCompletedFor(plan, 3), {"power": 2, "jab": 1});
  });

  test("a skipped shared round is not logged", () {
    final clock = sharedClockDay(const BoxingProgram(totalRounds: 3, roundSeconds: 20, breakSeconds: 10));
    final run = BoxingTimerRun(day: clock, timeUpHoldMs: 50);
    run.skip();
    run.tick(20000);
    expect(finishedSharedRounds(run.completed), 1);
    expect(run.phase, BoxingPhase.timeUp);
    run.tick(50);
    expect(run.phase, BoxingPhase.breakTime);
    expect(highlightedRound(phase: run.phase, stepIndex: run.stepIndex, stepCount: run.steps.length), 2);
    run.skip();
    run.skip();
    run.skip();
    expect(finishedSharedRounds(run.completed), 1);
    expect(roundsCompletedFor(_alex(), finishedSharedRounds(run.completed))["a1"], 1);
    expect(roundsCompletedFor(_alex(), finishedSharedRounds(run.completed))["a2"], 0);
  });

  test("finishing the shared clock logs both clients and a short program is done", () {
    final clock = sharedClockDay(const BoxingProgram(totalRounds: 3, roundSeconds: 20, breakSeconds: 0));
    final run = BoxingTimerRun(day: clock, timeUpHoldMs: 10);
    for (var i = 0; i < 3; i++) {
      run.skip();
      run.tick(20000);
      if (!run.isDone) run.tick(10);
    }
    expect(run.isDone, isTrue);
    expect(finishedSharedRounds(run.completed), 3);

    final alexLog = boxingSessionLog(
      id: boxingLogId(date: "2026-12-02", dayId: "alex-box"),
      date: "2026-12-02",
      programId: "alex-prog",
      programName: "Alex's boxing",
      day: _alex().day,
      roundsCompleted: roundsCompletedFor(_alex(), 3),
      loggedBy: "coach",
      loggedByName: "Coach Chris",
    );
    final jordanLog = boxingSessionLog(
      id: boxingLogId(date: "2026-12-02", dayId: "jordan-box"),
      date: "2026-12-02",
      programId: "jordan-prog",
      programName: "Jordan's boxing",
      day: _jordan().day,
      roundsCompleted: roundsCompletedFor(_jordan(), 3),
      loggedBy: "coach",
      loggedByName: "Coach Chris",
    );
    expect(boxingRoundLines(alexLog), [
      "Power Punches — 1 of 1 rounds",
      "Jab-Cross — 1 of 1 rounds",
      "Footwork — 1 of 1 rounds",
    ]);
    expect(boxingRoundLines(jordanLog), [
      "Speed & Endurance — 1 of 1 rounds",
      "Heavy Bag — 1 of 1 rounds",
    ]);
    expect(jordanLog.exercises.every((exercise) => (exercise.roundsCompleted ?? 0) <= (exercise.roundsPlanned ?? 0)), isTrue);
  });

  test("opening the same boxing day again updates one history card", () {
    final first = boxingSessionLog(
      id: "boxing-old",
      date: "2026-12-02",
      programId: "alex-prog",
      programName: "Alex's boxing",
      day: _alex().day,
      roundsCompleted: const {"a1": 1},
      loggedBy: "coach",
      loggedByName: "Coach Chris",
      loggedAt: "2026-12-02T15:00:00Z",
    );
    final second = boxingSessionLog(
      id: boxingLogId(date: "2026-12-02", dayId: "alex-box"),
      date: "2026-12-02",
      programId: "alex-prog",
      programName: "Alex's boxing",
      day: _alex().day,
      roundsCompleted: const {"a1": 1, "a2": 1, "a3": 1},
      loggedBy: "coach",
      loggedByName: "Coach Chris",
      loggedAt: "2026-12-02T16:00:00Z",
    );
    final again = boxingSessionLog(
      id: boxingLogId(date: "2026-12-02", dayId: "alex-box"),
      date: "2026-12-02",
      programId: "alex-prog",
      programName: "Alex's boxing",
      day: _alex().day,
      roundsCompleted: const {"a1": 1, "a2": 1},
      loggedBy: "coach",
      loggedByName: "Coach Chris",
      loggedAt: "2026-12-02T16:05:00Z",
    );
    final replaced = [first, second, again].where((log) => log.id != again.id).toList()..add(again);
    final cards = workoutHistory(ClientRecord(id: "alex", workoutLogs: replaced));
    expect(cards, hasLength(1));
    expect(cards.single.roundsLogged, 2);
    expect(cards.single.exercises.map((exercise) => "${exercise.name} ${exercise.roundsCompleted}/${exercise.roundsPlanned}"), [
      "Power Punches 1/1",
      "Jab-Cross 1/1",
      "Footwork 0/1",
    ]);
    expect(workoutStreakDays([again], "2026-12-02"), 1);
  });

  test("the first client in the slot supplies the shared plan order", () {
    final seats = [
      SessionBoxingSeat(clientId: "alex", firstName: "Alex", record: _record("alex", _alex())),
      SessionBoxingSeat(clientId: "jordan", firstName: "Jordan", record: _record("jordan", _jordan())),
    ];
    final plans = boxingPlansForSession(seats: seats, activeClientId: "jordan", preferredDayId: "jordan-box");
    expect(plans.map((plan) => plan.firstName), ["Alex", "Jordan"]);
    expect(plans.first.day.boxing!.roundSeconds, 180);
    expect(plans.last.drills.map((drill) => drill.name), ["Speed & Endurance", "Heavy Bag"]);
  });

  testWidgets("setup sheet is prefilled from the first client's boxing day", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSessionTimerSetup(
              context,
              initial: const BoxingProgram(totalRounds: 12, roundSeconds: 180, breakSeconds: 60),
            ),
            child: const Text("Open"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.text("Session timer"), findsOneWidget);
    expect(find.text("Total rounds"), findsOneWidget);
    expect(find.text("Round length"), findsOneWidget);
    expect(find.text("Rest"), findsOneWidget);
    expect(find.text("Rounds 1-12"), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(boxingStepperValueKey("total"))).data, "12");
    expect(tester.widget<Text>(find.byKey(boxingStepperValueKey("block-0-work"))).data, "3:00");
    expect(tester.widget<Text>(find.byKey(boxingStepperValueKey("block-0-rest"))).data, "1:00");
    expect(find.text("Start timer"), findsOneWidget);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        backgroundColor: AppColors.bg,
        body: const SessionTimerSetupView(
          initial: BoxingProgram(totalRounds: 12, roundSeconds: 180, breakSeconds: 60),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text("Session timer"), findsWidgets);
    await _saveShot(tester, "session-timer-setup");
  });

  testWidgets("shared round shows both clients and the break names the next round", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final program = const BoxingProgram(totalRounds: 3, roundSeconds: 180, breakSeconds: 60);
    final plans = [_alex(), _jordan()];

    Future<void> shot(String name, BoxingTimerFrame frame, int round) async {
      await tester.pumpWidget(MaterialApp(
        home: SharedBoxingTimerScreen(
          key: ValueKey(name),
          program: program,
          plans: plans,
          preview: frame,
          highlightRound: round,
        ),
      ));
      await tester.pump();
      await _saveShot(tester, name);
    }

    final clock = sharedClockDay(program);
    final opening = BoxingTimerRun(day: clock)..skip();
    await shot("shared-round-tiles", opening.frame, 1);
    expect(find.text("Alex"), findsWidgets);
    expect(find.text("ROUND 1 OF 3"), findsOneWidget);
    expect(find.text("Power Punches"), findsWidgets);
    expect(find.textContaining("Drill 1"), findsWidgets);
    expect(find.textContaining("Drill 2"), findsWidgets);
    expect(find.textContaining("Drill 3"), findsOneWidget);

    await tester.tap(find.widgetWithText(InkWell, "Jordan"));
    await tester.pumpAndSettle();
    expect(find.text("Speed & Endurance"), findsWidgets);
    expect(find.text("Heavy Bag"), findsOneWidget);
    await _saveShot(tester, "shared-round-jordan");

    final breaking = BoxingTimerRun(day: clock, timeUpHoldMs: 10)..skip();
    breaking.tick(180000);
    breaking.tick(10);
    expect(breaking.phase, BoxingPhase.breakTime);
    await shot("shared-timer-break", breaking.frame, 2);
    expect(find.text("REST"), findsWidgets);
    expect(find.textContaining("ROUND"), findsNothing);
    expect(find.text("UP NEXT"), findsOneWidget);
    expect(find.text("Round 2 · Jab-Cross"), findsOneWidget);

    final third = BoxingTimerRun(day: clock, timeUpHoldMs: 10);
    third.skip();
    third.tick(180000);
    third.tick(10);
    third.skip();
    third.skip();
    third.tick(180000);
    third.tick(10);
    third.skip();
    third.skip();
    expect(third.phase, BoxingPhase.work);
    await shot("shared-round-alex-drill-3", third.frame, 3);
    expect(find.text("Footwork"), findsWidgets);
    await tester.tap(find.widgetWithText(InkWell, "Jordan"));
    await tester.pumpAndSettle();
    expect(find.text("Done"), findsOneWidget);
    await _saveShot(tester, "shared-client-done");
  });

  testWidgets("a one-client timer shows that client's first name", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final day = _alex().day;
    final run = BoxingTimerRun(day: day)..skip();
    await tester.pumpWidget(MaterialApp(
      home: BoxingTimerScreen(day: day, clientFirstName: "Alex", preview: run.frame),
    ));
    await tester.pump();
    expect(find.text("Alex"), findsOneWidget);
    expect(find.text("ROUND 1 OF 3"), findsOneWidget);
    expect(find.textContaining("Punches"), findsWidgets);
    expect(find.text("Pause"), findsOneWidget);
    await _saveShot(tester, "single-timer-name");
  });

  testWidgets("finishing one client's timer shows the rounds and one history card", (tester) async {
    BoxingSounds.enabled = false;
    addTearDown(() => BoxingSounds.enabled = true);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const day = ProgramDay(
      id: "solo",
      title: "Boxing",
      boxing: BoxingProgram(totalRounds: 1, roundSeconds: 1, breakSeconds: 0),
      exercises: [
        ExercisePrescription(id: "p", name: "Power Punches", rounds: 1, boxingDrill: true),
      ],
    );
    final client = ClientRecord(
      id: "alex",
      savedPrograms: [
        SavedProgram(id: "p", name: "Alex's boxing", status: "active", programDays: const [day]),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
      home: SessionLoggerView(
        client: client,
        offerBoxingTimer: true,
        liveSync: false,
        clientFirstName: "Alex",
        loggedBy: "coach",
        loggedByName: "Coach Chris",
        onSave: (_) async {},
      ),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.text("Alex"), findsWidgets);
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Session logged!"), findsOneWidget);
    expect(find.text("Power Punches — 1 of 1 rounds"), findsWidgets);
    expect(find.textContaining("Volume"), findsNothing);
    expect(find.text("LOGGED SESSIONS"), findsOneWidget);
    expect(find.textContaining("1 drill"), findsOneWidget);
    await _saveShot(tester, "boxing-rounds-summary");
  });
}

ClientBoxingPlan _alex() {
  final day = _day("alex-box", "Boxing", 3, const [
    ExercisePrescription(id: "a1", name: "Power Punches", rounds: 1, boxingDrill: true),
    ExercisePrescription(id: "a2", name: "Jab-Cross", rounds: 1, boxingDrill: true),
    ExercisePrescription(id: "a3", name: "Footwork", rounds: 1, boxingDrill: true),
  ], roundSeconds: 180, breakSeconds: 60);
  return ClientBoxingPlan(
    clientId: "alex",
    firstName: "Alex",
    programId: "alex-prog",
    programName: "Alex's boxing",
    day: day,
    drills: const [
      ClientDrillPlan(id: "a1", name: "Power Punches", plannedRounds: 1),
      ClientDrillPlan(id: "a2", name: "Jab-Cross", plannedRounds: 1),
      ClientDrillPlan(id: "a3", name: "Footwork", plannedRounds: 1),
    ],
  );
}

ClientBoxingPlan _jordan() {
  final day = _day("jordan-box", "Boxing", 2, const [
    ExercisePrescription(id: "j1", name: "Speed & Endurance", rounds: 1, boxingDrill: true),
    ExercisePrescription(id: "j2", name: "Heavy Bag", rounds: 1, boxingDrill: true),
  ], roundSeconds: 120, breakSeconds: 30);
  return ClientBoxingPlan(
    clientId: "jordan",
    firstName: "Jordan",
    programId: "jordan-prog",
    programName: "Jordan's boxing",
    day: day,
    drills: const [
      ClientDrillPlan(id: "j1", name: "Speed & Endurance", plannedRounds: 1),
      ClientDrillPlan(id: "j2", name: "Heavy Bag", plannedRounds: 1),
    ],
  );
}

ProgramDay _day(
  String id,
  String title,
  int total,
  List<ExercisePrescription> exercises, {
  int roundSeconds = 180,
  int breakSeconds = 60,
}) {
  return ProgramDay(
    id: id,
    title: title,
    boxing: BoxingProgram(totalRounds: total, roundSeconds: roundSeconds, breakSeconds: breakSeconds),
    exercises: exercises,
  );
}

ClientRecord _record(String id, ClientBoxingPlan plan) {
  return ClientRecord(
    id: id,
    savedPrograms: [
      SavedProgram(id: plan.programId, name: plan.programName, status: "active", programDays: [plan.day]),
    ],
  );
}

Future<void> _saveShot(WidgetTester tester, String name, {Finder? anchor}) async {
  await tester.pump();
  RenderRepaintBoundary? boundary;
  if (anchor != null) {
    RenderObject? object = tester.renderObject(anchor);
    while (object != null) {
      if (object is RenderRepaintBoundary && object.hasSize && object.size.shortestSide > 180) {
        boundary = object;
        break;
      }
      object = object.parent;
    }
  }
  var best = 0.0;
  for (final element in find.byType(RepaintBoundary).evaluate()) {
    final object = element.renderObject;
    if (object is! RenderRepaintBoundary || !object.hasSize) continue;
    final area = object.size.width * object.size.height;
    if (area > best) {
      best = area;
      boundary = object;
    }
  }
  final shot = boundary ?? tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  final image = await tester.runAsync(() => shot.toImage(pixelRatio: 1.5));
  final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final bytes = data!.buffer.asUint8List();
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File("${dir.path}/$name.png").writeAsBytesSync(bytes);
}
