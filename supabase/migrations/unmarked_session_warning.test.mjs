import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const stripSql = (s) => s.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");
const stripTs = (s) => s.split("\n").filter((l) => !l.trim().startsWith("//")).join("\n");
const sql = stripSql(readFileSync(new URL("./20261201040000_unmarked_session_warning.sql", import.meta.url), "utf8"));
const cron = stripSql(readFileSync(new URL("./20261201040100_unmarked_session_warning_cron.sql", import.meta.url), "utf8"));
const fn = stripTs(readFileSync(new URL("../functions/unmarked-session-warning/index.ts", import.meta.url), "utf8"));
const config = readFileSync(new URL("../config.toml", import.meta.url), "utf8");

const TAIL =
  "has not had its status marked yet. You still have 12 more hours to mark a status. After 48 hours, if it is still unmarked, it will automatically become a no-show, ";

test("the warning text names the discipline, day, and coach, then the no-show fee", () => {
  assert.match(sql, /title text := 'Session not marked yet'/);
  assert.ok(sql.includes(TAIL), TAIL);
  assert.ok(sql.includes("opening := 'Your “' || disc || '” Session on “' || day_label || '” with “' || coach || '”'"));
  assert.ok(sql.includes("opening := 'Your Session on “' || day_label || '” with “' || coach || '”'"));
  assert.ok(sql.includes("client_body := opening || tail || 'charging you the no-show fee'"));
  assert.ok(sql.includes("coach_body := opening || tail || 'charging the client the no-show fee'"));
  assert.ok(sql.includes("coach_body := opening || tail || 'charging ' || who || ' the no-show fee'"));
  assert.match(sql, /nullif\(btrim\(coalesce\(b\.discipline, ''\)\), ''\)/);
  assert.match(sql, /coach_public_name\(b\.trainer_id\)/);
  assert.match(sql, /split_part\(btrim\(coalesce\(b\.client_name, ''\)\), ' ', 1\)/);
  assert.equal(sql.includes("it automatically becomes a no-show."), false);
});

test("only an unmarked session inside the hour at 36 hours, same skips as the automatic no-show", () => {
  for (const s of [
    "public.session_fee_auto_noshow_from() is not null",
    "b.cancelled_at is null",
    "not coalesce(b.is_staff, false)",
    "not coalesce(b.is_physical_assessment, false)",
    "b.attendance_status is null",
    ">= public.session_fee_auto_noshow_from()",
    "+ interval '36 hours' <= now()",
    "+ interval '37 hours' > now()",
    "public.session_fee_block(b.client_id, b.date) is null",
    "from public.charges c",
    "from public.client_balance_ledger l",
    "p.role = 'client'",
    "n.kind = 'unmarked-36h'",
  ]) assert.ok(sql.includes(s), s);
  assert.equal(sql.includes("b.attendance_status = 'no-show'"), false);
  assert.equal(sql.includes("primary_trainer_id"), false);
});

test("one claim writes the notice once and does not mark or charge", () => {
  assert.match(sql, /auth\.role\(\) is distinct from 'service_role'/);
  assert.match(sql, /pg_advisory_xact_lock\(hashtextextended\('unmarked-warning:' \|\| p_booking::text, 0\)\)/);
  assert.match(sql, /'claimed', false/);
  assert.ok(sql.includes("'unmarked_36h'"));
  assert.equal(/update public\.bookings/i.test(sql), false);
  assert.equal(sql.includes("claim_session_fee"), false);
  assert.equal(sql.includes("auto_noshow_mark"), false);
  assert.equal(/\.phone|\.email|stripe/i.test(sql), false);
  assert.equal(/cron\.schedule/.test(sql), false);
  assert.equal(sql.includes("insert into public.session_fee_rule_dates"), false);
});

test("the timer file only adds its own job, and does not set go-live", () => {
  assert.match(cron, /if not exists \(select 1 from cron\.job where jobname = 'unmarked-session-warning'\)/);
  assert.match(cron, /functions\/v1\/unmarked-session-warning/);
  assert.match(cron, /'x-cron-secret', \(select public\.cron_vault_secret\(\)\)/);
  assert.match(cron, /'\*\/15 \* \* \* \*'/);
  assert.equal(/unschedule|\bdrop\b|\bdelete\b|\bupdate\b/i.test(cron), false);
  assert.equal(cron.includes("session_fee_rule_dates"), false);
  assert.equal(cron.includes("auto-noshow-48h"), false);
});

test("the function delivers the database words by app notification, once, and does not text or charge", () => {
  assert.match(fn, /isCronRequest\(admin, req\)/);
  assert.match(fn, /rpc\("unmarked_session_warning_due"/);
  assert.match(fn, /rpc\("unmarked_session_warning_claim"/);
  assert.match(fn, /notifyProfile\(admin, clientId, title, clientBody, false\)/);
  assert.match(fn, /notifyProfile\(admin, trainerId, title, coachBody, false\)/);
  assert.equal(/sendSms|sendAutoSms|smsClientIfOptedIn|stripe|claim_session_fee|auto_noshow_mark|primary_trainer_id/.test(fn), false);
  assert.match(config, /\[functions\.unmarked-session-warning\]\s+verify_jwt = false/);
});
