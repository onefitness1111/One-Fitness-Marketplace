import assert from "node:assert/strict";
import test from "node:test";
import { cancelOneMembership, membershipEntryKey } from "./membershipEntries.mjs";

test("changing nothing is not required to cancel one membership", () => {
  const plans = [
    { planId: "pkg", status: "active", startDate: "2026-12-10", entryId: "dec10", primary: true, maxSessionsOverride: 8 },
    { planId: "pkg", status: "active", startDate: "2026-12-15", entryId: "dec15", maxSessionsOverride: 8 },
  ];
  const cancelled = cancelOneMembership(plans, "dec10");
  assert.equal(cancelled.plans.length, 2);
  assert.equal(cancelled.plans[0].status, "cancelled");
  assert.equal(cancelled.plans[1].status, "active");
  assert.equal(cancelled.plans[1].primary, true);
  assert.equal(cancelled.plans[1].maxSessionsOverride, 8);
  assert.equal(cancelled.promotedPlanId, "pkg");
});

test("cancelling the other membership leaves the primary", () => {
  const plans = [
    { planId: "pkg", status: "active", startDate: "2026-12-10", entryId: "dec10", primary: true },
    { planId: "pkg", status: "active", startDate: "2026-12-15", entryId: "dec15" },
  ];
  const cancelled = cancelOneMembership(plans, "dec15");
  assert.equal(cancelled.plans[0].status, "active");
  assert.equal(cancelled.plans[0].primary, true);
  assert.equal(cancelled.plans[1].status, "cancelled");
});

test("cancelling a monthly program leaves the training membership", () => {
  const plans = [
    { planId: "train", status: "active", startDate: "2026-06-01", entryId: "train-1", primary: true, subscriptionId: "sub_training" },
    { planId: "plan-1792211634051203", status: "active", startDate: "2026-12-10", entryId: "nutri-1", subscriptionId: "sub_nutrition" },
  ];
  const cancelled = cancelOneMembership(plans, "nutri-1", { cancelsAt: "2026-12-21" });
  assert.equal(cancelled.plans[0].status, "active");
  assert.equal(cancelled.plans[0].primary, true);
  assert.equal(cancelled.plans[0].subscriptionId, "sub_training");
  assert.equal(cancelled.plans[1].status, "active");
  assert.equal(cancelled.plans[1].cancelsAt, "2026-12-21");
  assert.equal(cancelled.plans[1].subscriptionId, "sub_nutrition");
  assert.equal(cancelled.cleared, false);
});

test("an older entry without an id can still be cancelled on its own", () => {
  const plans = [
    { planId: "pkg", status: "active", startDate: "2026-12-10" },
    { planId: "pkg", status: "active", startDate: "2026-12-15", entryId: "dec15" },
  ];
  const key = membershipEntryKey(plans[0], 0);
  assert.equal(key, "legacy:pkg:2026-12-10::0");
  const cancelled = cancelOneMembership(plans, key);
  assert.equal(cancelled.plans[0].status, "cancelled");
  assert.equal(cancelled.plans[1].status, "active");
  assert.equal(cancelled.plans[1].primary, true);
});
