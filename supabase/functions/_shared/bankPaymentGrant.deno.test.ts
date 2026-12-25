// Deno coverage for package-grant stacking and duplicate PaymentIntent replay.
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { composePlanGrant } from "./bankPaymentGrant.mjs";

Deno.test("two paid package charges stay as two enrollments", () => {
  const first = composePlanGrant({ plans: [] }, {
    planId: "pkg",
    today: "2026-12-10",
    paymentIntentId: "pi_first_360",
    bankProcessing: false,
    takesSlot: true,
    sessionCount: 8,
  });
  if (!first.patch) throw new Error("first grant missing patch");
  assertEquals(first.patch.plans.length, 1);

  const second = composePlanGrant({ plans: first.patch.plans, membership_plan_id: "pkg" }, {
    planId: "pkg",
    today: "2026-12-16",
    paymentIntentId: "pi_second_360",
    bankProcessing: false,
    takesSlot: true,
    sessionCount: 8,
  });
  if (!second.patch) throw new Error("second grant missing patch");
  assertEquals(second.alreadyGranted, false);
  assertEquals(second.patch.plans.length, 2);
  assertEquals(second.patch.plans[0].maxSessionsOverride, 8);
  assertEquals(second.patch.plans[1].maxSessionsOverride, 8);

  const replay = composePlanGrant({ plans: second.patch.plans, membership_plan_id: "pkg" }, {
    planId: "pkg",
    today: "2026-12-16",
    paymentIntentId: "pi_second_360",
    bankProcessing: false,
    takesSlot: true,
    sessionCount: 8,
  });
  assertEquals(replay.alreadyGranted, true);
  assertEquals(replay.patch, null);
});
