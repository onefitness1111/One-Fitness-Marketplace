import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("./20261222044938_membership_billing_period.sql", import.meta.url), "utf8");
const reconcile = readFileSync(new URL("./20261223120000_reconcile_billing_periods_and_retry_binding.sql", import.meta.url), "utf8");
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

test("the forward migration binds overrides to the billing period and preserves plan keys", () => {
  assert.match(reconcile, /membership_override_applies/);
  assert.doesNotMatch(
    reconcile.slice(reconcile.indexOf("create or replace function public.membership_override_applies")),
    /to_char\(p_today, 'YYYY-MM'\)/,
  );
  assert.match(reconcile, /preserve_membership_billing_period_on_plans_update/);
  assert.match(reconcile, /p_unpaid boolean default false/);
  assert.match(reconcile, /confirmed_payment_method_id/);
  assert.match(reconcile, /confirmed_amount_cents/);
  assert.match(reconcile, /frozen_from/);
});

test("replaced functions revoke public execute and do not expose contact fields", () => {
  assert.match(body, /revoke all on function public\.client_plan_allowance\(uuid, text\) from public, anon, authenticated/i);
  assert.match(body, /revoke all on function public\.sessions_consumed\(uuid, text\) from public, anon, authenticated/i);
  assert.doesNotMatch(body, /profiles\.email|profiles\.phone/);
});
