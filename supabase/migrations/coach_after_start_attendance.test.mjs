import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(new URL("./20261215030000_coach_after_start_attendance.sql", import.meta.url), "utf8");
const body = sql.split("\n").filter((l) => !l.trim().startsWith("--")).join("\n");

test("after the start a coach may only check in or mark a no-show", () => {
  const quoteStart = body.indexOf("create or replace function public.attendance_fee_quote(");
  const quote = body.slice(quoteStart, body.indexOf("\n$$;", quoteStart));
  assert.equal(quote.includes("session_fee_clock"), false);
  assert.match(quote, /'cents', late_cents, 'kind', 'late'/);
  assert.match(quote, /interval '48 hours'/);
  assert.match(quote, /'reason', 'after-48h'/);
  assert.equal(body.includes("create or replace function public.cancel_fee_for("), false);

  const guard = body.slice(body.indexOf("create or replace function public.reject_coach_late_cancel_window("));
  assert.match(guard, /role is distinct from 'coach'/);
  assert.match(guard, /checked-in', 'attended', 'no-show'/);
  assert.match(guard, /Only Check-in and No Show are available after the session starts/);
  assert.match(guard, /Ask the owner/);
  assert.match(guard, /now\(\) >= old_starts/);
  assert.match(guard, /tg_op = 'DELETE'/);
  assert.match(guard, /noShowCancelHours/);
  assert.match(body, /before insert or update or delete on public.bookings/);
  assert.match(body, /revoke all on function public\.reject_coach_late_cancel_window\(\) from public, anon, authenticated;/);
  assert.equal(/grant execute[^;]*(anon|authenticated)/.test(body), false);
  assert.equal(/\b(delete from|truncate)\b/i.test(body), false);
});
