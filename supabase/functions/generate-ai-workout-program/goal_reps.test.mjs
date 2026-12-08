import assert from "node:assert/strict";
import test from "node:test";
import { deriveClientGoal, formatClientGoal, repMismatchWarning, repsFromModel } from "./goal_reps.mjs";

function lift(reps, extra = {}) {
  return { reps: String(reps), time: "", group: "chest", ...extra };
}

test("Fat Loss alone is tone, with the 15-30 range on the CLIENT GOAL line", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss"] });
  assert.equal(goal.id, "tone");
  const line = formatClientGoal(goal);
  assert.match(line, /CLIENT GOAL/);
  assert.match(line, /Goals picked: Fat Loss/);
  assert.match(line, /Goal type: Tone \/ Lean/);
  assert.match(line, /15-30/);
  assert.match(line, /15-20/);
  assert.match(line, /18-25/);
  assert.match(line, /20-30/);
});

test("Fat Loss with Muscle Gain is body recomposition, not muscle building", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss", "Muscle Gain"] });
  assert.equal(goal.id, "recomp");
  assert.match(formatClientGoal(goal), /Fat Loss, Muscle Gain/);
  assert.match(goal.reps, /12-15/);
  assert.match(goal.reps, /20-25/);
});

test("Body Recomposition is the mixed tone and muscle range", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Body Recomposition"] });
  assert.equal(goal.id, "recomp");
  assert.equal(goal.label, "Body Recomposition");
});

test("Strength alone stays strength, including when it was stored as one string", () => {
  const goal = deriveClientGoal({ primaryGoal: "Strength" });
  assert.equal(goal.id, "strength");
  assert.match(goal.reps, /4-6/);
  assert.match(goal.reps, /6-8/);
  assert.match(goal.reps, /8-12/);
});

test("Toning / Leaning Out and Endurance are tone", () => {
  assert.equal(deriveClientGoal({ primaryGoal: ["Toning / Leaning Out"] }).id, "tone");
  assert.equal(deriveClientGoal({ primaryGoal: ["Endurance"] }).id, "tone");
});

test("Fat Loss picked with Strength is strength, not tone", () => {
  assert.equal(deriveClientGoal({ primaryGoal: ["Fat Loss", "Strength"] }).id, "strength");
});

test("Strength mixed with tone uses main lifts 6-10 and accessories 12-25", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Strength", "Toning / Leaning Out"] });
  assert.equal(goal.id, "strengthTone");
  assert.match(goal.reps, /6-10/);
  assert.match(goal.reps, /12-25/);
});

test("a free-text mention of tone or lean counts, and lookalikes do not", () => {
  const lean = deriveClientGoal({
    primaryGoal: ["General Health"],
    success: "I want to lean out and look toned",
  });
  assert.equal(lean.id, "tone");
  assert.equal(lean.freeTextTone, true);
  assert.match(formatClientGoal(lean), /Free text mentions tone or lean/);

  const cleaner = deriveClientGoal({
    primaryGoal: ["General Health"],
    success: "cleaner form, not a stone lift",
  });
  assert.equal(cleaner.id, "general");
  assert.equal(cleaner.freeTextTone, false);
});

test("Muscle Gain alone is muscle building, and General Health is 10-15", () => {
  const muscle = deriveClientGoal({ primaryGoal: ["Muscle Gain"] });
  assert.equal(muscle.id, "muscle");
  assert.match(muscle.reps, /8-10/);
  assert.match(muscle.reps, /8-12/);

  const general = deriveClientGoal({ primaryGoal: ["General Health"] });
  assert.equal(general.id, "general");
  assert.match(general.reps, /10-15/);
});

test("a beginner keeps the goal's rep range", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss"], experience: "Beginner" });
  assert.equal(goal.beginner, true);
  const line = formatClientGoal(goal);
  assert.match(line, /Keep this rep range/);
  assert.match(line, /15-30/);
  assert.doesNotMatch(line, /8-12 on most work/);
});

test("a rep range becomes the midpoint, not the first number", () => {
  const ranged = repsFromModel("15-30");
  assert.equal(ranged.ranged, true);
  assert.equal(ranged.reps, "23");
  assert.notEqual(ranged.reps, "15");
});

test("half steps round to a whole number, and a single number is left alone", () => {
  assert.equal(repsFromModel("18-25").reps, "22");
  assert.equal(repsFromModel("8-12").reps, "10");
  assert.equal(repsFromModel("4-6").reps, "5");
  assert.equal(repsFromModel("15–30").reps, "23");
  assert.equal(repsFromModel("15 to 30").reps, "23");

  const single = repsFromModel("18");
  assert.equal(single.ranged, false);
  assert.equal(single.reps, "18");
  assert.equal(repsFromModel("").reps, "");
  assert.equal(repsFromModel("to failure").reps, "");
  assert.equal(repsFromModel(null).reps, "");
});

test("most reps outside the goal warn, and the exercises are not rewritten", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss"] });
  const exercises = [lift(10), lift(12), lift(12), lift(20), lift(8)];
  const before = exercises.map((exercise) => exercise.reps);
  const warning = repMismatchWarning(goal, exercises);
  assert.equal(
    warning,
    "Reps don't match this client's goal (Tone / Lean: 15-30). Review before approving.",
  );
  assert.deepEqual(exercises.map((exercise) => exercise.reps), before);
});

test("exactly half outside does not warn, and a tone program inside 15-30 does not", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss"] });
  assert.equal(repMismatchWarning(goal, [lift(10), lift(12), lift(18), lift(20)]), null);
  assert.equal(repMismatchWarning(goal, [lift(18), lift(20), lift(25), lift(30), lift(15)]), null);
});

test("timed and cardio work with 0 reps is ignored, and a 0-rep lift is not", () => {
  const tone = deriveClientGoal({ primaryGoal: ["Fat Loss"] });
  assert.equal(repMismatchWarning(tone, [
    lift(20),
    lift(18),
    { reps: "0", time: "40m", group: "cardio" },
    { reps: "", time: "30s", group: "core" },
    { reps: "0", time: "", group: "cardio" },
  ]), null);

  const muscle = deriveClientGoal({ primaryGoal: ["Muscle Gain"] });
  assert.match(repMismatchWarning(muscle, [lift(0), lift(0), lift(10)]), /8-12/);
});

test("cardio that was given reps is still checked", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Fat Loss"] });
  const warning = repMismatchWarning(goal, [
    { reps: "10", time: "5m", group: "cardio" },
    { reps: "10", time: "", group: "cardio" },
    { reps: "12", time: "", group: "chest" },
    lift(20),
  ]);
  assert.match(warning, /15-30/);
});

test("a beginner tone program is still judged against 15-30", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Toning / Leaning Out"], experience: "Beginner" });
  const warning = repMismatchWarning(goal, [lift(8), lift(10), lift(12), lift(10)]);
  assert.match(warning, /15-30/);
});

test("strength and recomposition use their own ranges", () => {
  const strength = deriveClientGoal({ primaryGoal: ["Strength"] });
  assert.equal(repMismatchWarning(strength, [lift(5), lift(6), lift(8), lift(10), lift(12)]), null);
  assert.match(repMismatchWarning(strength, [lift(15), lift(15), lift(15), lift(5)]), /Strength/);

  const recomp = deriveClientGoal({ primaryGoal: ["Body Recomposition"] });
  assert.equal(repMismatchWarning(recomp, [lift(12), lift(15), lift(18), lift(22), lift(25)]), null);
  assert.match(repMismatchWarning(recomp, [lift(8), lift(8), lift(10), lift(20)]), /12-15/);
});

test("an all-timed draft does not warn", () => {
  const goal = deriveClientGoal({ primaryGoal: ["Endurance"] });
  assert.equal(repMismatchWarning(goal, [
    { reps: "", time: "20m", group: "cardio" },
    { reps: "0", time: "30s", group: "core" },
  ]), null);
});
