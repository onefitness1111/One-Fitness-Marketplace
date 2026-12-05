import "dart:convert";

import "package:flutter_test/flutter_test.dart";
import "package:onefitness/core/programs/plan_template.dart";
import "package:onefitness/core/utils/ai_visibility.dart";
import "package:onefitness/data/models/boxing_program.dart";
import "package:onefitness/data/models/exercise_prescription.dart";
import "package:onefitness/data/models/program_day.dart";
import "package:onefitness/data/models/saved_program.dart";

void main() {
  TemplateIdFactory sequence(String prefix) {
    var n = 0;
    return () => "$prefix-${n++}";
  }

  Map<String, dynamic> gymDay() => {
        "id": "day-gym",
        "title": "Lower body",
        "kind": "suggested",
        "rationale": "Because of this client's back.",
        "assignedClientId": "client-1",
        "assignedClientName": "Alex Example",
        "programNote": "Her intake said the pain is new.",
        "workoutLogs": [
          {"weight": "200", "completed": true},
        ],
        "exercises": [
          {
            "id": "ex-1",
            "name": "Hip hinge",
            "exerciseId": "hinge-catalog",
            "sets": 4,
            "reps": 12,
            "weight": "95",
            "time": "30s",
            "rest": "60s",
            "distance": "1 mi",
            "notes": "Brace the core",
            "notesByCoach": true,
            "laterality": "bilateral",
            "supersetId": "ss-1",
            "clientFlag": {"note": "Hurt on the third set", "at": "Tuesday"},
            "rationale": "Chosen for this client's pain.",
          },
          {
            "id": "ex-2",
            "name": "Split squat",
            "exerciseId": "split-catalog",
            "sets": 3,
            "reps": 8,
            "weight": "40",
            "time": "45s",
            "rest": "90s",
            "supersetId": "ss-1",
          },
        ],
      };

  Map<String, dynamic> boxingDay() => {
        "id": "day-box",
        "title": "Boxing",
        "kind": "committed",
        "exercises": [
          {
            "id": "drill-1",
            "name": "Heavy Bag",
            "rounds": 3,
            "boxingDrill": true,
            "time": "3:00",
            "rest": "1:00",
          },
        ],
        "boxing": {
          "totalRounds": 6,
          "roundSeconds": 180,
          "breakSeconds": 60,
          "split": "bag then mitts",
          "blocks": [
            {
              "id": "b1",
              "name": "Bag",
              "rounds": 3,
              "roundSeconds": 180,
              "restSeconds": 60,
              "split": "3 then 3",
            },
            {
              "id": "b2",
              "name": "Mitts",
              "rounds": 3,
              "workSeconds": 120,
              "rest": "30s",
            },
          ],
        },
      };

  PlanTemplate buildTemplate() => capturePlanTemplate(
        days: [gymDay(), boxingDay()],
        name: "  Lower back pain beginner  ",
        note: "  Easy hinge  ",
        coachId: "coach-1",
        coachName: "Coach Chris",
        id: "tpl-1",
        createdAt: "Dec 5",
        newId: sequence("tpl"),
      );

  test("a template keeps structure and clears times, rest, and load", () {
    final source = [gymDay(), boxingDay()];
    final template = capturePlanTemplate(
      days: source,
      name: "Lower back pain beginner",
      note: "Easy hinge",
      coachId: "coach-1",
      id: "tpl-1",
      newId: sequence("tpl"),
    );

    source.first["title"] = "Changed after save";
    final gym = template.days.first;
    final exercises = gym["exercises"] as List;
    final first = exercises.first as Map;
    final second = exercises[1] as Map;
    expect(gym["title"], "Lower body");
    expect(gym["kind"], "suggested");
    expect(gym.containsKey("rationale"), isFalse);
    expect(gym.containsKey("assignedClientId"), isFalse);
    expect(gym.containsKey("assignedClientName"), isFalse);
    expect(gym.containsKey("programNote"), isFalse);
    expect(gym.containsKey("workoutLogs"), isFalse);
    expect(first["name"], "Hip hinge");
    expect(first["exerciseId"], "hinge-catalog");
    expect(first["sets"], 4);
    expect(first["reps"], 12);
    expect(first["notes"], "Brace the core");
    expect(first["weight"], isNull);
    expect(first["time"], isNull);
    expect(first["rest"], isNull);
    expect(first["distance"], isNull);
    expect(first.containsKey("clientFlag"), isFalse);
    expect(first.containsKey("rationale"), isFalse);
    expect(first["id"], isNot("ex-1"));
    expect(second["supersetId"], first["supersetId"]);
    expect(first["supersetId"], isNot("ss-1"));
    expect(gym["id"], isNot("day-gym"));

    final boxing = template.days[1]["boxing"] as Map;
    final blocks = boxing["blocks"] as List;
    final bag = blocks.first as Map;
    final mitts = blocks[1] as Map;
    expect(boxing["totalRounds"], 6);
    expect(boxing["roundSeconds"], isNull);
    expect(boxing["breakSeconds"], isNull);
    expect(boxing["split"], "bag then mitts");
    expect(bag["name"], "Bag");
    expect(bag["rounds"], 3);
    expect(bag["split"], "3 then 3");
    expect(bag["roundSeconds"], isNull);
    expect(bag["restSeconds"], isNull);
    expect(bag["id"], isNot("b1"));
    expect(mitts["name"], "Mitts");
    expect(mitts["rounds"], 3);
    expect(mitts["workSeconds"], isNull);
    expect(mitts["rest"], isNull);
    expect((template.days[1]["exercises"] as List).first["rounds"], 3);
    expect(template.name, "Lower back pain beginner");
    expect(template.note, "Easy hinge");
  });

  test("a title is required", () {
    expect(templateNameError("  "), "Give the template a title.");
    expect(
      () => capturePlanTemplate(
        days: [gymDay()],
        name: " ",
        coachId: "coach-1",
        id: "tpl-1",
        newId: sequence("tpl"),
      ),
      throwsArgumentError,
    );
  });

  test("the client copy, the template, and a second copy do not share edits", () {
    final template = buildTemplate();
    final templateJson = jsonEncode(template.days);
    final first = programFromPlanTemplate(
      template: template,
      programId: "program-a",
      clientId: "client-9",
      clientName: "Alex Example",
      coachName: "Coach Chris",
      createdAt: "Dec 5",
      newId: sequence("a"),
    );
    final second = programFromPlanTemplate(
      template: template,
      programId: "program-b",
      clientId: "client-10",
      clientName: "Blair Example",
      newId: sequence("b"),
    );

    expect(first.id, isNot(second.id));
    expect(first.id, isNot(template.id));
    expect(first.sourceTemplateId, template.id);
    expect(first.assignedClientId, "client-9");
    expect(jsonEncode(template.days).contains("client-9"), isFalse);
    expect(jsonEncode(template.days).contains("Alex Example"), isFalse);
    expect(first.programDays.first.id, isNot(second.programDays.first.id));
    expect(first.programDays.first.id, isNot(template.days.first["id"]));
    expect(first.programDays[1].isBoxingDay, isTrue);
    expect(first.programDays[1].boxingClocksUnset, isTrue);
    expect(first.programDays[1].boxing!.totalRounds, 6);
    expect(first.programDays[1].boxingPayload!["split"], "bag then mitts");
    expect((first.programDays[1].boxingPayload!["blocks"] as List).length, 2);

    final editedDays = [
      first.programDays.first.copyWith(
        title: "Client edit",
        exercises: [
          first.programDays.first.exercises.first.copyWith(name: "Client hinge", time: "40s", rest: "75s"),
          ...first.programDays.first.exercises.skip(1),
        ],
      ),
      first.programDays[1],
    ];
    final edited = first.copyWith(programDays: editedDays, name: "Alex's plan");
    expect(jsonEncode(template.days), templateJson);
    expect(second.programDays.first.title, "Lower body");
    expect(second.programDays.first.exercises.first.name, "Hip hinge");
    expect(edited.programDays.first.title, "Client edit");

    (template.days.first["exercises"] as List).first["name"] = "Template edit";
    template.days.first["title"] = "Template day";
    expect(edited.programDays.first.title, "Client edit");
    expect(edited.programDays.first.exercises.first.name, "Client hinge");
    expect(second.programDays.first.title, "Lower body");
    expect(second.programDays.first.exercises.first.name, "Hip hinge");
    expect(edited.sourceTemplateId, template.id);
  });

  test("saving stays off until time and rest are filled, and weight can stay blank", () {
    final template = buildTemplate();
    final program = programFromPlanTemplate(
      template: template,
      programId: "program-a",
      newId: sequence("a"),
    );
    final open = templateFill(program.programDays);
    expect(open.canSave, isFalse);
    expect(open.blocking.any((line) => line.contains("add a time")), isTrue);
    expect(open.blocking.any((line) => line.contains("add a rest")), isTrue);
    expect(open.blocking.any((line) => line.contains("round length")), isTrue);
    expect(open.blocking.any((line) => line.toLowerCase().contains("weight")), isFalse);
    expect(open.openWeights, greaterThan(0));
    expect(templateFillBanner(open), contains("Weight and distance are blank"));

    final gym = program.programDays.first;
    final filledGym = gym.copyWith(
      exercises: [
        for (final exercise in gym.exercises)
          exercise.boxingDrill
              ? exercise
              : exercise.copyWith(time: "30s", rest: "60s"),
      ],
    );
    final boxing = program.programDays[1].copyWith(
      boxing: const BoxingProgram(totalRounds: 6, roundSeconds: 180, breakSeconds: 45),
    );
    final filled = templateFill([filledGym, boxing]);
    expect(filled.canSave, isTrue);
    expect(filled.openWeights, greaterThan(0));
    expect(boxing.boxingClocksUnset, isFalse);
    expect(boxing.boxingPayload!["blocks"], isNotEmpty);
    expect(boxing.boxing!.roundSeconds, 180);
  });

  test("a typed program captures the same blanks and keeps coach cues", () {
    final program = SavedProgram(
      id: "client-program",
      name: "Alex's plan",
      assignedClientId: "client-1",
      assignedClientName: "Alex Example",
      programNote: "Built around her intake.",
      programDays: [
        ProgramDay(
          id: "d1",
          title: "Hinge",
          exercises: const [
            ExercisePrescription(
              id: "e1",
              name: "Hip hinge",
              sets: 3,
              reps: 10,
              weight: "100",
              time: "30s",
              rest: "60s",
              notes: "Soft knees",
              notesByCoach: true,
            ),
          ],
        ),
      ],
    );
    final template = captureProgramAsTemplate(
      program: program,
      name: "Hinge beginner",
      coachId: "coach-1",
      id: "tpl-2",
      newId: sequence("tpl"),
    );
    final exercise = (template.days.single["exercises"] as List).single as Map;
    expect(exercise["sets"], 3);
    expect(exercise["reps"], 10);
    expect(exercise["notes"], "Soft knees");
    expect(exercise["time"], isNull);
    expect(exercise["rest"], isNull);
    expect(exercise["weight"], isNull);
    expect(jsonEncode(template.days).contains("Alex"), isFalse);
    expect(jsonEncode(template.days).contains("client-1"), isFalse);
    expect(jsonEncode(template.days).contains("intake"), isFalse);
  });

  test("blank boxing clocks stay on the stored object and keep extra blocks", () {
    final day = ProgramDay(
      id: "box",
      title: "Boxing",
      boxing: const BoxingProgram(totalRounds: 6, roundSeconds: 0, breakSeconds: 0),
      boxingClocksUnset: true,
      boxingPayload: {
        "totalRounds": 6,
        "roundSeconds": 180,
        "breakSeconds": 60,
        "blocks": [
          {"id": "b1", "name": "Bag", "rounds": 6, "roundSeconds": 180},
        ],
      },
    );
    final stored = boxingStorageMap(day);
    expect(stored["roundSeconds"], isNull);
    expect(stored["breakSeconds"], isNull);
    expect(stored["totalRounds"], 6);
    expect((stored["blocks"] as List).first["name"], "Bag");
    expect((stored["blocks"] as List).first["rounds"], 6);

    final read = readBoxingDay(stored);
    expect(read.clocksUnset, isTrue);
    expect(read.program!.totalRounds, 6);
    expect(read.payload!["blocks"], hasLength(1));

    final again = programDayFromMap({"id": "box", "title": "Boxing", "exercises": [], "boxing": stored});
    expect(again.boxingClocksUnset, isTrue);
    expect(again.boxingPayload!["blocks"], hasLength(1));
  });

  test("a template keeps each boxing block and its drill name, with the clocks blank", () {
    final template = capturePlanTemplate(
      days: [
        {
          "id": "day-box",
          "title": "Boxing",
          "exercises": [],
          "boxing": {
            "totalRounds": 6,
            "roundSeconds": 180,
            "breakSeconds": 60,
            "blocks": [
              {"rounds": 3, "roundSeconds": 180, "breakSeconds": 60, "drillName": "Jab"},
              {"rounds": 3, "roundSeconds": 120, "breakSeconds": 30, "drillName": "Heavy bag"},
            ],
          },
        },
      ],
      name: "Boxing beginner",
      coachId: "coach-1",
      id: "tpl-b",
      newId: sequence("blk"),
    );
    final stored = (template.days.single["boxing"] as Map)["blocks"] as List;
    expect((stored[0] as Map)["drillName"], "Jab");
    expect((stored[0] as Map)["rounds"], 3);
    expect((stored[0] as Map)["roundSeconds"], isNull);
    expect((stored[0] as Map)["breakSeconds"], isNull);
    expect((stored[1] as Map)["drillName"], "Heavy bag");

    final program = programFromPlanTemplate(
      template: template,
      programId: "program-box",
      newId: sequence("copy"),
    );
    final blocks = program.programDays.single.boxing!.blocks;
    expect(program.programDays.single.boxingClocksUnset, isTrue);
    expect(blocks, hasLength(2));
    expect(blocks[0].rounds, 3);
    expect(blocks[0].drillName, "Jab");
    expect(blocks[0].workUnset, isTrue);
    expect(blocks[0].restUnset, isTrue);
    expect(blocks[1].drillName, "Heavy bag");
    expect(templateFill(program.programDays).canSave, isFalse);

    final filled = program.programDays.single.copyWith(
      boxing: BoxingProgram.fromBlocks(const [
        BoxingBlock(rounds: 3, roundSeconds: 180, breakSeconds: 60, drillName: "Jab"),
        BoxingBlock(rounds: 3, roundSeconds: 120, breakSeconds: 45, drillName: "Heavy bag"),
      ]),
    );
    expect(filled.boxingClocksUnset, isFalse);
    expect(filled.boxing!.blocks[1].breakSeconds, 45);
    expect(templateFill([filled]).canSave, isTrue);
    expect(jsonEncode(template.days).contains("180"), isFalse);
  });

  test("an older boxing day with one clock stays one block", () {
    final template = capturePlanTemplate(
      days: [
        {
          "id": "day-box",
          "title": "Boxing",
          "exercises": [],
          "boxing": {"totalRounds": 12, "roundSeconds": 180, "breakSeconds": 60},
        },
      ],
      name: "Old boxing",
      coachId: "coach-1",
      id: "tpl-old",
      newId: sequence("old"),
    );
    expect((template.days.single["boxing"] as Map).containsKey("blocks"), isFalse);
    expect((template.days.single["boxing"] as Map)["roundSeconds"], isNull);
    expect((template.days.single["boxing"] as Map)["totalRounds"], 12);

    final program = programFromPlanTemplate(
      template: template,
      programId: "program-old",
      newId: sequence("old-copy"),
    );
    final block = program.programDays.single.boxing!.blocks.single;
    expect(block.rounds, 12);
    expect(block.workUnset, isTrue);
    expect(block.restUnset, isTrue);
    expect(templateFill(program.programDays).canSave, isFalse);

    final saved = readBoxingDay({"totalRounds": 12, "roundSeconds": 180, "breakSeconds": 0});
    expect(saved.clocksUnset, isFalse);
    expect(saved.program!.blocks, isEmpty);
    expect(saved.program!.effectiveBlocks.single.roundSeconds, 180);
    expect(saved.program!.effectiveBlocks.single.breakSeconds, 0);

    final timed = readBoxingDay({
      "totalRounds": 6,
      "roundSeconds": 180,
      "breakSeconds": 60,
      "blocks": [
        {"rounds": 3, "roundSeconds": 180, "breakSeconds": 60, "drillName": "Jab"},
        {"rounds": 3, "roundSeconds": 120, "breakSeconds": 30, "drillName": "Bag"},
      ],
    });
    expect(timed.clocksUnset, isFalse);
    expect(timed.program!.blocks, hasLength(2));
    expect(timed.program!.blockDrillName(1), "Jab");
    expect(timed.program!.roundSecondsFor(4), 120);
  });

  test("a real break of zero is not treated as blank", () {
    final read = readBoxingDay({"totalRounds": 6, "roundSeconds": 180, "breakSeconds": 0});
    expect(read.clocksUnset, isFalse);
    expect(read.program!.breakSeconds, 0);
    final day = ProgramDay(id: "box", title: "Boxing", boxing: read.program, boxingClocksUnset: read.clocksUnset);
    expect(templateFill([day]).blocking.any((line) => line.contains("round length")), isFalse);
  });

  test("every coach can use a template, and only its author or the owner can change it", () {
    expect(
      canManagePlanTemplate(templateCoachId: "coach-1", viewerId: "coach-1", isOwner: false),
      isTrue,
    );
    expect(
      canManagePlanTemplate(templateCoachId: "coach-1", viewerId: "coach-2", isOwner: false),
      isFalse,
    );
    expect(
      canManagePlanTemplate(templateCoachId: "coach-1", viewerId: "coach-2", isOwner: true),
      isTrue,
    );
    expect(
      canManagePlanTemplate(templateCoachId: "coach-1", viewerId: null, isOwner: false),
      isFalse,
    );
    expect(
      canManagePlanTemplate(templateCoachId: "coach-1", viewerId: "  ", isOwner: false),
      isFalse,
    );
    expect(templateCoachCredit("Coach Chris"), "Coach Chris");
    expect(templateCoachCredit("  Owner  "), "Owner");
    expect(templateCoachCredit(""), "");
    expect(templateCoachCredit(null), "");
    expect(templateCoachCredit("coach@gym.com"), "");
  });

  test("template copy does not say AI", () {
    for (final text in [
      kTemplateSaveHelp,
      kTemplateUseHelp,
      kTemplateListHelp,
      kTemplateFillIntro,
      kTemplateWeightHint,
      templateNameError(" ")!,
      templateFillBanner(templateFill(const [])),
    ]) {
      expect(mentionsAi(text), isFalse, reason: text);
    }
  });
}
