import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261204120000_attendance_fee_saved_status.sql", import.meta.url), "utf8");
const code = sql.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
const fn = (name) => {
  const start = code.indexOf(`create or replace function public.${name}(`);
  assert.ok(start >= 0, name);
  return code.slice(start, code.indexOf("\n$$;", start));
};

test("go-live is set once and nothing old is rewritten", () => {
  assert.match(sql, /values \('attendance_fee_effective', now\(\)\)\s+on conflict \(rule\) do nothing;/);
  assert.equal(/cron\.schedule/.test(code), false);
  assert.equal(code.includes("auto_noshow"), false);
  assert.equal(code.includes("primary_trainer_id"), false);
  assert.equal(code.includes("5ac0e6b7"), false);
  assert.equal(/\bdelete from\b|\btruncate\b/i.test(code), false);
});

test("the old exemption is neutralized everywhere it was checked", () => {
  const exempt = fn("session_fee_exempt");
  assert.match(exempt, /select false and p_client is not null/);
  assert.equal(exempt.includes("like"), false);
  const block = fn("session_fee_block");
  assert.equal(block.includes("session_fee_exempt"), false);
  assert.match(block, /client_frozen_until/);
  const unpaid = fn("record_unpaid_fee");
  assert.equal(unpaid.includes("session_fee_exempt"), false);
  assert.match(unpaid, /session_fee_block\(p_client, v_day\)/);
});

test("the collected fee is the status that was saved, not a later read", () => {
  const claim = fn("claim_session_fee");
  assert.equal(claim.includes("attendance_fee_for"), false);
  assert.match(claim, /from public\.attendance_fee_decisions/);
  assert.match(claim, /d\.marked_at < public\.attendance_fee_effective_from\(\)/);
  assert.match(claim, /before-fee-effective/);
  const quote = fn("attendance_fee_quote");
  assert.equal(quote.includes("attendance_status"), false);
  assert.match(quote, /p_status = 'late-cancel'/);
  assert.match(quote, /p_status not in \('late-cancel', 'no-show'\)/);
  assert.match(quote, /if window_open then/);
  assert.match(quote, /'kind', 'noshow'/);
  assert.equal(quote.includes("session_fee_auto_noshow_from"), false);
  const record = fn("attendance_fee_record");
  assert.match(record, /attendance_fee_quote\(new\.id, new\.attendance_status, marked\)/);
  assert.match(record, /new\.attendance_status in \('checked-in', 'attended'\)/);
  assert.match(record, /new\.attendance_status = 'early-cancel'/);
  assert.match(record, /waive_pending_attendance_fee\(new\.id\)/);
});

test("coach notes are first-name sentences and coaches can read them", () => {
  const note = fn("coach_fee_note_text");
  assert.match(note, /client_fee_first_name/);
  assert.match(note, /no-show fee was added for/);
  assert.match(note, /The session is back on their plan/);
  assert.match(note, /checked in\. The pending fee was waived/);
  assert.match(note, /didn''t go through/);
  assert.match(note, /body ~ '@'/);
  assert.match(fn("client_fee_first_name"), /who ~ '@'/);
  assert.match(code, /current_user_role\(\) in \('owner', 'coach'\)/);
  assert.equal(code.includes("primary_trainer_id"), false);
});
