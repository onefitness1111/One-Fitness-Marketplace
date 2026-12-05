import "dart:io";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/boxing/boxing_drills.dart";
import "package:onefitness/core/boxing/boxing_rounds.dart";
import "package:onefitness/core/boxing/boxing_session.dart";
import "package:onefitness/core/boxing/boxing_timer_engine.dart";
import "package:onefitness/core/supabase/supabase_service.dart";
import "package:onefitness/core/theme/app_colors.dart";
import "package:onefitness/core/utils/program_utils.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/client_record.dart";
import "package:onefitness/data/models/exercise_def.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";
import "package:onefitness/data/providers/trainer_providers.dart";
import "package:onefitness/core/boxing/shared_rounds.dart";
import "package:onefitness/features/trainer/boxing/countdown_pop.dart";
import "package:onefitness/features/trainer/boxing/boxing_timer_screen.dart";
import "package:onefitness/features/trainer/boxing/round_drill_name.dart";
import "package:onefitness/features/trainer/boxing/shared_boxing_timer_screen.dart";
import "package:onefitness/features/trainer/programs/exercise_picker_sheet.dart";
import "package:onefitness/features/trainer/programs/program_builder_screen.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppColors.apply(AppPalette.dark);
    SharedPreferences.setMockInitialValues({});
  });

  test("ten preset drills include the ones Coach Chris named", () {
    final names = kBoxingPresetDrills.map((d) => d.name).toSet();
    expect(names, containsAll([
      "Speed & Endurance",
      "Power Punches",
      "Combos",
      "Conditioning",
      "Footwork",
      "Boxing drills (general)",
      "Jab-Cross",
      "Defense & Slips",
      "Heavy Bag",
      "Shadowboxing",
    ]));
    expect(kBoxingPresetDrills, hasLength(10));
    expect(kBoxingPresetDrills.every((d) => d.isBoxingDrill), isTrue);
  });

  test("a saved drill replaces the preset with the same id", () {
    final edited = ExerciseDef(
      id: "boxing-power-punches",
      name: "Power Punches",
      movementPattern: "Conditioning",
      primaryMuscle: "Boxing",
      library: "boxing",
      description: "Coach Chris's version.",
    );
    final library = boxingDrillLibrary([
      edited,
      newBoxingDrill(id: "boxing-custom-1", title: "Uppercuts", description: "Up the middle."),
    ]);
    expect(library.firstWhere((d) => d.id == "boxing-power-punches").description, "Coach Chris's version.");
    expect(library.last.name, "Uppercuts");
    expect(library, hasLength(11));
  });

  test("16/15 is blocked and 15/15 is allowed", () {
    expect(roundsFitMessage(total: 15, used: 16), contains("16/15 isn't allowed"));
    expect(roundsFitMessage(total: 15, used: 15), isNull);
    expect(roundsUsed([
      const ExercisePrescription(id: "a", name: "A", rounds: 8),
      const ExercisePrescription(id: "b", name: "B", rounds: 8),
    ]), 16);
  });

  test("an older program day still opens, and a boxing day round-trips", () {
    final older = SupabaseService.parseStoredRecord("client-1", {
      "programDays": [
        {
          "id": "day-1",
          "title": "Legs",
          "exercises": [
            {"id": "row-1", "name": "Squat", "sets": 3, "reps": 8},
          ],
        },
      ],
    });
    expect(older.programDays.single.boxing, isNull);
    expect(older.programDays.single.exercises.single.rounds, isNull);

    final boxing = SupabaseService.parseStoredRecord("client-1", {
      "programDays": [
        {
          "id": "day-b",
          "title": "Boxing",
          "kind": "committed",
          "boxing": {"totalRounds": 15, "roundSeconds": 180, "breakSeconds": 60},
          "exercises": [
            {"id": "p", "name": "Power Punches", "rounds": 5, "boxingDrill": true},
          ],
        },
      ],
      "workoutLogs": [
        {
          "id": "log-b",
          "date": "2026-12-02",
          "programId": "stored-program",
          "programName": "Your program",
          "dayId": "day-b",
          "dayTitle": "Boxing",
          "loggedBy": "coach",
          "loggedByName": "Coach Chris",
          "exercises": [
            {"name": "Power Punches", "roundsPlanned": 5, "roundsCompleted": 4, "sets": []},
          ],
        },
      ],
    });
    expect(boxing.programDays.single.boxing!.totalRounds, 15);
    expect(boxing.programDays.single.boxing!.roundSeconds, 180);
    expect(boxing.programDays.single.exercises.single.rounds, 5);
    expect(boxing.programDays.single.exercises.single.boxingDrill, isTrue);
    expect(boxing.workoutLogs.single.exercises.single.roundsCompleted, 4);
  });

  test("a boxing day is added to the existing program, not a new one", () {
    const push = ProgramDay(id: "push", title: "Push");
    final boxing = ProgramDay(
      id: "box",
      title: "Boxing",
      boxing: const BoxingProgram(totalRounds: 6, roundSeconds: 20, breakSeconds: 10),
      exercises: const [ExercisePrescription(id: "p", name: "Power Punches", rounds: 3, boxingDrill: true)],
    );
    final client = ClientRecord(
      id: "alex",
      savedPrograms: const [
        SavedProgram(id: "prog-1", name: "Alex's program", status: "active", programDays: [push]),
      ],
      programDays: [push, boxing],
    );
    final programs = programsForCoachSession(client);
    expect(programs, hasLength(1));
    expect(programs.single.id, "prog-1");
    expect(programs.single.name, "Alex's program");
    expect(programs.single.programDays.map((d) => d.title), ["Push", "Boxing"]);
  });

  test("a client with no boxing day keeps the programs they already had", () {
    const push = ProgramDay(id: "push", title: "Push");
    final saved = [
      const SavedProgram(id: "prog-1", name: "Alex's program", status: "active", programDays: [push]),
    ];
    final client = ClientRecord(id: "alex", savedPrograms: saved, programDays: const [push]);
    expect(identical(programsForCoachSession(client), saved), isTrue);
  });

  test("each countdown beat pops in gray, settles white, then squashes out", () {
    final entry = countdownPoseAt(0);
    expect(entry.scaleX, closeTo(0.6, 0.02));
    expect(entry.color, countdownLightGray);
    expect(entry.background, countdownDarkGray);
    _expectNeutral(entry.color);
    _expectNeutral(entry.background);
    final peak = countdownPoseAt(0.16);
    expect(peak.scaleX, greaterThan(1.08));
    expect(peak.rotation.abs(), greaterThan(0.02));
    _expectNeutral(peak.color);
    final hold = countdownPoseAt(0.6);
    expect(hold.color, countdownOneText);
    expect(hold.background, countdownBackdrop);
    expect(hold.scaleX, closeTo(1, 0.02));
    expect(hold.rotation, 0);
    final exit = countdownPoseAt(0.96);
    expect(exit.color, isNot(countdownOneText));
    _expectNeutral(exit.color);
    _expectNeutral(exit.background);
    expect(exit.scaleY, lessThan(0.4));
    expect(exit.opacity, lessThan(0.5));
  });

  test("countdown is 5, 4, 3, 2, ONE, then the round, with a beep and a bell", () {
    final run = BoxingTimerRun(day: _day(roundSeconds: 20, breakSeconds: 10));
    expect(run.frame.giant, "5");
    expect(run.frame.background, countdownBackdrop);
    expect(run.frame.face, BoxingFace.countdown);
    expect(run.start(), [BoxingCue.tick]);
    expect(run.tick(1000), [BoxingCue.tick]);
    expect(run.frame.giant, "4");
    expect(run.frame.background, countdownBackdrop);
    expect(run.tick(1000), [BoxingCue.tick]);
    expect(run.frame.giant, "3");
    expect(run.frame.background, countdownBackdrop);
    expect(run.tick(1000), [BoxingCue.tick]);
    expect(run.frame.giant, "2");
    expect(run.frame.background, countdownBackdrop);
    expect(run.tick(1000), [BoxingCue.bell]);
    expect(run.frame.giant, boxingCountdownOne);
    expect(run.frame.background, countdownBackdrop);
    expect(countdownOneText, const Color(0xFFFFFFFF));
    expect(run.tick(1000), isEmpty);
    expect(run.phase, BoxingPhase.work);
    expect(run.frame.face, BoxingFace.green);
    expect(run.frame.headline, "Power Punches, Round 1 of 6");
  });

  test("round colors follow the time left, then the break names what is next", () {
    final run = BoxingTimerRun(day: _day(roundSeconds: 20, breakSeconds: 10), timeUpHoldMs: 800);
    run.skip();
    expect(run.frame.face, BoxingFace.green);
    run.tick(14000);
    expect(run.frame.face, BoxingFace.yellow);
    run.tick(3000);
    expect(run.frame.face, BoxingFace.flashYellow);
    run.tick(1500);
    expect(run.frame.face, BoxingFace.flashRed);
    final end = run.tick(1500);
    expect(end, contains(BoxingCue.bell));
    expect(run.phase, BoxingPhase.timeUp);
    expect(run.frame.face, BoxingFace.red);
    expect(run.completed["power"], 1);
    run.tick(800);
    expect(run.phase, BoxingPhase.breakTime);
    expect(run.frame.face, BoxingFace.breakDim);
    expect(run.frame.headline, "Next: Power Punches, Round 2");
    run.tick(10000);
    expect(run.phase, BoxingPhase.countdown);
    expect(run.frame.giant, "5");
    expect(run.frame.headline, "Power Punches, Round 2 of 6");
  });

  test("a warning sounds once at 10 seconds, and a skipped round does not count", () {
    final run = BoxingTimerRun(day: _day(roundSeconds: 20, breakSeconds: 10));
    run.skip();
    expect(run.tick(9000), isEmpty);
    expect(run.tick(1000), [BoxingCue.warning]);
    expect(run.tick(1000), isEmpty);
    run.skip();
    expect(run.completed["power"], isNull);
    expect(run.phase, BoxingPhase.breakTime);
  });

  test("ending logs only the rounds that finished", () {
    final day = _day(roundSeconds: 20, breakSeconds: 10);
    final run = BoxingTimerRun(day: day);
    run.skip();
    run.tick(20000);
    run.end();
    final log = boxingSessionLog(
      id: "log-1",
      date: "2026-12-02",
      programId: "prog-1",
      programName: "Alex's program",
      day: day,
      roundsCompleted: run.completed,
      loggedBy: "coach",
      loggedByName: "Coach Chris",
    );
    expect(log.programId, "prog-1");
    expect(log.exercises.map((e) => "${e.name} ${e.roundsCompleted}/${e.roundsPlanned}"), [
      "Power Punches 1/2",
      "Jab-Cross 0/2",
      "Squat 0/2",
    ]);
    final cards = workoutHistory(ClientRecord(id: "alex", workoutLogs: [log]));
    expect(cards.single.roundsLogged, 1);
    expect(cards.single.exercises.first.roundsCompleted, 1);
    expect(cards.single.exercises.first.roundsPlanned, 2);
  });

  test("clock text accepts 0:20 and 3:00", () {
    expect(parseBoxingClock("0:20"), 20);
    expect(parseBoxingClock("3:00"), 180);
    expect(parseBoxingClock("1:00"), 60);
    expect(formatBoxingClock(20), "0:20");
    expect(formatTimerRemaining(1050), "0:02");
    expect(formatTimerRemaining(0), "0:00");
  });

  testWidgets("a countdown beat is mid-pop at a tenth of a second", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: countdownBackdrop,
        body: Center(child: CountdownPop(label: "3")),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 140));
    final color = tester.widget<Text>(find.text("3")).style!.color!;
    expect(color, isNot(countdownOneText));
    _expectNeutral(color);
    await _saveShot(tester, "countdown-pop-gray");
  });

  testWidgets("the drill name is one line above the clock on a small and a large phone", (tester) async {
    final bytes = File("assets/fonts/BebasNeue-Regular.ttf").readAsBytesSync();
    final loader = FontLoader(bebasNeueFamily)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(Uint8List.fromList(bytes))));
    await loader.load();
    Future<void> check(Size size, String fileName, String drill) async {
      await tester.binding.setSurfaceSize(size);
      final day = ProgramDay(
        id: "box",
        title: "Boxing",
        boxing: const BoxingProgram(totalRounds: 6, roundSeconds: 180, breakSeconds: 60),
        exercises: [
          ExercisePrescription(id: "d", name: drill, rounds: 6, boxingDrill: true),
        ],
      );
      final run = BoxingTimerRun(day: day)..skip();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: BoxingTimerScreen(day: day, clientFirstName: "Alex", preview: run.frame),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final name = tester.getRect(find.byKey(const Key("round-drill-name")));
      final clock = tester.getRect(find.text("03:00"));
      final round = tester.getRect(find.text("ROUND 1 OF 6"));
      final client = tester.getRect(find.text("Alex"));
      final controls = tester.getRect(find.text("End session"));
      expect(round.top, greaterThan(client.bottom));
      expect(name.top, greaterThan(round.bottom - 1));
      expect(clock.top, greaterThanOrEqualTo(name.bottom - 1));
      expect(controls.top, greaterThan(clock.bottom));
      expect(name.overlaps(round), isFalse);
      expect(name.overlaps(clock), isFalse);
      expect(name.overlaps(controls), isFalse);
      final text = tester.widget<Text>(find.byKey(const Key("round-drill-name")));
      expect(text.maxLines, 1);
      expect(text.softWrap, isFalse);
      expect(text.textAlign, TextAlign.center);
      expect(text.style?.fontFamily, bebasNeueFamily);
      expect(text.style?.color, roundDrillNameColor);
      expect(text.data, drill);
      expect(text.data!.contains("\n"), isFalse);
      expect(text.style?.fontSize, lessThanOrEqualTo(drillNameMaxSize));
      if (drill == "Power Punches") {
        expect(text.style?.fontSize, greaterThan(40));
      } else {
        expect(text.style?.fontSize, lessThan(40));
      }
      await _saveShot(tester, fileName);
    }

    const phone = Size(375, 667);
    const large = Size(430, 932);
    await check(phone, "drill-name-after-phone", "Power Punches");
    await check(phone, "drill-name-after-phone-long", "Shadowboxing with slips, rolls, and a long combination");
    await check(large, "drill-name-after-large-long", "Shadowboxing with slips, rolls, and a long combination");
    addTearDown(() => tester.binding.setSurfaceSize(null));
  });

  testWidgets("the timer shows ONE, then green, yellow, red, and the break", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final day = _day(roundSeconds: 20, breakSeconds: 10);

    Future<void> shot(String name, BoxingTimerFrame frame) async {
      await tester.pumpWidget(_frame(frame));
      await tester.pump();
      await _saveShot(tester, name);
    }

    final opening = BoxingTimerRun(day: day)..start();
    opening.tick(4000);
    expect(opening.frame.giant, "ONE");
    expect(opening.frame.background, countdownBackdrop);
    await shot("countdown-one-white-settled", opening.frame);
    final one = tester.widget<Text>(find.text("ONE"));
    expect(one.style?.color, countdownOneText);

    await tester.pumpWidget(MaterialApp(
      home: SharedBoxingTimerScreen(
        program: day.boxing!,
        plans: [
          ClientBoxingPlan(
            clientId: "alex",
            firstName: "Alex",
            programId: "prog",
            programName: "Boxing",
            day: day,
            drills: const [ClientDrillPlan(id: "power", name: "Power Punches", plannedRounds: 2)],
          ),
        ],
        preview: opening.frame,
      ),
    ));
    await tester.pump();
    expect(tester.widget<Text>(find.text("ONE")).style?.color, countdownOneText);
    expect(opening.frame.background, countdownBackdrop);

    final green = BoxingTimerRun(day: day)..skip();
    expect(findNothingYet(green), BoxingFace.green);
    await shot("boxing-timer-green", green.frame);

    green.tick(14000);
    expect(green.frame.face, BoxingFace.yellow);
    await shot("boxing-timer-yellow", green.frame);

    green.tick(4500);
    expect(green.frame.face, BoxingFace.flashRed);
    await shot("boxing-timer-red-flash", green.frame);

    green.tick(2000);
    expect(green.frame.face, BoxingFace.red);
    await shot("boxing-timer-red", green.frame);

    green.tick(800);
    expect(green.frame.headline, "Next: Power Punches, Round 2");
    await shot("boxing-timer-break", green.frame);

    expect(find.text("Pause"), findsOneWidget);
    expect(find.text("Skip round"), findsOneWidget);
    expect(find.text("End session"), findsOneWidget);
  });

  testWidgets("countdown on the live timer ticks through to ONE", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: BoxingTimerScreen(day: _day(roundSeconds: 20, breakSeconds: 10), timeUpHoldMs: 100),
    ));
    expect(find.text("5"), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("4"), findsWidgets);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text("ONE"), findsWidgets);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("ROUND 1 OF 6"), findsOneWidget);
    expect(find.textContaining("Punches"), findsWidgets);
    expect(find.text("00:20"), findsOneWidget);
  });

  testWidgets("the training day shows the boxing setup, the rounds, and blocks 7/6", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final day = ProgramDay(
      id: "box",
      title: "Boxing",
      boxing: const BoxingProgram(totalRounds: 6, roundSeconds: 20, breakSeconds: 10),
      exercises: const [
        ExercisePrescription(id: "a", name: "Power Punches", rounds: 3, boxingDrill: true),
        ExercisePrescription(id: "b", name: "Jab-Cross", rounds: 2, boxingDrill: true),
        ExercisePrescription(id: "c", name: "Squat", rounds: 1, group: "Quads"),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        trainerClientRecordsProvider.overrideWith(() => _Records({
          "alex": ClientRecord(id: "alex", programDays: [day]),
        })),
      ],
      child: const MaterialApp(home: Scaffold(body: ProgramBuilderScreen(clientId: "alex"))),
    ));
    await tester.pump();
    await tester.tap(find.text("Boxing"));
    await tester.pumpAndSettle();
    expect(find.text("+ New boxing program"), findsNothing);
    expect(find.text("Boxing setup"), findsOneWidget);
    expect(find.text("Add exercise"), findsOneWidget);
    expect(find.text("/ 6 rounds"), findsWidgets);
    await _saveShot(tester, "boxing-builder");

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), "4");
    await tester.pump();
    expect(find.textContaining("7/6 isn't allowed"), findsOneWidget);
    await _saveShot(tester, "boxing-rounds-blocked");
  });

  testWidgets("add exercise opens on gym exercises with a boxing drills toggle", (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        exerciseCatalogProvider.overrideWith(() => _Catalog(const [
          ExerciseDef(id: "squat", name: "Back Squat", movementPattern: "Squat", primaryMuscle: "Quads"),
        ])),
      ],
      child: const MaterialApp(home: Scaffold(body: _OpenPicker())),
    ));
    await tester.tap(find.text("Open"));
    await tester.pumpAndSettle();
    expect(find.text("Gym exercises"), findsOneWidget);
    expect(find.text("Boxing drills"), findsOneWidget);
    expect(find.text("Back Squat"), findsOneWidget);
    await tester.tap(find.text("Boxing drills"));
    await tester.pumpAndSettle();
    expect(find.text("Power Punches"), findsOneWidget);
    expect(find.text("Create boxing drill"), findsOneWidget);
    expect(find.text("Back Squat"), findsNothing);
    await _saveShot(tester, "boxing-drill-library");
  });
}

BoxingFace findNothingYet(BoxingTimerRun run) => run.frame.face;

ProgramDay _day({required int roundSeconds, required int breakSeconds}) {
  return ProgramDay(
    id: "box",
    title: "Boxing",
    boxing: BoxingProgram(totalRounds: 6, roundSeconds: roundSeconds, breakSeconds: breakSeconds),
    exercises: const [
      ExercisePrescription(id: "power", name: "Power Punches", rounds: 2, boxingDrill: true),
      ExercisePrescription(id: "jab", name: "Jab-Cross", rounds: 2, boxingDrill: true),
      ExercisePrescription(id: "squat", name: "Squat", rounds: 2),
    ],
  );
}

Widget _frame(BoxingTimerFrame frame) {
  return MaterialApp(
    home: BoxingTimerScreen(
      day: _day(roundSeconds: 20, breakSeconds: 10),
      preview: frame,
    ),
  );
}

class _Records extends TrainerClientRecordsNotifier {
  _Records(this.data);
  final Map<String, ClientRecord> data;
  @override
  Map<String, ClientRecord> build() => data;
}

class _Catalog extends ExerciseCatalogNotifier {
  _Catalog(this.items);
  final List<ExerciseDef> items;
  @override
  List<ExerciseDef> build() => items;
}

class _OpenPicker extends StatelessWidget {
  const _OpenPicker();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton(
        onPressed: () => showExercisePickerSheet(context, boxingToggle: true),
        child: const Text("Open"),
      ),
    );
  }
}

Future<void> _saveShot(WidgetTester tester, String name) async {
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1.5));
  final data = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  final bytes = data!.buffer.asUint8List();
  final dir = Directory("/opt/cursor/artifacts");
  if (!dir.existsSync()) dir.createSync(recursive: true);
  File("${dir.path}/$name.png").writeAsBytesSync(bytes);
}

void _expectNeutral(Color color) {
  final red = (color.r * 255).round();
  final green = (color.g * 255).round();
  final blue = (color.b * 255).round();
  expect(red, green);
  expect(green, blue);
}
