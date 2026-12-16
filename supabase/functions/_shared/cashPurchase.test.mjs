import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  agreedPriceFields,
  cashAmountRefusal,
  cashDefaultCents,
  cashReceiptAction,
  cashReceiptText,
  composeCashPlans,
  dayBefore,
  enrollmentPaidInCash,
  extendCashDueOn,
  nextCashDueOn,
  validIdempotencyKey,
} from "./cashPurchase.mjs";

const migration = readFileSync(
  new URL("../../migrations/20261212180000_cash_purchases.sql", import.meta.url),
  "utf8",
);

test("a coupon comes off the price, and zero is not cash", () => {
  assert.equal(cashDefaultCents(10000, null), 10000);
  assert.equal(cashDefaultCents(10000, { type: "percent", percentOff: 10 }), 9000);
  assert.equal(cashDefaultCents(10000, { type: "flat", flatOffCents: 1500 }), 8500);
  assert.equal(cashDefaultCents(10000, { type: "percent", percentOff: 100 }), 0);
});

test("coaches cannot type an amount, and the owner can", () => {
  assert.equal(cashAmountRefusal({ role: "coach", expectedCents: 8000, amountCents: 8000 }), null);
  assert.match(cashAmountRefusal({ role: "coach", expectedCents: 8000, amountCents: 1000 }), /set price/);
  assert.equal(cashAmountRefusal({ role: "owner", expectedCents: 8000, amountCents: 7500 }), null);
  assert.match(cashAmountRefusal({ role: "owner", expectedCents: 8000, amountCents: 0 }), /given free/);
  assert.match(cashAmountRefusal({ role: "client", expectedCents: 8000, amountCents: 8000 }), /owner/);
});

test("a second tap of the same key does not grant again", () => {
  assert.equal(validIdempotencyKey("abc"), false);
  assert.equal(validIdempotencyKey("abcd1234"), true);
  assert.equal(cashReceiptAction(null), "start");
  assert.equal(cashReceiptAction({ granted: false }), "busy");
  assert.equal(cashReceiptAction({ granted: true }), "finish");
  assert.equal(cashReceiptAction({ granted: true, result: { ok: true } }), "replay");
});

test("cash memberships come due on the billing day and do not keep a card subscription", () => {
  const due = nextCashDueOn(new Date("2026-12-10T20:00:00Z"), 21);
  assert.equal(due, "2026-12-21");
  assert.equal(dayBefore(due), "2026-12-20");
  const extended = extendCashDueOn("2026-12-21", new Date("2026-12-10T20:00:00Z"), 21);
  assert.equal(extended, "2027-01-21");
  const late = extendCashDueOn("2026-12-01", new Date("2026-12-10T20:00:00Z"), 21);
  assert.equal(late, "2026-12-21");

  const first = composeCashPlans({
    plans: [],
    membershipPlanId: null,
    planId: "mem",
    today: "2026-12-10",
    termMonths: null,
    isMembership: true,
    renewalDueOn: due,
    receiptKey: "key-one",
    priceFields: agreedPriceFields(48000, 45000),
  });
  const entry = first.plans[0];
  assert.equal(entry.paymentMethod, "cash");
  assert.equal(entry.startDate, "2026-12-10");
  assert.equal(entry.renewalDueOn, "2026-12-21");
  assert.equal(entry.endsAt, "2026-12-20");
  assert.equal(entry.subscriptionId, undefined);
  assert.equal(entry.priceCents, 45000);
  assert.equal(entry.maxSessionsOverride, undefined);

  const again = composeCashPlans({
    plans: first.plans,
    membershipPlanId: "mem",
    planId: "mem",
    today: "2027-01-10",
    isMembership: true,
    renewalDueOn: "2027-01-21",
    receiptKey: "key-two",
    priceFields: {},
  });
  assert.equal(again.extended, true);
  assert.equal(again.plans[0].startDate, "2026-12-10");
  assert.equal(again.plans[0].renewalDueOn, "2027-01-21");
  assert.equal(again.plans[0].priceCents, 45000);

  const replay = composeCashPlans({
    plans: again.plans,
    planId: "mem",
    today: "2027-01-10",
    isMembership: true,
    renewalDueOn: "2027-02-21",
    receiptKey: "key-two",
  });
  assert.equal(replay.alreadyApplied, true);
  assert.equal(replay.plans[0].renewalDueOn, "2027-01-21");
});

test("a cash membership still in its period counts as paid", () => {
  assert.equal(enrollmentPaidInCash({ paymentMethod: "cash", status: "active", renewalDueOn: "2026-12-21" }, "2026-12-20"), true);
  assert.equal(enrollmentPaidInCash({ paymentMethod: "cash", status: "active", renewalDueOn: "2026-12-21" }, "2026-12-21"), false);
  assert.equal(enrollmentPaidInCash({ paymentMethod: "card", status: "active" }, "2026-12-01"), false);
  assert.equal(enrollmentPaidInCash({ paymentMethod: "cash", status: "active" }, "2026-12-01"), false);
});

test("the receipt reuses the paid-purchase wording", () => {
  const text = cashReceiptText({ amountCents: 7200, planName: "8 Sessions", membership: true, agreedCents: 8000 });
  assert.match(text, /Your payment of \$72\.00 for 8 Sessions was successful\./);
  assert.match(text, /Your price is \$80\.00 each month\./);
  assert.match(text, /Your membership is now active\./);
  assert.doesNotMatch(text, /card was charged/i);
  assert.doesNotMatch(text, /\bAI\b|generated|automatic/i);
});

test("cash beside a processing bank payment is its own membership", () => {
  const plans = [{
    planId: "pkg",
    status: "active",
    startDate: "2026-12-01",
    paymentIntentId: "pi_bank",
    bankPaymentStatus: "processing",
    bankOwnerProcessing: true,
    maxSessionsOverride: 8,
  }];
  const added = composeCashPlans({
    plans,
    planId: "pkg",
    today: "2026-12-16",
    isMembership: false,
    receiptKey: "cashkey01",
    packageSessions: 8,
  });
  assert.equal(added.preserveExisting, true);
  assert.equal(added.alreadyApplied, false);
  assert.equal(added.plans.length, 2);
  assert.equal(added.plans[0].paymentIntentId, "pi_bank");
  assert.equal(added.plans[0].bankPaymentStatus, "processing");
  assert.equal(added.plans[0].maxSessionsOverride, 8);
  assert.equal(added.plans[1].cashReceiptKey, "cashkey01");
  assert.equal(added.plans[1].maxSessionsOverride, 8);
  const again = composeCashPlans({
    plans: added.plans,
    planId: "pkg",
    today: "2026-12-16",
    isMembership: false,
    receiptKey: "cashkey01",
    packageSessions: 8,
  });
  assert.equal(again.alreadyApplied, true);
  assert.equal(again.plans.length, 2);
});

test("the migration locks the new table and does not read private profile fields", () => {
  assert.match(migration, /revoke all on table public\.cash_purchase_receipts from public, anon, authenticated/);
  assert.match(migration, /revoke all on function public\.reject_lapsed_cash_membership\(\) from public, anon, authenticated/);
  assert.match(migration, /revoke all on function public\.book_single_session/);
  assert.match(migration, /staff_cash/);
  const sql = migration.split("\n").filter((line) => !line.trim().startsWith("--")).join("\n");
  assert.doesNotMatch(sql, /primary_trainer_id/);
  assert.doesNotMatch(migration, /20261201040000|20261201040100|20261201014100/);
  assert.doesNotMatch(sql, /\b(email|phone|billing_address)\b/i);
});
