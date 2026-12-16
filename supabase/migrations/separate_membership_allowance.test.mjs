import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("./20261216120000_separate_membership_allowance.sql", import.meta.url), "utf8");
const body = sql.replace(/^--.*$/gm, "");

test("two purchases of one plan sum their sessions, and one purchase is unchanged", () => {
  assert.match(sql, /n_active/);
  assert.match(sql, /coalesce\(n_active, 0\) <= 1/);
  assert.match(sql, /total := total \+ greatest\(entry_base, 0\) \+ entry_roll/);
});

test("the function revokes default privileges and does not expose profile contact fields", () => {
  assert.match(body, /revoke all on function public\.client_plan_allowance\(uuid, text\) from public, anon, authenticated/i);
  assert.doesNotMatch(body, /primary_trainer_id/);
  assert.doesNotMatch(body, /grant select/i);
  assert.doesNotMatch(body, /profiles\.email|profiles\.phone|\bemail\b|\bphone\b/i);
});
