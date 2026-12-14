import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(
  new URL("./20261214201000_program_build_lock.sql", import.meta.url),
  "utf8",
);
const code = sql
  .split("\n")
  .filter((line) => !line.trim().startsWith("--"))
  .join("\n");

test("the new table loses the extra privileges default grants leave behind", () => {
  assert.ok(code.includes(
    "revoke all on table public.program_builds from public, anon, authenticated;",
  ));
  assert.ok(code.includes(
    "revoke select, insert, update, delete, truncate, references, trigger on table public.program_builds from public, anon, authenticated;",
  ));
  assert.ok(code.includes(
    "revoke maintain on table public.program_builds from public, anon, authenticated;",
  ));
  assert.ok(code.includes("grant all on table public.program_builds to service_role;"));
  assert.equal(/grant [^;]*\bto\s+anon\b/.test(code), false);
  assert.equal(/grant [^;]*\bto\s+authenticated\b/.test(code), false);
  assert.equal(/alter default privileges/i.test(code), false);
});

test("the functions are only callable by the service role", () => {
  for (const name of [
    "public.claim_program_build(uuid, text)",
    "public.release_program_build(uuid, uuid)",
    "public.save_program_draft(uuid, text, jsonb)",
  ]) {
    assert.ok(code.includes(`revoke all on function ${name} from public, anon, authenticated;`), name);
    assert.ok(code.includes(`grant execute on function ${name} to service_role;`), name);
  }
});

test("the save keeps the latest row and confirms the draft id", () => {
  assert.match(code, /for update/);
  assert.match(code, /jsonb_set/);
  assert.match(code, /savedPrograms/);
  assert.match(code, /savedNutritionPrograms/);
  assert.match(code, /elem->>'id' = p_entry->>'id'/);
  assert.match(code, /interval '4 minutes'/);
  assert.equal(code.includes("data: { ...record"), false);
});

test("profiles contact columns are not granted, and primary_trainer_id is untouched", () => {
  assert.equal(/grant\b[^;]*\bprofiles\b/i.test(code), false);
  assert.equal(/\b(email|phone)\b/i.test(code), false);
  assert.equal(code.includes("primary_trainer_id"), false);
  assert.equal(/grant\s+select\b/i.test(code), false);
});
