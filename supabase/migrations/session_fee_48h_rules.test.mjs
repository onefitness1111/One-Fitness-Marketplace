import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const strip = (s) => s.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
const sql = strip(readFileSync(new URL("./20261201014000_session_fee_48h_rules.sql", import.meta.url), "utf8"));
const cron = strip(readFileSync(new URL("./20261201014100_auto_noshow_cron.sql", import.meta.url), "utf8"));
const fnSrc = readFileSync(new URL("../functions/auto-noshow-48h/index.ts", import.meta.url), "utf8");
const fn = (name) => {
  const start = sql.indexOf(`create or replace function public.${name}(`);
  assert.ok(start >= 0, name);
  return sql.slice(start, sql.indexOf("\n$$;", start));
};

test("client cancel: same clock, and after the start on the day is the clock's $25 (not $0)", () => {
  const c = fn("cancel_fee_for");
  assert.equal(/starts <= now\(\)/.test(c), false);
  assert.match(c, /return public\.session_fee_clock\(public\.session_fee_starts_at\(b\.date, b\.slot_min\), now\(\)\)/);
  assert.match(c, /if b\.date < public\.session_fee_today\(\) then\s+return jsonb_build_object\('cents', 0, 'kind', 'past'/);
  assert.equal(sql.includes("create or replace function public.session_fee_clock("), false);
});

test("marks: late cancel uses the cancel clock before the start, then $15 inside 48h else $0; no-show $25 inside 48h or for sessions after go-live", () => {
  const a = fn("attendance_fee_for");
  assert.match(a, /window_open := now\(\) < starts \+ interval '48 hours';/);
  // Before the start, the same clock as cancel_fee_for, at the moment the fee is asked for.
  assert.match(a, /if now\(\) < starts then\s+return public\.session_fee_clock\(starts, now\(\)\)/);
  assert.equal((a.match(/session_fee_clock/g) || []).length, 1);
  assert.equal(a.includes("cancelled_at"), false);
  const clockAt = a.indexOf("session_fee_clock(starts, now())");
  const afterStart = a.indexOf("if window_open then");
  assert.ok(clockAt > a.indexOf("if now() < starts then"));
  assert.ok(afterStart > clockAt);
  // From the start until 48 hours after: always the late fee, not the clock's $25.
  assert.match(a, /if window_open then\s+return jsonb_build_object\('cents', late_cents, 'kind', 'late', 'returnsSession', true/);
  assert.match(a, /'reason', 'after-48h'/);
  assert.match(a, /if window_open or \(auto_from is not null and starts >= auto_from\) then\s+return jsonb_build_object\('cents', noshow_cents, 'kind', 'noshow', 'returnsSession', false/);
  assert.match(a, /'reason', 'before-auto-noshow'/);
  assert.match(a, /if b\.attendance_status = 'early-cancel' then\s+return jsonb_build_object\('cents', 0, 'kind', 'free'/);
  assert.ok(a.indexOf("session_fee_block(b.client_id, b.date)") < a.indexOf("window_open :="));
  assert.equal(sql.includes("create or replace function public.session_fee_clock("), false);
});

test("automatic no-show: only sessions starting at/after go-live, 48h after start, never twice, never re-marks", () => {
  const e = fn("auto_noshow_eligible");
  for (const s of [
    "public.session_fee_auto_noshow_from() is not null",
    "b.cancelled_at is null",
    "not coalesce(b.is_staff, false)",
    "not coalesce(b.is_physical_assessment, false)",
    "(b.attendance_status is null or b.attendance_status = 'no-show')",
    ">= public.session_fee_auto_noshow_from()",
    "+ interval '48 hours' <= now()",
    "public.session_fee_block(b.client_id, b.date) is null",
    "from public.charges c",
    "from public.client_balance_ledger l",
    "p.role = 'client'",
  ]) assert.ok(e.includes(s), s);
  const m = fn("auto_noshow_mark");
  assert.match(m, /auth\.role\(\) is distinct from 'service_role'/);
  assert.match(m, /pg_advisory_xact_lock\(hashtextextended\('session_fee:' \|\| p_booking::text, 0\)\)/);
  assert.match(m, /and attendance_status is null;/);
  assert.match(fnSrc, /isCronRequest\(admin, req\)/);
  assert.match(fnSrc, /rpc\("auto_noshow_due"/);
  assert.match(fnSrc, /rpc\("auto_noshow_mark"/);
  assert.match(fnSrc, /collectSessionFee\(admin, bookingId, "attendance", false\)/);
});

test("go-live row and timer: set once, never moved, job only added if missing", () => {
  assert.match(cron, /insert into public\.session_fee_rule_dates \(rule, starts_at\)\s+values \('auto_noshow', now\(\)\)\s+on conflict \(rule\) do nothing;/);
  assert.match(cron, /if not exists \(select 1 from cron\.job where jobname = 'auto-noshow-48h'\)/);
  assert.match(cron, /functions\/v1\/auto-noshow-48h/);
  assert.match(cron, /'x-cron-secret', \(select public\.cron_vault_secret\(\)\)/);
  assert.equal(/unschedule|\bdrop\b|\bdelete\b|\bupdate\b/i.test(cron), false);
  assert.equal(sql.includes("insert into public.session_fee_rule_dates"), false);
  assert.equal(/cron\.schedule/.test(sql), false);
});

test("clients can't change past days or marks (trigger kept)", () => {
  const g = fn("block_client_past_day_change");
  assert.match(g, /auth\.uid\(\) is null or auth\.role\(\) = 'service_role'/);
  assert.match(g, /public\.current_user_role\(\) in \('owner', 'coach'\)/);
  assert.match(g, /old\.date < today/);
  assert.match(g, /new\.date < today/);
  assert.match(g, /old\.attendance_status in \('late-cancel', 'early-cancel', 'no-show'\)/);
  assert.match(sql, /create or replace trigger block_client_past_day_change\s+before insert or update or delete on public\.bookings/);
});

test("server-only, safe to rerun, nothing dropped or rewritten", () => {
  for (const sig of [
    "cancel_fee_for(uuid)", "attendance_fee_for(uuid)", "session_fee_auto_noshow_from()",
    "session_fee_starts_at(date, integer)", "auto_noshow_eligible(uuid)", "auto_noshow_due(integer)", "auto_noshow_mark(uuid)",
  ]) {
    assert.ok(sql.includes(`revoke all on function public.${sig} from public, anon, authenticated;`), sig);
    assert.ok(sql.includes(`grant execute on function public.${sig} to service_role;`), sig);
  }
  assert.equal(/grant[^;]*(anon|authenticated)/.test(sql), false);
  assert.match(sql, /create table if not exists public\.session_fee_rule_dates/);
  assert.match(sql, /alter table public\.session_fee_rule_dates enable row level security;/);
  assert.equal(/\bdrop\b|\btruncate\b|\bdelete from\b|update public\.(charges|client_balance_ledger|clients)/i.test(sql), false);
  // The only write to bookings is the automatic mark of a still-unmarked session.
  assert.equal((sql.match(/update public\./g) || []).length, 1);
  assert.equal(sql.includes("primary_trainer_id") || cron.includes("primary_trainer_id") || fnSrc.includes("primary_trainer_id"), false);
  for (const name of ["session_fee_clock", "session_fee_block", "session_fee_exempt", "claim_session_fee", "record_unpaid_fee"]) {
    assert.equal(sql.includes(`create or replace function public.${name}(`), false, name);
  }
});
