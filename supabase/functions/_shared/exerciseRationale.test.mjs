import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  RATIONALE_SYSTEM,
  buildRationalePrompt,
  callerMayAsk,
  clientAccessible,
  coachSentence,
  firstNameOnly,
  handEditedCue,
} from "./exerciseRationale.mjs";

test("only a coach or the owner may ask", () => {
  assert.equal(callerMayAsk("coach"), true);
  assert.equal(callerMayAsk("owner"), true);
  assert.equal(callerMayAsk("client"), false);
  assert.equal(callerMayAsk(""), false);
});

test("a coach can ask about a live client and nobody else", () => {
  assert.equal(clientAccessible({ role: "client" }), true);
  assert.equal(clientAccessible({ role: "client", deleted_at: "2026-01-01" }), false);
  assert.equal(clientAccessible({ role: "client", banned_at: "2026-01-01" }), false);
  assert.equal(clientAccessible({ role: "coach" }), false);
  assert.equal(clientAccessible({ role: "owner" }), false);
  assert.equal(clientAccessible(null), false);
});

test("the prompt uses a first name and not a last name", () => {
  assert.equal(firstNameOnly("Dylan", "Dylan Price"), "Dylan");
  assert.equal(firstNameOnly("", "Dylan Price"), "Dylan");
  assert.equal(firstNameOnly(null, ""), "");
  const prompt = buildRationalePrompt({
    firstName: firstNameOnly("", "Dylan Price"),
    dayTitle: "C — Back & Biceps Emphasis",
    exerciseName: "EZ-bar curl",
    muscle: "Biceps",
    neighbors: ["Chin-up", "Chest-supported T-bar row"],
    otherDays: ["Full Body A — Chest & Back Emphasis"],
  });
  assert.match(prompt, /EZ-bar curl/);
  assert.match(prompt, /Back & Biceps/);
  assert.match(prompt, /Chin-up/);
  assert.match(prompt, /first name Dylan/);
  assert.equal(prompt.includes("Price"), false);
  assert.equal(RATIONALE_SYSTEM.includes("last name"), true);
});

test("a sentence that uses a last name or mentions AI is dropped or cleaned", () => {
  assert.equal(
    coachSentence('{"sentence":"EZ-bar curl adds biceps work while the back is fresh."}', "Dylan Price"),
    "EZ-bar curl adds biceps work while the back is fresh.",
  );
  assert.equal(
    coachSentence("Price needs curl volume after the rows.", "Dylan Price"),
    "needs curl volume after the rows.",
  );
  assert.equal(coachSentence("An AI wrote this for the curl.", "Dylan"), null);
  assert.equal(coachSentence("", "Dylan"), null);
  assert.equal(coachSentence("   ", "Dylan"), null);
});

test("a hand-edited cue is left alone", () => {
  const days = [{
    id: "day-c",
    title: "Back",
    exercises: [
      { id: "slot", name: "EZ-bar curl", exerciseId: "ex-ez-bar-curl", rationaleByCoach: true, rationale: "Keep the elbows quiet." },
      { id: "other", name: "Chin-up", exerciseId: "ex-chin-up", rationale: "Back width." },
    ],
  }];
  assert.equal(handEditedCue(days, { dayId: "day-c", exerciseId: "ex-ez-bar-curl", exerciseName: "EZ-bar curl" }), true);
  assert.equal(handEditedCue(days, { dayId: "day-c", exerciseId: "ex-chin-up", exerciseName: "Chin-up" }), false);
  assert.equal(handEditedCue(days, { dayId: "other-day", exerciseId: "ex-ez-bar-curl", exerciseName: "EZ-bar curl" }), false);
  assert.equal(handEditedCue(null, { exerciseName: "EZ-bar curl" }), false);
  const cleared = [{
    id: "day-c",
    exercises: [{ name: "EZ-bar curl", rationaleByCoach: true }],
  }];
  assert.equal(handEditedCue(cleared, { dayId: "day-c", exerciseName: "EZ-bar curl" }), true);
});

test("the function checks a signed-in coach and writes no program", () => {
  const fn = readFileSync(new URL("../exercise-rationale/index.ts", import.meta.url), "utf8");
  const body = fn.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");
  assert.match(body, /callerMayAsk/);
  assert.match(body, /clientAccessible/);
  assert.match(body, /handEditedCue/);
  assert.equal(body.includes("savedPrograms"), false);
  assert.equal(body.includes("primary_trainer_id"), false);
  assert.equal(body.includes("ANTHROPIC_API_KEY") && body.includes("console"), true);
  assert.equal(/console\.(log|error|warn)\([^)]*key/i.test(body), false);
  assert.match(body, /ANTHROPIC_API_KEY/);
  const toml = readFileSync(new URL("../../config.toml", import.meta.url), "utf8");
  const start = toml.indexOf("[functions.exercise-rationale]");
  assert.ok(start >= 0);
  const flag = toml.slice(start, start + 200).match(/verify_jwt = (true|false)/);
  assert.equal(flag?.[1], "true");
});
