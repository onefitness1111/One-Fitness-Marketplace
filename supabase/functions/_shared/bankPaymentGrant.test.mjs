import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  bankFailedNotice,
  bankProcessingNotice,
  bankProcessingSentence,
  composePlanGrant,
  revokePlanGrant,
  slotCountsAsBankPaid,
  usBankAccountFromIntent,
} from "./bankPaymentGrant.mjs";

const TODAY = "2026-12-10";

function client(plans, extra = {}) {
  return { plans, membership_plan_id: null, stripe_subscription_id: null, membership_cancels_at: null, billing_anchor_day: null, ...extra };
}

test("a US bank charge is recognized, a card is not", () => {
  assert.equal(usBankAccountFromIntent({ latest_charge: { payment_method_details: { type: "us_bank_account" } } }), true);
  assert.equal(usBankAccountFromIntent({ payment_method: { type: "us_bank_account" } }), true);
  assert.equal(usBankAccountFromIntent({ latest_charge: { payment_method_details: { type: "card" } } }), false);
  assert.equal(usBankAccountFromIntent({ payment_method: "pm_123", latest_charge: "py_123" }), false);
  assert.equal(usBankAccountFromIntent(null), false);
});

test("processing copy never says the payment was received", () => {
  for (const kind of ["package", "membership", "program"]) {
    const sentence = bankProcessingSentence(kind);
    const notice = bankProcessingNotice({ clientName: "Natalia", planName: "8 Semi-Private Package", kind });
    const failed = bankFailedNotice({ clientName: "Natalia", planName: "8 Semi-Private Package" });
    for (const text of [sentence, notice.subject, notice.title, notice.body, notice.text, failed.subject, failed.body, failed.text]) {
      assert.equal(/payment received/i.test(text), false, text);
      assert.equal(/\bAI\b|generated/i.test(text), false, text);
    }
  }
  assert.equal(bankProcessingSentence("package"), "Bank payment processing, your package is active");
  assert.equal(bankProcessingSentence("membership"), "Bank payment processing, your membership is active");
  assert.match(bankProcessingNotice({ clientName: "Natalia", planName: "8 Semi-Private Package", kind: "package" }).text, /8 Semi-Private Package/);
});

test("two distinct paid charges keep both package enrollments", () => {
  const first = composePlanGrant(client([]), {
    planId: "pkg",
    today: "2026-12-10",
    paymentIntentId: "pi_first_360",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
    sessionCount: 8,
  });
  assert.equal(first.alreadyGranted, false);
  assert.equal(first.patch.plans.length, 1);
  assert.equal(first.patch.plans[0].maxSessionsOverride, 8);

  const second = composePlanGrant(
    client(first.patch.plans, { membership_plan_id: "pkg" }),
    {
      planId: "pkg",
      today: "2026-12-16",
      paymentIntentId: "pi_second_360",
      bankProcessing: false,
      takesSlot: true,
      isMembership: false,
      customerId: "cus_1",
      sessionCount: 8,
    },
  );
  assert.equal(second.alreadyGranted, false);
  assert.equal(second.patch.plans.length, 2);
  assert.equal(second.patch.plans[0].paymentIntentId, "pi_first_360");
  assert.equal(second.patch.plans[0].maxSessionsOverride, 8);
  assert.equal(second.patch.plans[1].paymentIntentId, "pi_second_360");
  assert.equal(second.patch.plans[1].maxSessionsOverride, 8);

  const replay = composePlanGrant(
    client(second.patch.plans, { membership_plan_id: "pkg" }),
    {
      planId: "pkg",
      today: "2026-12-16",
      paymentIntentId: "pi_second_360",
      bankProcessing: false,
      takesSlot: true,
      sessionCount: 8,
    },
  );
  assert.equal(replay.alreadyGranted, true);
  assert.equal(replay.patch, null);
});

test("a second purchase creates a separate membership and does not add sessions", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    startDate: "2026-12-10",
    maxSessionsOverride: 8,
  }], { membership_plan_id: "pkg" });
  const card = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-16",
    paymentIntentId: "pi_card",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
    sessionCount: 8,
  });
  assert.equal(card.alreadyGranted, false);
  assert.equal(card.snapshot.stacked, false);
  assert.equal(card.snapshot.separate, true);
  assert.equal(card.snapshot.replacedEnrollment, null);
  assert.equal(card.patch.membership_plan_id, undefined);
  assert.equal(card.patch.plans.length, 2);
  assert.equal(card.patch.plans[0].startDate, "2026-12-10");
  assert.equal(card.patch.plans[0].maxSessionsOverride, 8);
  assert.equal(card.patch.plans[1].paymentIntentId, "pi_card");
  assert.equal(card.patch.plans[1].maxSessionsOverride, 8);
  assert.equal(card.patch.plans[1].startDate, "2026-12-16");
  assert.equal(typeof card.patch.plans[1].entryId, "string");
  assert.notEqual(card.patch.plans[1].entryId, card.patch.plans[0].entryId);
});

test("a card purchase while a bank payment is open is its own membership", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    startDate: TODAY,
    paymentIntentId: "pi_bank",
    bankPaymentStatus: "processing",
    bankOwnerProcessing: true,
    maxSessionsOverride: 3,
    entryId: "bank-entry",
  }], { membership_plan_id: "pkg" });
  const card = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-12",
    paymentIntentId: "pi_card",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
    sessionCount: 8,
  });
  assert.equal(card.alreadyGranted, false);
  assert.equal(card.snapshot.stacked, false);
  assert.equal(card.patch.plans.length, 2);
  const bank = card.patch.plans[0];
  assert.equal(bank.paymentIntentId, "pi_bank");
  assert.equal(bank.maxSessionsOverride, 3);
  assert.equal(bank.bankPaymentStatus, "processing");
  assert.equal(bank.purchaseCredits, undefined);
  const added = card.patch.plans[1];
  assert.equal(added.paymentIntentId, "pi_card");
  assert.equal(added.maxSessionsOverride, 8);

  const settled = composePlanGrant({ ...held, plans: card.patch.plans }, {
    planId: "pkg",
    today: "2026-12-16",
    paymentIntentId: "pi_bank",
    bankProcessing: false,
    takesSlot: true,
    sessionCount: 8,
  });
  assert.equal(settled.alreadyGranted, true);
  const settledBank = settled.patch.plans.find((entry) => entry.paymentIntentId === "pi_bank");
  const settledCard = settled.patch.plans.find((entry) => entry.paymentIntentId === "pi_card");
  assert.equal(settledBank.maxSessionsOverride, 3);
  assert.equal(settledBank.bankPaymentStatus, undefined);
  assert.equal(settledCard.maxSessionsOverride, 8);

  const failed = revokePlanGrant({ ...held, plans: card.patch.plans }, {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: { stacked: false, separate: true, sessionsAdded: 8, tookSlot: true, replacedEnrollment: null },
  });
  assert.equal(failed.noop, false);
  assert.equal(failed.patch.plans.length, 1);
  assert.equal(failed.patch.plans[0].paymentIntentId, "pi_card");
  assert.equal(failed.patch.plans[0].maxSessionsOverride, 8);
});

test("a bank payment that settles after a card purchase is its own membership", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    startDate: "2026-12-01",
    paymentIntentId: "pi_card",
    maxSessionsOverride: 8,
    entryId: "card-entry",
  }]);
  const bank = composePlanGrant(held, {
    planId: "pkg",
    today: TODAY,
    paymentIntentId: "pi_bank",
    bankProcessing: true,
    sessionCount: 8,
  });
  assert.equal(bank.patch.plans.length, 2);
  assert.equal(bank.patch.plans[0].paymentIntentId, "pi_card");
  assert.equal(bank.patch.plans[0].maxSessionsOverride, 8);
  assert.equal(bank.patch.plans[1].paymentIntentId, "pi_bank");
  assert.equal(bank.patch.plans[1].maxSessionsOverride, 8);
  assert.equal(bank.patch.plans[1].bankPaymentStatus, "processing");

  const settled = composePlanGrant({ plans: bank.patch.plans }, {
    planId: "pkg",
    today: "2026-12-16",
    paymentIntentId: "pi_bank",
    bankProcessing: false,
    sessionCount: 8,
    existingGrantStatus: "processing",
  });
  assert.equal(settled.alreadyGranted, true);
  const card = settled.patch.plans.find((entry) => entry.paymentIntentId === "pi_card");
  const bankEntry = settled.patch.plans.find((entry) => entry.paymentIntentId === "pi_bank");
  assert.equal(card.maxSessionsOverride, 8);
  assert.equal(bankEntry.maxSessionsOverride, 8);
  assert.equal(bankEntry.bankPaymentStatus, undefined);

  const failed = revokePlanGrant({ plans: bank.patch.plans }, {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: { separate: true, stacked: false, sessionsAdded: 8, replacedEnrollment: null },
  });
  assert.equal(failed.patch.plans.length, 1);
  assert.equal(failed.patch.plans[0].paymentIntentId, "pi_card");
  assert.equal(failed.patch.plans[0].maxSessionsOverride, 8);
});

test("an older processing bank payment succeeding does not replace another membership", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    startDate: "2026-12-16",
    paymentIntentId: "pi_card",
    maxSessionsOverride: 8,
    entryId: "card-entry",
  }], { membership_plan_id: "pkg" });
  const bank = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-10",
    paymentIntentId: "pi_3Ul9z4",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    sessionCount: 8,
    existingGrantStatus: null,
  });
  assert.equal(bank.alreadyGranted, false);
  assert.equal(bank.patch.plans.length, 2);
  const card = bank.patch.plans.find((entry) => entry.paymentIntentId === "pi_card");
  const added = bank.patch.plans.find((entry) => entry.paymentIntentId === "pi_3Ul9z4");
  assert.equal(card.startDate, "2026-12-16");
  assert.equal(card.maxSessionsOverride, 8);
  assert.equal(card.entryId, "card-entry");
  assert.equal(added.maxSessionsOverride, 8);
  assert.equal(added.startDate, "2026-12-10");
  assert.notEqual(added.entryId, "card-entry");
  assert.equal(bank.patch.membership_plan_id, undefined);
});

test("a failed bank payment removes only its own membership", () => {
  const row = client([
    { planId: "pkg", status: "active", startDate: "2026-12-10", entryId: "dec10", maxSessionsOverride: 8 },
    {
      planId: "pkg",
      status: "active",
      startDate: "2026-12-16",
      entryId: "dec16",
      paymentIntentId: "pi_bank",
      bankPaymentStatus: "processing",
      bankOwnerProcessing: true,
      maxSessionsOverride: 8,
      primary: true,
    },
  ], { membership_plan_id: "pkg" });
  const undone = revokePlanGrant(row, {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: { separate: true, stacked: false, sessionsAdded: 8, tookSlot: false, replacedEnrollment: null },
  });
  assert.equal(undone.noop, false);
  assert.equal(undone.patch.plans.length, 1);
  assert.equal(undone.patch.plans[0].entryId, "dec10");
  assert.equal(undone.patch.plans[0].maxSessionsOverride, 8);
  assert.equal(undone.patch.plans[0].primary, true);
});

test("processing grant adds the plan and remembers what was there before", () => {
  const before = client([
    { planId: "other", status: "active", maxSessionsOverride: 2 },
  ]);
  const grant = composePlanGrant(before, {
    planId: "pkg",
    today: TODAY,
    paymentIntentId: "pi_bank",
    bankProcessing: true,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
  });
  assert.equal(grant.alreadyGranted, false);
  assert.equal(grant.patch.membership_plan_id, "pkg");
  assert.equal(grant.patch.plans.length, 2);
  const added = grant.patch.plans.find((entry) => entry.planId === "pkg");
  assert.equal(added.paymentIntentId, "pi_bank");
  assert.equal(added.bankPaymentStatus, "processing");
  assert.equal(added.maxSessionsOverride, undefined);
  assert.equal(grant.patch.plans.find((entry) => entry.planId === "other").maxSessionsOverride, 2);
  assert.equal(grant.snapshot.tookSlot, true);
  assert.equal(grant.snapshot.replacedEnrollment, null);
});

test("a bank payment sitting in the slot counts as paid", () => {
  const plans = [{ planId: "pkg", status: "active", paymentIntentId: "pi_bank", bankPaymentStatus: "processing" }];
  assert.equal(slotCountsAsBankPaid(plans, "pkg"), true);
  assert.equal(slotCountsAsBankPaid(plans, "other"), false);
  assert.equal(slotCountsAsBankPaid([{ planId: "pkg", status: "active" }], "pkg"), false);
});

test("success after processing does not grant again or reset sessions", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    startDate: TODAY,
    paymentIntentId: "pi_bank",
    bankPaymentStatus: "processing",
    maxSessionsOverride: 3,
  }], { membership_plan_id: "pkg" });
  const again = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-15",
    paymentIntentId: "pi_bank",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
  });
  assert.equal(again.alreadyGranted, true);
  assert.equal(again.patch.plans.length, 1);
  assert.equal(again.patch.plans[0].maxSessionsOverride, 3);
  assert.equal(again.patch.plans[0].startDate, TODAY);
  assert.equal(again.patch.plans[0].bankPaymentStatus, undefined);
  assert.equal(again.patch.plans[0].paymentIntentId, "pi_bank");
  assert.equal(again.patch.membership_plan_id, undefined);
});

test("success keeps a hand-edited session count even if the payment id was dropped", () => {
  const held = client([
    { planId: "other", status: "active", maxSessionsOverride: 2 },
    { planId: "pkg", status: "active", startDate: TODAY, maxSessionsOverride: 3 },
  ], { membership_plan_id: "pkg" });
  const settled = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-15",
    paymentIntentId: "pi_bank",
    bankProcessing: false,
    takesSlot: true,
    isMembership: false,
    customerId: "cus_1",
    existingGrantStatus: "processing",
  });
  assert.equal(settled.alreadyGranted, true);
  const pkg = settled.patch.plans.find((entry) => entry.planId === "pkg");
  assert.equal(pkg.maxSessionsOverride, 3);
  assert.equal(pkg.startDate, TODAY);
  assert.equal(pkg.paymentIntentId, "pi_bank");
  assert.equal(pkg.bankPaymentStatus, undefined);
  assert.equal(settled.patch.plans.find((entry) => entry.planId === "other").maxSessionsOverride, 2);
  assert.equal(settled.patch.membership_plan_id, undefined);
});

test("a late processing event does not rebuild a grant that already succeeded", () => {
  const held = client([{ planId: "pkg", status: "active", maxSessionsOverride: 3 }]);
  const late = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-15",
    paymentIntentId: "pi_bank",
    bankProcessing: true,
    takesSlot: true,
    existingGrantStatus: "succeeded",
  });
  assert.equal(late.alreadyGranted, true);
  assert.equal(late.patch, null);
});

test("a repeated processing event does not rebuild the enrollment", () => {
  const held = client([{
    planId: "pkg",
    status: "active",
    paymentIntentId: "pi_bank",
    bankPaymentStatus: "processing",
    maxSessionsOverride: 3,
  }]);
  const again = composePlanGrant(held, {
    planId: "pkg",
    today: "2026-12-15",
    paymentIntentId: "pi_bank",
    bankProcessing: true,
    takesSlot: true,
  });
  assert.equal(again.alreadyGranted, true);
  assert.equal(again.patch, null);
});

test("failure removes only the plan this payment added", () => {
  const row = client([
    { planId: "other", status: "active", maxSessionsOverride: 4, startDate: "2026-01-01" },
    { planId: "pkg", status: "active", paymentIntentId: "pi_bank", bankPaymentStatus: "processing", startDate: TODAY },
  ], { membership_plan_id: "pkg", billing_anchor_day: 10 });
  const grant = {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: {
      tookSlot: true,
      previousMembershipPlanId: null,
      previousStripeSubscriptionId: null,
      previousMembershipCancelsAt: null,
      previousBillingAnchorDay: 10,
      replacedEnrollment: null,
    },
  };
  const undone = revokePlanGrant(row, grant);
  assert.equal(undone.noop, false);
  assert.equal(undone.patch.plans.length, 1);
  assert.equal(undone.patch.plans[0].planId, "other");
  assert.equal(undone.patch.plans[0].maxSessionsOverride, 4);
  assert.equal(undone.patch.membership_plan_id, null);
  assert.equal(undone.patch.bookings, undefined);
  const second = revokePlanGrant({ ...row, plans: undone.patch.plans, membership_plan_id: null }, { ...grant, status: "revoked" });
  assert.equal(second.noop, true);
});

test("failure puts back the enrollment this payment replaced, including its session count", () => {
  const previous = { planId: "pkg", status: "active", startDate: "2026-06-01", maxSessionsOverride: 5 };
  const row = client([
    { planId: "pkg", status: "active", paymentIntentId: "pi_bank", bankPaymentStatus: "processing", startDate: TODAY },
  ], { membership_plan_id: "pkg" });
  const undone = revokePlanGrant(row, {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: { tookSlot: false, replacedEnrollment: previous },
  });
  assert.deepEqual(undone.patch.plans[0], previous);
  assert.equal(undone.patch.membership_plan_id, undefined);
});

test("failure does not touch a later payment or a grant that already succeeded", () => {
  const later = client([
    { planId: "pkg", status: "active", paymentIntentId: "pi_later", maxSessionsOverride: 6 },
  ], { membership_plan_id: "pkg" });
  const grant = {
    status: "processing",
    plan_id: "pkg",
    payment_intent_id: "pi_bank",
    snapshot: { tookSlot: true, previousMembershipPlanId: null, replacedEnrollment: null },
  };
  assert.equal(revokePlanGrant(later, grant).reason, "superseded");
  assert.equal(revokePlanGrant(later, { ...grant, status: "succeeded" }).reason, "succeeded");
  const movedSlot = client([
    { planId: "pkg", status: "active", paymentIntentId: "pi_bank" },
    { planId: "mem", status: "active", maxSessionsOverride: 9 },
  ], { membership_plan_id: "mem" });
  const undone = revokePlanGrant(movedSlot, grant);
  assert.equal(undone.patch.membership_plan_id, undefined);
  assert.equal(undone.patch.plans.some((entry) => entry.planId === "mem" && entry.maxSessionsOverride === 9), true);
  assert.equal(undone.patch.plans.some((entry) => entry.planId === "pkg"), false);
});

test("webhook and purchase use the bank grant helpers, and the migration locks the table", () => {
  const webhook = readFileSync(new URL("../stripe-webhook/index.ts", import.meta.url), "utf8");
  const purchase = readFileSync(new URL("../create-payment-intent/index.ts", import.meta.url), "utf8");
  const sql = readFileSync(new URL("../../migrations/20261210190000_bank_payment_grants.sql", import.meta.url), "utf8");
  assert.match(webhook, /payment_intent\.processing/);
  assert.match(webhook, /payment_intent\.payment_failed/);
  assert.match(webhook, /payment_intent\.canceled/);
  assert.match(webhook, /composePlanGrant/);
  assert.match(webhook, /stripe_processed_events/);
  assert.match(webhook, /revokePlanGrant/);
  assert.doesNotMatch(webhook, /primary_trainer_id/);
  assert.doesNotMatch(purchase, /processingPlanPayment/);
  assert.doesNotMatch(purchase, /duplicateProcessingMessage/);
  assert.doesNotMatch(purchase, /can't be bought again/);
  assert.doesNotMatch(purchase, /assertNoProcessingPlanPayment/);
  assert.match(webhook, /sessionCount/);
  assert.doesNotMatch(purchase, /primary_trainer_id/);
  assert.match(sql, /revoke all on table public\.plan_payment_grants from public, anon, authenticated/i);
  assert.doesNotMatch(sql, /primary_trainer_id/);
  assert.doesNotMatch(sql, /grant select/i);
});
