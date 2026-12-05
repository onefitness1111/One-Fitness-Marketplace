import "dart:typed_data";
import "dart:io";

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/boxing/interval_cue.dart";
import "package:onefitness/core/boxing/boxing_timer_engine.dart";
import "package:onefitness/core/boxing/shared_rounds.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/features/trainer/boxing/boxing_timer_screen.dart";
import "package:onefitness/features/trainer/boxing/round_drill_name.dart";
import "package:onefitness/features/trainer/boxing/shared_boxing_timer_screen.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => AppColors.apply(AppPalette.dark));

  test("a long interval is green, yellow at 15% left, then flashes, then the screen", () {
    const total = 180000;
    expect(intervalCue(totalMs: total, remainingMs: 90000).kind, IntervalCueKind.green);
    expect(intervalCue(totalMs: total, remainingMs: 27001).kind, IntervalCueKind.green);
    expect(intervalCue(totalMs: total, remainingMs: 27000).kind, IntervalCueKind.yellow);
    expect(intervalCue(totalMs: total, remainingMs: 15001).kind, IntervalCueKind.yellow);

    final atFifteen = intervalCue(totalMs: total, remainingMs: 15000);
    final oneSecondLater = intervalCue(totalMs: total, remainingMs: 14000);
    expect(atFifteen.screenRed, isFalse);
    expect(oneSecondLater.screenRed, isFalse);
    expect(atFifteen.kind, isNot(IntervalCueKind.yellow));
    expect(atFifteen.kind, isNot(oneSecondLater.kind));
    expect(
      {atFifteen.kind, oneSecondLater.kind},
      {IntervalCueKind.flashRed, IntervalCueKind.flashYellow},
    );

    final lastSecond = intervalCue(totalMs: total, remainingMs: 1000);
    expect(lastSecond.screenRed, isTrue);
    expect(lastSecond.barColor, intervalBarRed);
    expect(intervalCue(totalMs: total, remainingMs: 1001).screenRed, isFalse);
  });

  test("under 100 seconds the 15 second flash starts before the 15 percent mark", () {
    const total = 60000;
    expect(intervalCue(totalMs: total, remainingMs: 20000).kind, IntervalCueKind.green);
    final atFifteen = intervalCue(totalMs: total, remainingMs: 15000);
    expect(atFifteen.kind, isNot(IntervalCueKind.yellow));
    expect(atFifteen.kind, isNot(IntervalCueKind.green));
    expect(atFifteen.screenRed, isFalse);
    expect(intervalCue(totalMs: total, remainingMs: 9000).kind, isNot(IntervalCueKind.yellow));
    expect(intervalCue(totalMs: total, remainingMs: 1000).screenRed, isTrue);
  });

  test("a short interval does not flash for more than half its length", () {
    const total = 8000;
    expect(intervalCue(totalMs: total, remainingMs: 5000).kind, IntervalCueKind.green);
    expect(intervalCue(totalMs: total, remainingMs: 4000).kind, isNot(IntervalCueKind.green));
    expect(intervalCue(totalMs: total, remainingMs: 4000).screenRed, isFalse);
    expect(intervalCue(totalMs: total, remainingMs: 1000).screenRed, isTrue);
  });

  test("rest uses the same thresholds, and the engine does not count it as a round", () {
    expect(intervalCue(totalMs: 180000, remainingMs: 27000).kind, IntervalCueKind.yellow);

    final day = _day(roundSeconds: 180, breakSeconds: 180);
    final run = BoxingTimerRun(day: day, timeUpHoldMs: 100)..skip();
    expect(run.frame.resting, isFalse);
    expect(run.frame.cue.kind, IntervalCueKind.green);
    expect(run.frame.phaseWord, "Power Punches");
    expect(run.frame.upNext, "3:00 rest");

    run.tick(180000 - 27000);
    expect(run.phase, BoxingPhase.work);
    expect(run.remainingMs, 27000);
    expect(run.frame.cue.kind, IntervalCueKind.yellow);

    run.tick(27000 - 15000);
    expect(run.frame.cue.kind, isNot(IntervalCueKind.yellow));
    expect(run.frame.cue.screenRed, isFalse);

    run.tick(14000);
    expect(run.remainingMs, 1000);
    expect(run.frame.cue.screenRed, isTrue);

    run.tick(1000);
    expect(run.phase, BoxingPhase.timeUp);
    expect(run.frame.cue.screenRed, isTrue);

    run.tick(100);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.frame.resting, isTrue);
    expect(run.frame.phaseWord, "REST");
    expect(run.frame.cue.kind, IntervalCueKind.green);
    expect(run.frame.upNext, "Round 2 · Jab-Cross");
    expect(run.completed["power"], 1);
    expect(run.stepIndex, 0);

    run.tick(180000 - 1000);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.frame.cue.screenRed, isTrue);
    expect(run.stepIndex, 0);
  });

  test("the bar fills through the interval", () {
    expect(filledIntervalSegments(0), 0);
    expect(filledIntervalSegments(0.05), 1);
    expect(filledIntervalSegments(1), intervalBarSegments);
    expect(intervalProgress(totalMs: 10000, remainingMs: 2500), closeTo(0.75, 0.001));
  });

  test("the ideal name length fills a phone at the large size", () async {
    final bytes = File("assets/fonts/BebasNeue-Regular.ttf").readAsBytesSync();
    final loader = FontLoader(bebasNeueFamily)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
    await loader.load();
    expect(measureIdealDrillNameCharacters(), idealDrillNameCharacters);
  });

  testWidgets("rest keeps the clock and the bar, and drops the round line", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final day = _day(roundSeconds: 20, breakSeconds: 30);
    final run = BoxingTimerRun(day: day, timeUpHoldMs: 50)..skip();
    run.tick(20000);
    run.tick(50);
    expect(run.phase, BoxingPhase.breakTime);
    run.tick(500);
    expect(run.frame.cue.kind, IntervalCueKind.green);

    await tester.pumpWidget(MaterialApp(home: BoxingTimerScreen(day: day, preview: run.frame)));
    await tester.pump();
    expect(find.text("REST"), findsOneWidget);
    expect(find.textContaining("ROUND"), findsNothing);
    expect(find.text("00:30"), findsOneWidget);
    expect(find.text("UP NEXT"), findsOneWidget);
    expect(find.text("Round 2 · Jab-Cross"), findsOneWidget);
    expect(find.byKey(const Key("interval-bar")), findsOneWidget);
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, const Color(0xFF000000));

    final first = tester.widget<Container>(find.byKey(const Key("interval-segment-0")));
    expect((first.decoration! as BoxDecoration).color, intervalBarGreen);

    run.tick(run.remainingMs - 1000);
    expect(run.frame.cue.screenRed, isTrue);
    await tester.pumpWidget(MaterialApp(home: BoxingTimerScreen(day: day, preview: run.frame)));
    await tester.pump();
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor, intervalBarRed);
    expect(find.text("REST"), findsOneWidget);
    expect(find.textContaining("ROUND"), findsNothing);
  });

  testWidgets("the shared clock colors a rest the same way and does not call it a round", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final program = const BoxingProgram(totalRounds: 2, roundSeconds: 180, breakSeconds: 60);
    final clock = sharedClockDay(program);
    final run = BoxingTimerRun(day: clock, timeUpHoldMs: 10)..skip();
    run.tick(180000);
    run.tick(10);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.frame.phaseWord, "REST");
    expect(run.frame.cue.kind, IntervalCueKind.green);

    await tester.pumpWidget(MaterialApp(
      home: SharedBoxingTimerScreen(
        program: program,
        plans: [
          ClientBoxingPlan(
            clientId: "alex",
            firstName: "Alex",
            programId: "prog",
            programName: "Boxing",
            day: _day(roundSeconds: 180, breakSeconds: 60),
            drills: const [
              ClientDrillPlan(id: "power", name: "Power Punches", plannedRounds: 1),
              ClientDrillPlan(id: "jab", name: "Jab-Cross", plannedRounds: 1),
            ],
          ),
        ],
        preview: run.frame,
        highlightRound: 2,
      ),
    ));
    await tester.pump();
    expect(find.text("REST"), findsWidgets);
    expect(find.textContaining("ROUND"), findsNothing);
    expect(find.text("Round 2 · Jab-Cross"), findsOneWidget);
    expect(find.byKey(const Key("interval-bar")), findsOneWidget);
  });
}

ProgramDay _day({required int roundSeconds, required int breakSeconds}) {
  return ProgramDay(
    id: "box",
    title: "Boxing",
    boxing: BoxingProgram(totalRounds: 2, roundSeconds: roundSeconds, breakSeconds: breakSeconds),
    exercises: const [
      ExercisePrescription(id: "power", name: "Power Punches", rounds: 1, boxingDrill: true),
      ExercisePrescription(id: "jab", name: "Jab-Cross", rounds: 1, boxingDrill: true),
    ],
  );
}
