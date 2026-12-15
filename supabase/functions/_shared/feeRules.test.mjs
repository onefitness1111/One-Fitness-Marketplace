import assert from "node:assert/strict";
import test from "node:test";
import { readFeeSettings } from "./feeSettings.mjs";
import { sessionFeeClientMessage } from "./sessionFeeCopy.mjs";
import { balanceCreditCents, isBalancePayment } from "./balancePayment.mjs";
import { purchaseCredit, renewalCreditAllowed, renewalCreditCents } from "./accountCredit.mjs";

const banned = /\bAI\b|generated|automatic/i;

test("each saved fee key is read on its own", () => {
  const partial = readFeeSettings({
    lateCancellationFeeCents: 1800,
    lateCancellationHours: "6",
    noShowFeeCents: 3000,
  });
  assert.equal(partial.lateCents, 1800);
  assert.equal(partial.lateHours, 6);
  assert.equal(partial.noshowCents, 3000);
  assert.equal(partial.closeCents, 3000);
  assert.equal(partial.closeHours, 4);

  const defaults = readFeeSettings({});
  assert.deepEqual(defaults, {
    lateHours: 12,
    closeHours: 4,
    lateCents: 1500,
    closeCents: 2500,
    noshowCents: 2500,
  });
  assert.equal(readFeeSettings({ noShowCancelHours: "" }).closeHours, 4);
  assert.equal(readFeeSettings({ lateCancellationFeeCents: 0 }).lateCents, 0);
});

test("the short-notice amount stays the no-show fee for a client cancel", () => {
  // A coach or owner Late Cancel does not use closeCents. That amount is
  // still what a client pays inside the short-notice window, and a no-show.
  const read = readFeeSettings({ lateCancellationFeeCents: 1500, noShowFeeCents: 2500 });
  assert.equal(read.lateCents, 1500);
  assert.equal(read.closeCents, 2500);
  assert.equal(read.noshowCents, 2500);
  assert.notEqual(read.lateCents, read.closeCents);
});

test("a session fee sentence names the fee and the outcome", () => {
  const charged = sessionFeeClientMessage({ kind: "close", cents: 2500, outcome: "charged" });
  const processing = sessionFeeClientMessage({ kind: "late", cents: 1500, outcome: "processing" });
  const balance = sessionFeeClientMessage({ kind: "noshow", cents: 2500, outcome: "balance" });
  assert.match(charged, /short-notice fee/);
  assert.match(charged, /was charged/);
  assert.match(charged, /back on your plan/);
  assert.match(processing, /late cancellation fee/);
  assert.match(processing, /Bank payment processing, usually 3 to 5 business days/);
  assert.match(balance, /no-show fee/);
  assert.match(balance, /added to your balance because the charge didn't go through/);
  assert.equal(balance.includes("back on your plan"), false);
  for (const text of [charged, processing, balance]) assert.equal(banned.test(text), false, text);
});

test("a balance payment credits the owed amount, not a larger charge", () => {
  assert.equal(isBalancePayment({ purpose: "balance", client_id: "11111111-1111-4111-8111-111111111111" }), true);
  assert.equal(isBalancePayment({ kind: "balance_payment", profile_id: "11111111-1111-4111-8111-111111111111" }), true);
  assert.equal(isBalancePayment({ staff_fee: "1", client_id: "11111111-1111-4111-8111-111111111111" }), false);
  assert.equal(balanceCreditCents({
    metadata: { balance_cents: "2500" },
    paidCents: 2800,
    intendedCents: 2500,
  }), 2500);
  assert.equal(balanceCreditCents({ metadata: {}, paidCents: 2500 }), 2500);
  assert.equal(balanceCreditCents({
    metadata: { balance_cents: "2500" },
    paidCents: 2000,
  }), 2000);
});

test("renewal credit skips a freeze, a zero invoice, and a first charge", () => {
  const ok = {
    billingReason: "subscription_cycle",
    amountDue: 42310,
    status: "draft",
    paused: false,
    frozen: false,
    balanceCents: 1000,
  };
  assert.equal(renewalCreditAllowed(ok), true);
  assert.equal(renewalCreditCents(1000, 42310), 1000);
  assert.equal(renewalCreditCents(50000, 42310), 42310);
  assert.equal(renewalCreditAllowed({ ...ok, amountDue: 0 }), false);
  assert.equal(renewalCreditAllowed({ ...ok, frozen: true }), false);
  assert.equal(renewalCreditAllowed({ ...ok, paused: true }), false);
  assert.equal(renewalCreditAllowed({ ...ok, billingReason: "subscription_create" }), false);
  assert.equal(renewalCreditAllowed({ ...ok, billingReason: "subscription_update" }), false);
  assert.equal(renewalCreditAllowed({ ...ok, balanceCents: -2500 }), false);
  assert.equal(renewalCreditAllowed({ ...ok, status: "open" }), false);
});

test("purchase credit reduces the price and leaves a fee, and never a zero charge", () => {
  assert.deepEqual(purchaseCredit({ balanceCents: 500, goodsCents: 4000, feeCents: 100 }), {
    creditCents: 500,
    chargeCents: 3600,
  });
  assert.deepEqual(purchaseCredit({ balanceCents: -2500, goodsCents: 4000, feeCents: 0 }), {
    creditCents: 0,
    chargeCents: 4000,
  });
  assert.deepEqual(purchaseCredit({ balanceCents: 4000, goodsCents: 4000, feeCents: 0 }), {
    creditCents: 3950,
    chargeCents: 50,
  });
  assert.equal(purchaseCredit({ balanceCents: 4000, goodsCents: 4000, feeCents: 120 }).creditCents <= 4000, true);
});
