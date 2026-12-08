import assert from "node:assert/strict";
import test from "node:test";
import {
  activeDaysLine,
  committedDayCount,
  exercisesForRepCheck,
  isGymType,
  isLiftType,
  isLightType,
  ladderFor,
  planPromotion,
  planSuggestedSlots,
  resolveCommittedDays,
  weeklyDaysFromMembership,
} from "./suggested_days.mjs";

const LADDERS = ["tone", "muscle", "strength", "recomp", "general", "endurance"];

function answersFor(ladder, experience = "Intermediate", extra = {}) {
  const goals = {
    tone: ["Fat Loss"],
    muscle: ["Muscle Gain"],
    strength: ["Strength"],
    recomp: ["Body Recomposition"],
    general: ["General Health"],
    endurance: ["Endurance"],
  };
  return { primaryGoal: goals[ladder], experience, daysPerWeek: "3", age: "35", ...extra };
}

function counted(plan) {
  return plan.slots;
}

test("every goal at 1 to 6 committed days fills the gap with gym sessions", () => {
  for (const ladder of LADDERS) {
    for (let days = 1; days <= 6; days++) {
      const plan = planSuggestedSlots(answersFor(ladder), days);
      const label = `${ladder} @ ${days}`;
      assert.equal(plan.hardStop, false, label);
      assert.equal(plan.ladder, ladder, label);
      assert.equal(JSON.stringify(plan).includes(" AI "), false, label);
      assert.ok(plan.steps, label);
      assert.match(plan.steps.text, /Daily steps/, label);
      assert.match(plan.reasons.join(" "), /gym|Optional extras|seventh day/i, label);

      if (days < 5) {
        assert.equal(counted(plan).length, 5 - days, label);
        for (const entry of counted(plan)) {
          assert.equal(isGymType(entry.type), true, `${label} ${entry.type} should be a gym session`);
          assert.equal(isLightType(entry.type), false, `${label} light type filled the gap`);
        }
        assert.equal(counted(plan)[0].startHere, true, label);
      } else {
        assert.equal(counted(plan).length, 0, label);
      }

      if (days < 4) assert.equal(plan.extras.length, 0, label);
      if (days === 4 || days === 5) {
        assert.ok(plan.extras.length <= 1, label);
        if (plan.extras.length) assert.equal(isLightType(plan.extras[0].type), true, label);
        assert.equal(plan.extras[0]?.countsTowardFive, false, label);
      }
      if (days >= 6) assert.equal(plan.extras.length, 0, label);
      assert.ok(days + counted(plan).length + plan.extras.length <= 6, label);

      const cap = ladder === "tone" || ladder === "endurance" ? 60 : 45;
      for (const entry of [...counted(plan), ...plan.extras]) {
        if (entry.type === "zone2" || entry.type === "intervals" || isLightType(entry.type)) {
          assert.ok(entry.minutes <= cap, `${label} ${entry.type} ${entry.minutes} min`);
        }
        if (entry.type === "intervals") assert.equal(entry.effort, "hard", label);
      }
      const hard = [...counted(plan), ...plan.extras].filter((entry) => entry.effort === "hard" || entry.type === "intervals");
      assert.ok(hard.length <= 1, label);
    }
  }
});

test("lifts come before gym cardio, and walks do not fill an intermediate week", () => {
  const plan = planSuggestedSlots(answersFor("tone"), 1);
  assert.equal(plan.slots[0].type, "lift");
  assert.equal(plan.slots[1].type, "lift");
  assert.ok(plan.slots.slice(2).every((entry) => entry.type === "zone2" || entry.type === "intervals"));
  assert.equal(plan.slots.some((entry) => isLightType(entry.type)), false);

  const strength = planSuggestedSlots(answersFor("strength"), 2);
  assert.equal(strength.slots[0].type, "lift");
  assert.ok(strength.slots.every((entry) => isGymType(entry.type)));
});

test("fat loss and endurance cardio can run longer than the other goals", () => {
  const fatLoss = planSuggestedSlots(answersFor("tone"), 4);
  assert.equal(fatLoss.slots.length, 1);
  assert.equal(fatLoss.slots[0].type, "zone2");
  assert.ok(fatLoss.slots[0].minutes > 45);
  assert.ok(fatLoss.slots[0].minutes <= 60);

  const endurance = planSuggestedSlots(answersFor("endurance"), 4);
  assert.equal(endurance.slots[0].type, "zone2");
  assert.ok(endurance.slots[0].minutes <= 60);
  assert.ok(endurance.slots[0].minutes >= 50);

  const muscle = planSuggestedSlots(answersFor("muscle"), 4);
  assert.ok(muscle.slots[0].minutes <= 45);
  const recomp = planSuggestedSlots(answersFor("recomp"), 4);
  assert.ok(recomp.slots[0].minutes <= 45);
});

test("beginners still get gym sessions, plus a step recommendation", () => {
  for (const ladder of LADDERS) {
    const plan = planSuggestedSlots(answersFor(ladder, "Beginner"), 1);
    assert.equal(plan.beginner, true, ladder);
    assert.equal(plan.slots.length, 4, ladder);
    for (const entry of plan.slots) {
      assert.equal(isGymType(entry.type), true, ladder);
      assert.notEqual(entry.type, "lift", ladder);
      assert.equal(isLightType(entry.type), false, ladder);
    }
    // Endurance's one support lift is already the committed day, so the
    // extras are gym cardio. Every other goal still adds an easy practice lift.
    if (ladder !== "endurance") {
      assert.ok(plan.slots.some((entry) => entry.type === "practice_lift"), ladder);
    }
    assert.match(plan.steps.text, /Walking between gym days/);
    assert.match(plan.steps.text, /Daily steps/);
    assert.equal(plan.extras.length, 0, ladder);
  }
});

test("a blank experience is treated as a beginner gym week", () => {
  const plan = planSuggestedSlots({ primaryGoal: ["Fat Loss"] }, 3);
  assert.equal(plan.beginner, true);
  assert.ok(plan.slots.every((entry) => isGymType(entry.type)));
});

test("focus muscles replace suggested lifts with gym conditioning", () => {
  for (const ladder of ["tone", "muscle", "strength", "recomp"]) {
    const plan = planSuggestedSlots(answersFor(ladder, "Advanced", { improve: "glutes and shoulders" }), 1);
    assert.equal(plan.focusNamed, true, ladder);
    assert.equal(plan.slots.length, 4, ladder);
    for (const entry of plan.slots) {
      assert.equal(isLiftType(entry.type), false, ladder);
      assert.equal(isGymType(entry.type), true, ladder);
      assert.equal(isLightType(entry.type), false, ladder);
    }
    assert.match(plan.reasons.join(" "), /focus muscles were named/);
  }
});

test("poor sleep and a minor injury keep the days and make one of them gentler", () => {
  for (const extra of [{ sleep: "5" }, { currentInjuries: "sore knee" }, { limitations: "can't overhead press" }]) {
    const plan = planSuggestedSlots(answersFor("tone", "Intermediate", extra), 2);
    assert.equal(plan.slots.length, 3);
    assert.ok(plan.slots.some((entry) => isLightType(entry.type)));
    assert.ok(plan.slots.some((entry) => isGymType(entry.type)));
    assert.ok(plan.slots.every((entry) => entry.effort !== "hard"));
  }
});

test("a hard training block stays in the gym and just gets easier", () => {
  const plan = planSuggestedSlots(answersFor("tone", "Advanced", { style: ["HIIT"] }), 2);
  assert.equal(plan.slots.length, 3);
  assert.ok(plan.slots.every((entry) => isGymType(entry.type)));
  assert.equal(plan.slots.some((entry) => isLightType(entry.type)), false);
  assert.equal(plan.slots.some((entry) => entry.type === "intervals"), false);
});

test("hard safety stops suggest nothing", () => {
  for (const answers of [
    { primaryGoal: ["Injury Recovery"], experience: "Advanced" },
    { primaryGoal: ["Fat Loss"], experience: "Advanced", redFlags: "chest pain on the rower" },
  ]) {
    const plan = planSuggestedSlots(answers, 3);
    assert.equal(plan.hardStop, true);
    assert.equal(plan.slots.length, 0);
    assert.equal(plan.extras.length, 0);
    assert.equal(plan.steps, null);
  }
  const cleared = planSuggestedSlots({ primaryGoal: ["Fat Loss"], experience: "Intermediate", redFlags: "no" }, 3);
  assert.equal(cleared.hardStop, false);
  assert.equal(cleared.slots.length, 2);
});

test("past five committed days is steps plus at most one recovery extra, never a seventh day", () => {
  const five = planSuggestedSlots(answersFor("muscle"), 5);
  assert.equal(five.slots.length, 0);
  assert.equal(five.extras.length, 1);
  assert.equal(isLightType(five.extras[0].type), true);
  assert.equal(five.extras[0].countsTowardFive, false);
  assert.ok(five.steps);

  const six = planSuggestedSlots(answersFor("endurance"), 6);
  assert.equal(six.slots.length, 0);
  assert.equal(six.extras.length, 0);
  assert.ok(six.steps);
  assert.match(six.reasons.join(" "), /seventh day is never suggested/);
});

test("ladder choice follows the goal, and endurance overrides a mixed pick", () => {
  assert.equal(ladderFor({ primaryGoal: ["Mobility/Flexibility"] }), "general");
  assert.equal(ladderFor({ primaryGoal: ["Strength", "Muscle Gain"] }), "muscle");
  assert.equal(ladderFor({ primaryGoal: ["Strength", "Toning / Leaning Out"] }), "recomp");
  assert.equal(ladderFor({ primaryGoal: ["Muscle Gain", "Endurance"] }), "endurance");
  assert.equal(ladderFor({ primaryGoal: ["Fat Loss"], success: "I want to finish a half marathon" }), "endurance");
  assert.equal(ladderFor({ primaryGoal: ["Athletic Performance"] }), "endurance");
});

test("committed days are the higher of the intake and a monthly membership", () => {
  assert.equal(committedDayCount(""), 3);
  assert.equal(committedDayCount("a couple"), 3);
  assert.equal(committedDayCount("7"), 6);
  assert.equal(committedDayCount("4"), 4);
  assert.equal(weeklyDaysFromMembership("package", 20), null);
  assert.equal(weeklyDaysFromMembership("membership", 0), null);
  assert.equal(weeklyDaysFromMembership("membership", 8), 2);
  assert.equal(weeklyDaysFromMembership("membership", 10), 2);
  assert.equal(weeklyDaysFromMembership("membership", 12), 3);
  assert.equal(weeklyDaysFromMembership("membership", 16), 4);
  assert.equal(weeklyDaysFromMembership("membership", 20), 5);

  const raised = resolveCommittedDays("2", "membership", 16);
  assert.equal(raised.committed, 4);
  assert.equal(raised.raisedByMembership, true);

  const intakeWins = resolveCommittedDays("5", "membership", 8);
  assert.equal(intakeWins.committed, 5);
  assert.equal(intakeWins.raisedByMembership, false);

  assert.equal(resolveCommittedDays("2", "package", 20).committed, 2);
  assert.equal(resolveCommittedDays("", null, null).committed, 3);
  assert.equal(resolveCommittedDays("7", "membership", 20).committed, 6);
});

test("the meter line counts only the days that fill toward five", () => {
  assert.equal(activeDaysLine(3, 2), "3 committed + 2 suggested = 5 active days");
  assert.equal(activeDaysLine(5, 1), null);
  assert.equal(activeDaysLine(2, 0), null);
});

test("promotion keeps a lift day's id and asks the generator only for the days it cannot promote", () => {
  const days = [
    { id: "c1", kind: "committed" },
    { id: "c2", kind: "committed" },
    { id: "lift", kind: "suggested", suggestionType: "lift", priority: 1, countsTowardFive: true },
    { id: "cardio", kind: "suggested", suggestionType: "zone2", priority: 2, countsTowardFive: true },
    { id: "walk", kind: "suggested", suggestionType: "walk", priority: 3, countsTowardFive: false },
  ];
  const up = planPromotion(days, 3, false);
  assert.deepEqual(up.promoteIds, ["lift"]);
  assert.equal(up.generateCount, 0);
  assert.equal(up.dropIds.includes("lift"), false);
  assert.equal(up.dropIds.includes("cardio"), false);

  const twoMore = planPromotion(days, 4, false);
  assert.deepEqual(twoMore.promoteIds, ["lift"]);
  assert.equal(twoMore.generateCount, 1);

  const focus = planPromotion(days, 3, true);
  assert.deepEqual(focus.promoteIds, []);
  assert.equal(focus.generateCount, 1);

  const six = planPromotion(days, 6, false);
  assert.equal(six.targetCommitted, 6);
  assert.ok(six.dropIds.includes("cardio"));
  assert.ok(six.dropIds.includes("walk"));
});

test("the rep warning sees committed days and suggested lifts, not walks or cardio days", () => {
  const exercises = exercisesForRepCheck([
    { kind: "committed", exercises: [{ reps: "8" }] },
    { kind: "suggested", suggestionType: "lift", exercises: [{ reps: "12" }] },
    { kind: "suggested", suggestionType: "zone2", exercises: [{ reps: "30" }] },
    { kind: "suggested", suggestionType: "walk", exercises: [{ reps: "1" }] },
    { kind: "suggested", suggestionType: "mobility", exercises: [{ reps: "10" }] },
  ]);
  assert.deepEqual(exercises.map((exercise) => exercise.reps), ["8", "12"]);
});
