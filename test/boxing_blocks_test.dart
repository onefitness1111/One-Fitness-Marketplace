import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/boxing/boxing_blocks.dart";
import "package:onefitness/core/boxing/boxing_timer_engine.dart";
import "package:onefitness/core/boxing/shared_rounds.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/features/trainer/boxing/boxing_blocks_editor.dart";
import "package:onefitness/features/trainer/boxing/session_timer_setup.dart";
import "package:onefitness/features/trainer/programs/boxing_setup_sheet.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
  });

  const blockOne = BoxingBlock(rounds: 3, roundSeconds: 150, breakSeconds: 90);
  const blockTwo = BoxingBlock(rounds: 3, roundSeconds: 135, breakSeconds: 75);

  test("blocks add up, and the total stepper changes the last block", () {
    final blocks = [blockOne, blockTwo];
    expect(boxingBlockTotal(blocks), 6);
    expect(boxingBlockRangeLabel(blocks, 0), "Rounds 1-3");
    expect(boxingBlockRangeLabel(blocks, 1), "Rounds 4-6");

    final added = changeBoxingTotal(blocks, 1);
    expect(boxingBlockTotal(added), 7);
    expect(added.first.rounds, 3);
    expect(added.last.rounds, 4);
    expect(boxingBlockRangeLabel(added, 1), "Rounds 4-7");

    final removed = changeBoxingTotal(added, -1);
    expect(removed.last.rounds, 3);
    expect(boxingBlockTotal(removed), 6);

    final shifted = changeBlockRounds(blocks, 0, 1);
    expect(boxingBlockTotal(shifted), 7);
    expect(boxingBlockRangeLabel(shifted, 0), "Rounds 1-4");
    expect(boxingBlockRangeLabel(shifted, 1), "Rounds 5-7");

    expect(changeBlockRounds(blocks, 1, -3), blocks);
    expect(boxingBlockTotal(changeBlockRounds(blocks, 1, -1)), 5);
  });

  test("a one-round last block is dropped by the total, and the first block stays", () {
    final blocks = [blockOne, const BoxingBlock(rounds: 1, roundSeconds: 135, breakSeconds: 75)];
    expect(boxingBlockRangeLabel(blocks, 1), "Round 4");
    final dropped = changeBoxingTotal(blocks, -1);
    expect(dropped, [blockOne]);
    expect(boxingBlockTotal(dropped), 3);
    expect(removeBoxingBlock(dropped, 0), dropped);
    expect(changeBoxingTotal(const [BoxingBlock(rounds: 1, roundSeconds: 15, breakSeconds: 0)], -1), hasLength(1));
  });

  test("time steppers move 15 seconds and stop at the minimum", () {
    expect(stepBoxingSeconds(150, -1, minSeconds: boxingMinRoundSeconds, maxSeconds: boxingMaxClockSeconds), 135);
    expect(formatBoxingClock(150), "2:30");
    expect(formatBoxingClock(135), "2:15");
    expect(stepBoxingSeconds(90, -1, minSeconds: boxingMinRestSeconds, maxSeconds: boxingMaxClockSeconds), 75);
    expect(formatBoxingClock(75), "1:15");
    expect(stepBoxingSeconds(20, -1, minSeconds: boxingMinRoundSeconds, maxSeconds: boxingMaxClockSeconds), 15);
    expect(stepBoxingSeconds(15, -1, minSeconds: boxingMinRoundSeconds, maxSeconds: boxingMaxClockSeconds), 15);
    expect(stepBoxingSeconds(8, 1, minSeconds: boxingMinRoundSeconds, maxSeconds: boxingMaxClockSeconds), 15);
    expect(stepBoxingSeconds(0, -1, minSeconds: boxingMinRestSeconds, maxSeconds: boxingMaxClockSeconds), 0);
    expect(stepBoxingSeconds(0, 1, minSeconds: boxingMinRestSeconds, maxSeconds: boxingMaxClockSeconds), 15);

    final shorter = changeBlockRoundLength([blockOne], 0, -1);
    expect(shorter.single.roundSeconds, 135);
    final lessRest = changeBlockRest([blockOne], 0, -1);
    expect(lessRest.single.breakSeconds, 75);
  });

  test("adding a block copies the lengths and removing it gives the rounds back", () {
    final added = addBoxingBlock([blockOne]);
    expect(added, hasLength(2));
    expect(added.last.rounds, 1);
    expect(added.last.roundSeconds, 150);
    expect(added.last.breakSeconds, 90);
    expect(boxingBlockTotal(added), 4);
    expect(boxingBlockRangeLabel(added, 1), "Round 4");
    expect(removeBoxingBlock(added, 1), [blockOne]);
  });

  test("an older day loads as one block and blocks stay inside the boxing json", () {
    final legacy = BoxingProgram.tryParse({
      "totalRounds": 15,
      "roundSeconds": 180,
      "breakSeconds": 60,
    });
    expect(legacy, isNotNull);
    expect(legacy!.blocks, isEmpty);
    expect(legacy.effectiveBlocks, const [
      BoxingBlock(rounds: 15, roundSeconds: 180, breakSeconds: 60),
    ]);
    expect(legacy.roundSecondsFor(8), 180);
    expect(legacy.breakSecondsFor(8), 60);
    expect(legacy.roundSeconds, 180);

    final saved = legacy.toJson();
    expect(saved["totalRounds"], 15);
    expect(saved["roundSeconds"], 180);
    expect(saved["breakSeconds"], 60);
    expect(saved["blocks"], [
      {"rounds": 15, "roundSeconds": 180, "breakSeconds": 60},
    ]);
    final again = BoxingProgram.tryParse(saved)!;
    expect(again.effectiveBlocks.single, legacy.effectiveBlocks.single);
    expect(again.roundSecondsFor(15), 180);

    final ignored = BoxingProgram.tryParse({
      "totalRounds": 4,
      "roundSeconds": 30,
      "breakSeconds": 10,
      "blocks": [
        {"rounds": 0, "roundSeconds": 30, "breakSeconds": 10},
      ],
    })!;
    expect(ignored.blocks, isEmpty);
    expect(ignored.totalRounds, 4);
    expect(ignored.roundSeconds, 30);
  });

  test("a day json with two blocks round-trips through the stored record", () {
    final program = BoxingProgram.fromBlocks(const [blockOne, blockTwo]);
    expect(program.totalRounds, 6);
    expect(program.roundSeconds, 150);
    expect(program.breakSeconds, 90);
    final record = SupabaseService.parseStoredRecord("client-1", {
      "programDays": [
        {
          "id": "day-b",
          "title": "Boxing",
          "boxing": program.toJson(),
          "exercises": [
            {"id": "p", "name": "Power Punches", "rounds": 6, "boxingDrill": true},
          ],
        },
      ],
    });
    final loaded = record.programDays.single.boxing!;
    expect(loaded.totalRounds, 6);
    expect(loaded.roundSecondsFor(1), 150);
    expect(loaded.breakSecondsFor(3), 90);
    expect(loaded.roundSecondsFor(4), 135);
    expect(loaded.breakSecondsFor(6), 75);
    expect(boxingBlockRangeLabel(loaded.effectiveBlocks, 0), "Rounds 1-3");
    expect(boxingBlockRangeLabel(loaded.effectiveBlocks, 1), "Rounds 4-6");
    expect(boxingDayClockLine(loaded), "Rounds 1-3 2:30 / 1:30 · Rounds 4-6 2:15 / 1:15");
  });

  test("the single timer and the shared clock follow each block", () {
    final program = BoxingProgram.fromBlocks(const [blockOne, blockTwo]);
    final single = BoxingTimerRun(day: _day(program), timeUpHoldMs: 100);
    final shared = BoxingTimerRun(day: sharedClockDay(program), timeUpHoldMs: 100);
    for (final run in [single, shared]) {
      _play(run, const [
        _Span(150, 90),
        _Span(150, 90),
        _Span(150, 90),
        _Span(135, 75),
        _Span(135, 75),
        _Span(135, 0),
      ]);
      expect(run.phase, BoxingPhase.done);
    }
    final check = BoxingTimerRun(day: _day(program), timeUpHoldMs: 100)..skip();
    expect(check.frame.clock, "2:30");
    expect(check.frame.roundLabel, "Round 1 of 6");
    _finishWork(check, 150);
    expect(check.remainingMs, 90 * 1000);
    check.tick(90 * 1000);
    check.skip();
    _finishWork(check, 150);
    check.tick(90 * 1000);
    check.skip();
    _finishWork(check, 150);
    expect(check.remainingMs, 90 * 1000);
    check.tick(90 * 1000);
    check.skip();
    expect(check.phase, BoxingPhase.work);
    expect(check.remainingMs, 135 * 1000);
    expect(check.frame.clock, "2:15");
    expect(check.frame.roundLabel, "Round 4 of 6");
    expect(check.frame.headline, "Power Punches, Round 4 of 6");
  });

  test("a day saved with one length keeps that length on every round", () {
    final program = BoxingProgram.tryParse({
      "totalRounds": 2,
      "roundSeconds": 20,
      "breakSeconds": 10,
    })!;
    final run = BoxingTimerRun(day: _day(program), timeUpHoldMs: 50);
    run.skip();
    expect(run.remainingMs, 20000);
    run.tick(20000);
    run.tick(50);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.remainingMs, 10000);
    run.tick(10000);
    run.skip();
    expect(run.phase, BoxingPhase.work);
    expect(run.remainingMs, 20000);
  });

  test("the 10 second warning follows the round that is running", () {
    final program = BoxingProgram.fromBlocks(const [
      BoxingBlock(rounds: 1, roundSeconds: 8, breakSeconds: 2),
      BoxingBlock(rounds: 1, roundSeconds: 20, breakSeconds: 5),
    ]);
    final run = BoxingTimerRun(day: _day(program), timeUpHoldMs: 100);
    run.skip();
    expect(run.remainingMs, 8000);
    expect(run.tick(8000), isNot(contains(BoxingCue.warning)));
    expect(run.phase, BoxingPhase.timeUp);
    run.tick(100);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.remainingMs, 2000);
    run.tick(2000);
    run.skip();
    expect(run.remainingMs, 20000);
    expect(run.tick(9000), isEmpty);
    expect(run.tick(1000), [BoxingCue.warning]);
    expect(run.tick(1000), isEmpty);
  });

  testWidgets("steppers build the two-block example and stay in the palette", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final hostKey = GlobalKey<_HostState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _Host(const [blockOne], key: hostKey))));
    await tester.pump();

    expect(find.text("Rounds 1-3"), findsOneWidget);
    expect(find.text("Remove"), findsNothing);
    expect(_value(tester, "total"), "3");
    expect(_value(tester, "block-0-work"), "2:30");
    expect(_value(tester, "block-0-rest"), "1:30");
    expect(tester.widget<Text>(find.text("Rounds 1-3")).style?.color, AppColors.gold);
    _expectNoAi(tester);

    await _tapKey(tester, boxingStepperPlusKey("total"));
    expect(_value(tester, "total"), "4");
    expect(_value(tester, "block-0-rounds"), "4");
    expect(find.text("Rounds 1-4"), findsOneWidget);
    await _tapKey(tester, boxingStepperMinusKey("total"));
    expect(_value(tester, "total"), "3");
    expect(find.text("Rounds 1-3"), findsOneWidget);

    await _tap(tester, find.byKey(const Key("boxing-add-block")));
    expect(find.text("Round 4"), findsOneWidget);
    expect(find.text("Remove"), findsOneWidget);
    expect(_value(tester, "total"), "4");
    expect(_value(tester, "block-1-work"), "2:30");
    expect(_value(tester, "block-1-rest"), "1:30");

    await _tapKey(tester, boxingStepperPlusKey("block-1-rounds"));
    await _tapKey(tester, boxingStepperPlusKey("block-1-rounds"));
    expect(_value(tester, "block-1-rounds"), "3");
    expect(_value(tester, "total"), "6");
    expect(find.text("Rounds 4-6"), findsOneWidget);

    await _tapKey(tester, boxingStepperMinusKey("block-1-work"));
    await _tapKey(tester, boxingStepperMinusKey("block-1-rest"));
    expect(_value(tester, "block-0-work"), "2:30");
    expect(_value(tester, "block-0-rest"), "1:30");
    expect(_value(tester, "block-1-work"), "2:15");
    expect(_value(tester, "block-1-rest"), "1:15");

    await _tapKey(tester, boxingStepperPlusKey("total"));
    expect(_value(tester, "block-0-rounds"), "3");
    expect(_value(tester, "block-1-rounds"), "4");
    expect(_value(tester, "total"), "7");
    expect(find.text("Rounds 4-7"), findsOneWidget);
    await _tapKey(tester, boxingStepperMinusKey("total"));
    expect(_value(tester, "total"), "6");
    expect(hostKey.currentState!.blocks.last, const BoxingBlock(rounds: 3, roundSeconds: 135, breakSeconds: 75));
  });

  testWidgets("the total stepper stops at 1 and the first block has no remove", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: _Host(const [BoxingBlock(rounds: 1, roundSeconds: 150, breakSeconds: 0)])),
    ));
    await tester.pump();
    expect(find.text("Round 1"), findsOneWidget);
    expect(find.text("Remove"), findsNothing);
    final minus = tester.widget<IconButton>(find.byKey(boxingStepperMinusKey("total")));
    expect(minus.onPressed, isNull);
    final rest = tester.widget<IconButton>(find.byKey(boxingStepperMinusKey("block-0-rest")));
    expect(rest.onPressed, isNull);
    expect(_value(tester, "block-0-rest"), "0:00");
  });

  testWidgets("an older boxing day opens as one block and saves both shapes", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    BoxingSetupResult? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showBoxingSetupSheet(
                context,
                existing: const BoxingProgram(totalRounds: 15, roundSeconds: 180, breakSeconds: 60),
                items: const [],
                loadTemplates: () async => const [],
                saveTemplate: (_) async => null,
              );
            },
            child: const Text("Open"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.text("Rounds 1-15"), findsOneWidget);
    expect(_value(tester, "total"), "15");
    expect(_value(tester, "block-0-work"), "3:00");
    expect(_value(tester, "block-0-rest"), "1:00");
    expect(find.text("Remove"), findsNothing);
    _expectNoAi(tester);
    await _tap(tester, find.text("Save"));
    await tester.pumpAndSettle();
    final program = result!.program;
    expect(program.totalRounds, 15);
    expect(program.effectiveBlocks, hasLength(1));
    expect(program.toJson(), {
      "totalRounds": 15,
      "roundSeconds": 180,
      "breakSeconds": 60,
      "blocks": [
        {"rounds": 15, "roundSeconds": 180, "breakSeconds": 60},
      ],
    });
  });

  testWidgets("the shared clock sheet keeps each block", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    BoxingProgram? chosen;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              chosen = await showSessionTimerSetup(
                context,
                initial: BoxingProgram.fromBlocks(const [blockOne, blockTwo]),
              );
            },
            child: const Text("Open"),
          ),
        ),
      ),
    ));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.text("Rounds 1-3"), findsOneWidget);
    expect(find.text("Rounds 4-6"), findsOneWidget);
    expect(_value(tester, "block-0-work"), "2:30");
    expect(_value(tester, "block-0-rest"), "1:30");
    expect(_value(tester, "block-1-work"), "2:15");
    expect(_value(tester, "block-1-rest"), "1:15");
    expect(find.text("Remove"), findsOneWidget);
    await _tap(tester, find.text("Start timer"));
    await tester.pumpAndSettle();
    expect(chosen!.totalRounds, 6);
    expect(chosen!.roundSecondsFor(1), 150);
    expect(chosen!.breakSecondsFor(3), 90);
    expect(chosen!.roundSecondsFor(4), 135);
    expect(chosen!.breakSecondsFor(6), 75);
  });
}

class _Span {
  const _Span(this.workSeconds, this.restSeconds);
  final int workSeconds;
  final int restSeconds;
}

ProgramDay _day(BoxingProgram program) => ProgramDay(
      id: "box",
      title: "Boxing",
      boxing: program,
      exercises: [
        ExercisePrescription(
          id: "power",
          name: "Power Punches",
          rounds: program.totalRounds,
          boxingDrill: true,
        ),
      ],
    );

void _play(BoxingTimerRun run, List<_Span> spans) {
  for (var i = 0; i < spans.length; i++) {
    final span = spans[i];
    final last = i == spans.length - 1;
    if (run.phase == BoxingPhase.countdown) run.skip();
    expect(run.phase, BoxingPhase.work, reason: "round ${i + 1}");
    expect(run.remainingMs, span.workSeconds * 1000, reason: "work ${i + 1}");
    if (!last) {
      _finishWork(run, span.workSeconds);
      expect(run.phase, BoxingPhase.breakTime, reason: "rest ${i + 1}");
      expect(run.remainingMs, span.restSeconds * 1000, reason: "rest ${i + 1}");
      run.tick(span.restSeconds * 1000);
      expect(run.phase, BoxingPhase.countdown);
    } else {
      _finishWork(run, span.workSeconds);
      expect(run.phase, BoxingPhase.done);
    }
  }
}

void _finishWork(BoxingTimerRun run, int workSeconds) {
  expect(run.remainingMs, workSeconds * 1000);
  run.tick(workSeconds * 1000);
  expect(run.phase, BoxingPhase.timeUp);
  run.tick(run.timeUpHoldMs);
}

String _value(WidgetTester tester, String id) =>
    tester.widget<Text>(find.byKey(boxingStepperValueKey(id))).data!;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, Key key) => _tap(tester, find.byKey(key));

void _expectNoAi(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final data = text.data ?? text.textSpan?.toPlainText() ?? "";
    expect(mentionsAi(data), isFalse, reason: data);
  }
}

class _Host extends StatefulWidget {
  const _Host(this.initial, {super.key});
  final List<BoxingBlock> initial;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<BoxingBlock> blocks = [...widget.initial];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: BoxingBlocksEditor(
        blocks: blocks,
        onChanged: (next) => setState(() => blocks = next),
      ),
    );
  }
}
