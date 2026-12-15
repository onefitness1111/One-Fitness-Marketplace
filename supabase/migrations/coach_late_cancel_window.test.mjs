import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261215020000_coach_late_cancel_window.sql", import.meta.url), "utf8");
const body = sql.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");

test("a saved late cancel is the late fee, and a coach is refused inside the window", () => {
  const start = body.indexOf("create or replace function public.attendance_fee_quote(");
  assert.ok(start >= 0);
  const quote = body.slice(start, body.indexOf("\n$$;", start));
  assert.equal(quote.includes("session_fee_clock"), false);
  assert.match(quote, /if p_status = 'late-cancel' then/);
  assert.match(quote, /'cents', late_cents, 'kind', 'late'/);
  assert.match(quote, /'kind', 'noshow'/);
  assert.equal(body.includes("create or replace function public.cancel_fee_for("), false);
  assert.equal(body.includes("create or replace function public.session_fee_clock("), false);

  const guard = body.slice(body.indexOf("create or replace function public.reject_coach_late_cancel_window("));
  assert.match(guard, /role = 'owner'/);
  assert.match(guard, /role is distinct from 'coach'/);
  assert.match(guard, /auth\.role\(\) = 'service_role'/);
  assert.match(guard, /now\(\) < starts and now\(\) >= starts - make_interval\(hours => close_hours\)/);
  assert.match(guard, /noShowCancelHours/);
  assert.match(guard, /Ask the owner/);
  assert.match(body, /revoke all on function public\.reject_coach_late_cancel_window\(\) from public, anon, authenticated;/);
  assert.match(body, /create trigger reject_coach_late_cancel_window/);
  assert.equal(/grant execute[^;]*(anon|authenticated)/.test(body), false);
  assert.equal(/\b(delete|truncate)\b/i.test(body), false);
  assert.equal(/\bupdate\s+(public\.)?(charges|clients|bookings|client_balance)/i.test(body), false);
});
