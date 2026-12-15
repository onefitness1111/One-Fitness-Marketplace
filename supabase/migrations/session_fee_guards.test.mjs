import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261130160000_session_fee_guards.sql", import.meta.url), "utf8");
const code = sql.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
const fn = (name) => {
  const start = code.indexOf(`create or replace function public.${name}(`);
  assert.ok(start >= 0, name);
  return code.slice(start, code.indexOf("\n$$;", start));
};

test("normal upcoming amounts and windows are unchanged", () => {
  const clock = fn("session_fee_clock");
  for (const s of [
    "late_hours integer := 12;", "close_hours integer := 4;",
    "late_cents integer := 1500;", "close_cents integer := 2500;",
    "sched ? 'noShowCancelHours'",
    "coalesce((sched ->> 'lateCancellationHours')::integer, 12)",
    "coalesce((sched ->> 'lateCancellationFeeCents')::integer, 1500)",
    "coalesce((sched ->> 'noShowFeeCents')::integer, 2500)",
  ]) assert.ok(clock.includes(s), s);
  assert.match(fn("attendance_fee_for"), /close_cents := coalesce\(\(sched ->> 'noShowFeeCents'\)::integer, 2500\);/);
});

test("a cancel after the session's start (Pacific) is free", () => {
  const c = fn("cancel_fee_for");
  assert.match(c, /at time zone 'America\/Los_Angeles'/);
  assert.match(c, /if starts <= now\(\) then\s+return jsonb_build_object\('cents', 0, 'kind', 'past'/);
});

test("attendance fees only for today's session; never an earlier day", () => {
  const a = fn("attendance_fee_for");
  assert.match(a, /today date := public\.session_fee_today\(\);/);
  assert.match(a, /b\.date < today\s+or \(b\.attendance_status = 'no-show' and b\.date <> today\)/);
  assert.match(fn("session_fee_today"), /now\(\) at time zone 'America\/Los_Angeles'/);
});

test("the original guards file still records the old exemption", () => {
  const block = fn("session_fee_block");
  assert.match(block, /session_fee_exempt\(p_client\)/);
  assert.match(block, /client_frozen_until\(p_client, public\.session_fee_today\(\)\)/);
  assert.match(block, /client_frozen_until\(p_client, p_day\)/);
  assert.match(fn("session_fee_exempt"), /like '5ac0e6b7%'/);
  assert.match(fn("cancel_fee_for"), /session_fee_block\(b\.client_id, b\.date\)/);
  assert.match(fn("attendance_fee_for"), /session_fee_block\(b\.client_id, b\.date\)/);
  const unpaid = fn("record_unpaid_fee");
  assert.ok(unpaid.indexOf("session_fee_block") < unpaid.indexOf("insert into public.client_balance_ledger"));
  assert.match(unpaid, /elsif public\.session_fee_exempt\(p_client\) then/);
  assert.match(unpaid, /p_type not in \('late', 'close', 'noshow'\)/);
});

test("the one fee row is claimed under a lock before any card is charged", () => {
  const claim = fn("claim_session_fee");
  assert.match(claim, /auth\.role\(\) is distinct from 'service_role'/);
  const lock = claim.indexOf("pg_advisory_xact_lock");
  const check = claim.indexOf("from public.charges");
  const insert = claim.indexOf("insert into public.charges");
  assert.ok(lock > 0 && lock < check && check < insert);
  assert.match(claim, /on conflict do nothing/);
  assert.match(claim, /from public\.client_balance_ledger/);
});

test("every helper is server-only", () => {
  for (const sig of [
    "session_fee_exempt(uuid)", "session_fee_today()", "session_fee_clock(timestamptz, timestamptz)",
    "session_fee_block(uuid, date)", "cancel_fee_for(uuid)", "attendance_fee_for(uuid)",
    "claim_session_fee(uuid, text)", "record_unpaid_fee(uuid, text, integer, uuid, uuid, text, text)",
  ]) {
    assert.ok(code.includes(`revoke all on function public.${sig} from public, anon, authenticated;`), sig);
    assert.ok(code.includes(`grant execute on function public.${sig} to service_role;`), sig);
  }
  assert.equal(/grant execute[^;]*(anon|authenticated)/.test(code), false);
});

test("safe to rerun: no drops, no rewrite of old charges or balances", () => {
  assert.equal(/\bdrop\s+(table|column)\b|\balter table\b|\btruncate\b|\bdelete from\b/i.test(code), false);
  assert.equal(/update public\.charges/i.test(code), false);
  assert.equal(/update public\.client_balance_ledger/i.test(code), false);
  // The only balance update is the existing one for a new unpaid fee.
  assert.equal((code.match(/update public\.clients/g) || []).length, 1);
  assert.equal(code.includes("primary_trainer_id"), false);
});

test("staff Late Cancel is the late fee whenever it is marked; client cancel is untouched", () => {
  const later = readFileSync(new URL("./20261215010000_staff_late_cancel_is_late_fee.sql", import.meta.url), "utf8");
  const body = later.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
  const start = body.indexOf("create or replace function public.attendance_fee_quote(");
  assert.ok(start >= 0);
  const quote = body.slice(start, body.indexOf("\n$$;", start));
  assert.equal(quote.includes("session_fee_clock"), false);
  assert.match(quote, /if p_status = 'late-cancel' then/);
  assert.match(quote, /'cents', late_cents, 'kind', 'late', 'returnsSession', true/);
  assert.match(quote, /'cents', noshow_cents, 'kind', 'noshow', 'returnsSession', false/);
  assert.match(quote, /interval '48 hours'/);
  assert.match(quote, /'reason', 'after-48h'/);
  assert.match(quote, /'reason', 'future'/);
  assert.match(quote, /p_status = 'early-cancel'/);
  assert.match(quote, /session_fee_block\(b\.client_id, b\.date\)/);
  assert.equal(body.includes("create or replace function public.cancel_fee_for("), false);
  assert.equal(body.includes("create or replace function public.session_fee_clock("), false);
  assert.equal(body.includes("create or replace function public.attendance_fee_for("), false);
  assert.match(body, /revoke all on function public\.attendance_fee_quote\(uuid, text, timestamptz\) from public, anon, authenticated;/);
  assert.match(body, /grant execute on function public\.attendance_fee_quote\(uuid, text, timestamptz\) to service_role;/);
  assert.equal(/grant execute[^;]*(anon|authenticated)/.test(body), false);
  assert.equal(/\b(update|delete|drop|truncate)\b/i.test(body), false);
});

test("the later migration removes that exemption", () => {
  const later = readFileSync(new URL("./20261204120000_attendance_fee_saved_status.sql", import.meta.url), "utf8");
  const body = later.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
  const start = body.indexOf("create or replace function public.session_fee_exempt(");
  assert.ok(start >= 0);
  const exempt = body.slice(start, body.indexOf("\n$$;", start));
  assert.match(exempt, /select false and p_client is not null/);
  assert.equal(exempt.includes("5ac0e6b7"), false);
  assert.equal(body.includes("5ac0e6b7"), false);
  const blockStart = body.indexOf("create or replace function public.session_fee_block(");
  const block = body.slice(blockStart, body.indexOf("\n$$;", blockStart));
  assert.equal(block.includes("session_fee_exempt"), false);
});
