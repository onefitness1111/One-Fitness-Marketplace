import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { workoutProgramSystemPrompt } from "./system_prompt.mjs";

const SECTIONS = [
  "WEEKLY VOLUME",
  "MOVEMENT PATTERN COVERAGE",
  "EXERCISE ORDER",
  "MATCH SETS, REPS AND REST TO THE CLIENT'S GOAL",
  "MATCH THE EXERCISES TO EXPERIENCE",
  "SUPERSETS",
  "DESCRIBE INTENSITY BY FEEL",
];

const NO_PHYSICAL =
  "No Physical Assessment has been conducted yet for this client — design a safe, general-population-appropriate program from the intake answers alone, and default to moderate intensity and common, low-risk exercises rather than anything aggressive.";
const NO_TRAINING =
  "No Personal Training Intake has been completed yet for this client — only the coach-conducted Physical Assessment is available. Infer reasonable general-fitness goals from the assessment's own notes/summary, default to a balanced full-body split, and favor exercises the assessment suggests they move well in.";

const both = workoutProgramSystemPrompt({ hasTraining: true, hasPhysical: true });
const paragraphs = both.split("\n\n");
const paragraph = (heading) => paragraphs.find((p) => p.startsWith(heading));

test("the prompt contains the new instruction sections", () => {
  for (const section of SECTIONS) {
    assert.equal(both.includes(section), true, section);
  }
  assert.equal(both.includes("What the AI is given about each client"), false);
});

test("focus muscles are twice a week and every other muscle is once", () => {
  const split = paragraph("PLAN THE WEEKLY SPLIT");
  const volume = paragraph("WEEKLY VOLUME");
  const focus = paragraphs.find((p) => p.startsWith("If the intake specifies a focus/priority"));
  assert.ok(split);
  assert.ok(volume);
  assert.ok(focus);

  for (const text of [split, focus]) {
    assert.match(text, /ONLY those focus muscles are trained 2x/);
    assert.match(text, /every other muscle group is trained once/);
  }
  assert.match(split, /When no focus muscles are given, every major muscle group trained in this program MUST be hit at MINIMUM 2x/);
  assert.match(focus, /When no focus muscles are given, every major muscle group is trained at least 2x\/week/);

  assert.match(volume, /only the focus muscles when one was/);
  assert.match(volume, /Spread each twice-trained muscle's volume across the 2 sessions/);
  assert.match(volume, /every non-focus muscle when a focus was given/);
  assert.match(volume, /enough hard sets in that single session/);
  assert.match(volume, /rarely give a single muscle more than about 8 hard sets in one session/);
  assert.equal(volume.includes("2+ sessions"), false);

  assert.match(focus, /placed first in the session while fresh/);
  assert.match(focus, /roughly 3-5 extra weekly sets/);
  assert.match(focus, /enough volume in their one session, inside that same cap of about 8 hard sets/);
  assert.match(focus, /Do not write a programNote just because non-focus muscles are trained once/);
  assert.equal(focus.includes("must ALSO hit at least 2x/week"), false);
});

test("sets and reps follow the client's goal, and beginners keep that range", () => {
  const reps = both;
  assert.match(reps, /Toning \/ Leaning Out/);
  assert.match(reps, /Fat Loss/);
  assert.match(reps, /15-20/);
  assert.match(reps, /18-25/);
  assert.match(reps, /20-30/);
  assert.match(reps, /8-10/);
  assert.match(reps, /8-12/);
  assert.match(reps, /4-6/);
  assert.match(reps, /12-15/);
  assert.match(reps, /20-25/);
  assert.match(reps, /6-10/);
  assert.match(reps, /12-25/);
  assert.match(reps, /10-15/);
  assert.match(reps, /18, 20, 25 and 30/);
  assert.match(reps, /Never lower the reps/);
  assert.match(reps, /shortening rest or using supersets/);
  assert.match(reps, /Strength main lifts sit at that 2-minute cap/);
  assert.match(reps, /ONLY those focus muscles are trained 2x across the week, and every other muscle group is trained once/);
  assert.match(reps, /When no focus muscles are given, every major muscle group is trained at least 2x across the week/);
  assert.equal(both.includes("8-12 on most work"), false);
  assert.equal(both.includes("toward the middle"), false);
  assert.equal(both.includes("never the heavy low-rep end"), false);
  assert.equal(both.includes("General fitness, fat loss, or health goals"), false);
  assert.match(both, /One number per exercise does not mean the same number for every exercise/);
});

test("exercise order puts a stated focus first while fresh", () => {
  const order = paragraph("EXERCISE ORDER");
  assert.match(order, /when a focus muscle was given, train that focus first while fresh/);
});

test("the two missing-intake lines appear only for the form that is missing", () => {
  assert.equal(both.includes(NO_PHYSICAL), false);
  assert.equal(both.includes(NO_TRAINING), false);

  const noPhysical = workoutProgramSystemPrompt({ hasTraining: true, hasPhysical: false });
  assert.equal(noPhysical.includes(NO_PHYSICAL), true);
  assert.equal(noPhysical.includes(NO_TRAINING), false);
  const at = noPhysical.indexOf(NO_PHYSICAL);
  assert.ok(at > noPhysical.indexOf("Base the split"));
  assert.ok(at < noPhysical.indexOf("MATCH THE EXERCISES TO EXPERIENCE"));

  const noTraining = workoutProgramSystemPrompt({ hasTraining: false, hasPhysical: true });
  assert.equal(noTraining.includes(NO_TRAINING), true);
  assert.equal(noTraining.includes(NO_PHYSICAL), false);

  const neither = workoutProgramSystemPrompt({ hasTraining: false, hasPhysical: false });
  assert.equal(neither.includes(NO_PHYSICAL), false);
  assert.equal(neither.includes(NO_TRAINING), false);
});

test("the function still sends the same client data and keeps the output fields", () => {
  const src = readFileSync(new URL("./index.ts", import.meta.url), "utf8");
  const goalSrc = readFileSync(new URL("./goal_reps.mjs", import.meta.url), "utf8");
  assert.match(src, /system: workoutProgramSystemPrompt\(\{ hasTraining, hasPhysical \}\)/);
  assert.match(src, /if \(!hasTraining\)/);
  assert.match(src, /Personal Training Intake answers/);
  assert.match(src, /Physical Assessment \(coach-conducted\)/);
  assert.match(src, /Exercise catalog \(only use these ids\)/);
  assert.match(src, /DAY COUNTS FOR THIS CLIENT/);
  assert.match(goalSrc, /CLIENT GOAL \(from the intake\)/);
  assert.match(src, /\$\{clientGoalText\}/);
  assert.match(src, /deriveClientGoal/);
  assert.match(src, /repsFromModel/);
  assert.match(src, /repMismatchWarning/);
  assert.match(src, /repGoalWarning/);
  for (const field of ["programNote", "rationale", "notes", "time", "distance", "supersetGroup"]) {
    assert.match(src, new RegExp(`${field}:`), field);
  }
  assert.match(src, /Omit this field entirely when a focus was given/);
  assert.match(src, /suggestionType/);
  assert.match(src, /planSuggestedSlots/);
  assert.match(src, /exercisesForRepCheck/);
  const schema = src.slice(src.indexOf("const PROGRAM_SCHEMA"), src.indexOf("serve("));
  assert.equal(schema.includes("weight"), false);
  assert.equal(src.includes('weight: ""'), true);
  for (const field of ["suggestionType", "minutes", "effort"]) {
    assert.match(schema, new RegExp(`${field}:`), field);
  }
});

test("suggested days are gym slots, and client-facing text never mentions AI", () => {
  const suggested = paragraph("SUGGESTED DAYS");
  const types = paragraph("SLOT TYPES");
  const gym = paragraph("GYM DAYS FIRST");
  const feel = paragraph("DESCRIBE INTENSITY BY FEEL");
  const rationale = paragraphs.find((p) => p.startsWith("Give every suggested day"));
  assert.ok(suggested);
  assert.ok(types);
  assert.ok(gym);
  assert.ok(feel);
  assert.ok(rationale);

  assert.match(suggested, /slot list/);
  assert.match(types, /practice_lift/);
  assert.match(types, /zone2/);
  assert.match(gym, /Extra lift days come before gym conditioning/);
  assert.match(gym, /same rep range, sets, and rest as the CLIENT GOAL block/);
  assert.match(gym, /never adds a second session to a non-focus muscle when a focus was given/);
  assert.match(feel, /up to 60 minutes for fat loss and endurance/);
  assert.match(feel, /up to 45 minutes for every other goal/);
  assert.match(rationale, /An extra gym day moves you toward your goal faster/);
  assert.match(rationale, /never mention AI/);
  assert.match(both, /On every other slot, no barbell or machine strength lifts/);
  assert.equal(both.includes("none should exceed 45 minutes"), false);
  assert.equal(both.includes("no barbell or machine strength lifts on a suggested day"), false);
  assert.equal(both.includes("30-45 minutes"), false);
});
