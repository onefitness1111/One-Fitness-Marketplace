import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("./20261222120000_membership_billing_period.sql", import.meta.url), "utf8");
const body = sql.replace(/^--.*$/gm, "");

test("booking counts and allowances use the paid billing window, not the calendar month", () => {
  assert.match(sql, /membership_billing_window/);
  assert.match(sql, /membership_date_in_window/);
  assert.match(sql, /America\/Los_Angeles/);
  assert.doesNotMatch(
    body.slice(body.indexOf("create or replace function public.sessions_toward_booking_limit")),
    /to_char\(b\.date, 'YYYY-MM'\) = month/,
  );
});

test("the backfill writes period dates and does not rewrite overrides", () => {
  const backfill = sql.slice(sql.indexOf("Estimate a paid window"));
  assert.match(backfill, /billingPeriodStart/);
  assert.match(backfill, /billingPeriodEnd/);
  assert.doesNotMatch(backfill, /maxSessionsOverride'\s*,/);
  assert.doesNotMatch(backfill, /rolloverSessions/);
  assert.match(sql, /kind = 'membership'/);
});

test("replaced functions revoke public execute and do not expose contact fields", () => {
  assert.match(body, /revoke all on function public\.client_plan_allowance\(uuid, text\) from public, anon, authenticated/i);
  assert.match(body, /revoke all on function public\.sessions_consumed\(uuid, text\) from public, anon, authenticated/i);
  assert.doesNotMatch(body, /profiles\.email|profiles\.phone/);
});
