import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const src = readFileSync(new URL("./index.ts", import.meta.url), "utf8");

test("workout generation gates on the Personalized Training Intake only", () => {
  assert.match(src, /if \(!hasTraining\)/);
  assert.doesNotMatch(src, /if \(!hasTraining \|\| !hasPhysical\)/);
  assert.doesNotMatch(src, /if \(!hasPhysical\)/);
  assert.match(src, /Physical Assessment is optional extra context/);
});

test("a completed Physical Assessment is still folded into the prompt", () => {
  assert.match(src, /Physical Assessment \(coach-conducted\)/);
  assert.match(src, /hasPhysical/);
});
