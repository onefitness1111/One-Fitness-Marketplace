import assert from "node:assert/strict";
import test from "node:test";
import {
  applyPaidBillingPeriod,
  applyPaidPeriodToPlans,
  backfillEnrollmentPeriod,
  fallbackPeriodForDay,
  overrideStampApplies,
  pacificDayFromUnix,
  periodContains,
  periodFromInvoice,
  periodStampApplies,
  renewalMayOpenPeriod,
  resolveMembershipPeriod,
} from "./membershipBillingPeriod.mjs";
import { applyPeriodRollover, sessionAllowance } from "./membershipRollover.mjs";

test("a Dec 21 renewal covers Dec 21 through Jan 20, and Jan 1 stays inside it", () => {
  const period = resolveMembershipPeriod({
    today: "2027-01-01",
    enrollment: { billingPeriodStart: "2026-12-21", billingPeriodEnd: "2027-01-21" },
    anchorDay: 21,
  });
  assert.equal(period.start, "2026-12-21");
  assert.equal(period.end, "2027-01-21");
  assert.equal(periodContains(period, "2026-12-21"), true);
  assert.equal(periodContains(period, "2027-01-01"), true);
  assert.equal(periodContains(period, "2027-01-20"), true);
  assert.equal(periodContains(period, "2027-01-21"), false);
  assert.equal(periodContains(period, "2026-12-20"), false);
});

test("Pacific midnight is the period boundary, including a UTC evening", () => {
  // 2026-12-21 00:30 Pacific is 2026-12-21 08:30 UTC.
  assert.equal(pacificDayFromUnix(Date.UTC(2026, 11, 21, 8, 30) / 1000), "2026-12-21");
  // 2026-12-21 00:30 UTC is still 2026-12-20 in Pacific.
  assert.equal(pacificDayFromUnix(Date.UTC(2026, 11, 21, 0, 30) / 1000), "2026-12-20");
  // Summer: 2026-07-21 00:30 Pacific is 07:30 UTC.
  assert.equal(pacificDayFromUnix(Date.UTC(2026, 6, 21, 7, 30) / 1000), "2026-07-21");
  assert.equal(pacificDayFromUnix(Date.UTC(2026, 6, 21, 6, 30) / 1000), "2026-07-20");
});

test("invoice period is read in Pacific time", () => {
  const period = periodFromInvoice({
    period_start: Date.UTC(2026, 11, 21, 8, 0) / 1000,
    period_end: Date.UTC(2027, 0, 21, 8, 0) / 1000,
    lines: { data: [] },
  });
  assert.deepEqual(period, { start: "2026-12-21", end: "2027-01-21" });
});

test("missing anchor falls back to the start day, then the calendar month", () => {
  const fromStart = fallbackPeriodForDay("2027-01-05", { startDate: "2026-06-21" });
  assert.equal(fromStart.start, "2026-12-21");
  assert.equal(fromStart.end, "2027-01-21");
  const calendar = fallbackPeriodForDay("2027-01-05", {});
  assert.equal(calendar.start, "2027-01-01");
  assert.equal(calendar.end, "2027-02-01");
});

test("a failed or unpaid renewal does not open a period, and a passed end stays open", () => {
  assert.equal(renewalMayOpenPeriod({ invoiceStatus: "paid", paid: true, frozen: false, voided: false }), true);
  assert.equal(renewalMayOpenPeriod({ invoiceStatus: "open", paid: false, frozen: false, voided: false }), false);
  assert.equal(renewalMayOpenPeriod({ invoiceStatus: "void", paid: false, frozen: false, voided: true }), false);
  assert.equal(renewalMayOpenPeriod({ invoiceStatus: "paid", paid: true, frozen: true, voided: false }), false);

  const unpaid = applyPaidPeriodToPlans(
    [{ planId: "ten", status: "active", subscriptionId: "sub_1", billingPeriodStart: "2026-12-21", billingPeriodEnd: "2027-01-21" }],
    {
      subscriptionId: "sub_1",
      slotPlanId: "ten",
      periodStart: "2027-01-21",
      periodEnd: "2027-02-21",
      invoiceId: "in_fail",
      paid: false,
      invoiceStatus: "open",
    },
  );
  assert.equal(unpaid.changed, false);
  assert.equal(unpaid.plans[0].billingPeriodStart, "2026-12-21");

  const stillOpen = resolveMembershipPeriod({
    today: "2027-01-25",
    enrollment: { billingPeriodStart: "2026-12-21", billingPeriodEnd: "2027-01-21" },
  });
  assert.equal(stillOpen.openEnded, true);
  assert.equal(periodContains(stillOpen, "2027-01-25"), true);
});

test("the same invoice is idempotent and does not change overrides or held sessions", () => {
  const entry = {
    planId: "ten",
    status: "active",
    subscriptionId: "sub_1",
    maxSessionsOverride: 16,
    maxSessionsOverrideMonth: "2026-12",
    heldSessions: 3,
    heldFrom: "2026-12-28",
    heldUntil: "2027-01-21",
    billingPeriodStart: "2026-12-21",
    billingPeriodEnd: "2027-01-21",
    billingPeriodInvoiceId: "in_1",
  };
  const again = applyPaidBillingPeriod(entry, {
    periodStart: "2026-12-21",
    periodEnd: "2027-01-21",
    invoiceId: "in_1",
  });
  assert.equal(again.changed, false);
  assert.equal(again.enrollment.maxSessionsOverride, 16);
  assert.equal(again.enrollment.heldSessions, 3);

  const retry = applyPaidPeriodToPlans([entry], {
    subscriptionId: "sub_1",
    periodStart: "2026-12-21",
    periodEnd: "2027-01-21",
    invoiceId: "in_1",
    paid: true,
    invoiceStatus: "paid",
  });
  assert.equal(retry.changed, false);
  assert.equal(retry.reason, "already-applied");
});

test("two subscriptions keep separate periods", () => {
  const plans = [
    { planId: "ten", status: "active", subscriptionId: "sub_a", billingPeriodStart: "2026-12-21", billingPeriodEnd: "2027-01-21" },
    { planId: "sixteen", status: "active", subscriptionId: "sub_b", billingPeriodStart: "2026-12-05", billingPeriodEnd: "2027-01-05" },
  ];
  const next = applyPaidPeriodToPlans(plans, {
    subscriptionId: "sub_b",
    slotPlanId: "ten",
    periodStart: "2027-01-05",
    periodEnd: "2027-02-05",
    invoiceId: "in_b",
    paid: true,
    invoiceStatus: "paid",
  });
  assert.equal(next.changed, true);
  assert.equal(next.plans[0].billingPeriodStart, "2026-12-21");
  assert.equal(next.plans[1].billingPeriodStart, "2027-01-05");
  assert.equal(next.plans[1].billingPeriodInvoiceId, "in_b");
});

test("a December override of 16 is not added on top of the plan, and still applies on Jan 1 of a Dec 21 period", () => {
  const ten = { id: "ten", kind: "membership", maxSessions: 10 };
  const entry = {
    planId: "ten",
    status: "active",
    startDate: "2026-06-21",
    maxSessionsOverride: 16,
    maxSessionsOverrideMonth: "2026-12",
    billingPeriodStart: "2026-12-21",
    billingPeriodEnd: "2027-01-21",
  };
  const clock = { today: "2027-01-01", periodStart: "2026-12-21" };
  assert.equal(sessionAllowance(ten, entry, "2026-12-21", null, clock), 16);
  assert.equal(
    overrideStampApplies("2026-12", { membership: true, periodKey: "2026-12-21", today: "2027-01-01", periodStart: "2026-12-21" }),
    true,
  );
  // After the next paid period opens on Jan 21, the December stamp is stale.
  assert.equal(
    overrideStampApplies("2026-12", { membership: true, periodKey: "2027-01-21", today: "2027-01-21", periodStart: "2027-01-21" }),
    false,
  );
});

test("backfill writes only the missing period and leaves a December override alone", () => {
  const entry = {
    planId: "ten",
    status: "active",
    startDate: "2026-06-21",
    maxSessionsOverride: 16,
    maxSessionsOverrideMonth: "2026-12",
    rolloverSessions: 2,
    rolloverMonth: "2026-12",
  };
  const filled = backfillEnrollmentPeriod(entry, { today: "2026-12-22", anchorDay: 21, kind: "membership" });
  assert.equal(filled.changed, true);
  assert.equal(filled.enrollment.billingPeriodStart, "2026-12-21");
  assert.equal(filled.enrollment.billingPeriodEnd, "2027-01-21");
  assert.equal(filled.enrollment.maxSessionsOverride, 16);
  assert.equal(filled.enrollment.maxSessionsOverrideMonth, "2026-12");
  assert.equal(filled.enrollment.rolloverSessions, 2);
  const again = backfillEnrollmentPeriod(filled.enrollment, { today: "2026-12-22", anchorDay: 21, kind: "membership" });
  assert.equal(again.changed, false);
  const pack = backfillEnrollmentPeriod({ planId: "pack", status: "active", startDate: "2026-12-01" }, { today: "2026-12-22", kind: "package" });
  assert.equal(pack.changed, false);
});

test("period rollover counts the closed paid window and ignores January 1", () => {
  const ten = { id: "ten", kind: "membership", maxSessions: 10, rollover: { enabled: true, maxVisits: 4 } };
  const entry = {
    planId: "ten",
    status: "active",
    startDate: "2026-06-21",
    billingPeriodStart: "2026-12-21",
    billingPeriodEnd: "2027-01-21",
  };
  const bookings = [
    { planId: "ten", date: "2026-12-22", attendanceStatus: "checked-in" },
    { planId: "ten", date: "2027-01-02", attendanceStatus: "checked-in" },
    { planId: "ten", date: "2026-12-10", attendanceStatus: "checked-in" },
  ];
  const rolled = applyPeriodRollover(
    ten,
    entry,
    bookings,
    { start: "2027-01-21", end: "2027-02-21", key: "2027-01-21" },
    null,
    false,
    21,
    { start: "2026-12-21", end: "2027-01-21", key: "2026-12-21", openEnded: false },
  );
  // 10 allowance, 2 used inside Dec 21–Jan 21. The Dec 10 visit is the previous period.
  assert.equal(rolled.enrollment.rolloverSessions, 4);
  assert.equal(rolled.enrollment.rolloverMonth, "2027-01-21");
  const again = applyPeriodRollover(
    ten,
    rolled.enrollment,
    bookings,
    { start: "2027-01-21", end: "2027-02-21", key: "2027-01-21" },
    null,
    false,
    21,
    { start: "2026-12-21", end: "2027-01-21", key: "2026-12-21" },
  );
  assert.equal(again.changed, false);
});

test("a January calendar stamp does not apply until the January period opens", () => {
  assert.equal(periodStampApplies("2027-01", { periodKey: "2026-12-21", today: "2027-01-05", periodStart: "2026-12-21" }), false);
  assert.equal(periodStampApplies("2026-12", { periodKey: "2026-12-21", today: "2027-01-05", periodStart: "2026-12-21" }), true);
  assert.equal(periodStampApplies("2026-11", { periodKey: "2026-12-21", today: "2026-12-22", periodStart: "2026-12-21" }), false);
});

test("an unpaid fallback does not open the next anchor-day window", () => {
  const unpaid = resolveMembershipPeriod({
    today: "2027-01-22",
    enrollment: { startDate: "2026-06-21" },
    anchorDay: 21,
    unpaid: true,
  });
  assert.equal(unpaid.start, "2026-12-21");
  assert.equal(unpaid.openEnded, true);
  const paid = resolveMembershipPeriod({
    today: "2027-01-22",
    enrollment: { startDate: "2026-06-21" },
    anchorDay: 21,
    unpaid: false,
  });
  assert.equal(paid.start, "2027-01-21");
});

test("invoice period prefers the subscription line over a proration line", () => {
  const period = periodFromInvoice({
    lines: {
      data: [
        { type: "invoiceitem", proration: true, period: { start: Date.UTC(2026, 11, 1, 8, 0) / 1000, end: Date.UTC(2026, 11, 21, 8, 0) / 1000 } },
        { type: "subscription", period: { start: Date.UTC(2026, 11, 21, 8, 0) / 1000, end: Date.UTC(2027, 0, 21, 8, 0) / 1000 } },
      ],
    },
  });
  assert.deepEqual(period, { start: "2026-12-21", end: "2027-01-21" });
});
