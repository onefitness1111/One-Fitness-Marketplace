import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  enrollmentNeedsBackfill,
  invoiceMayBackfillPeriod,
  isOwnerOrAdmin,
  pickVerifiedPaidInvoice,
  planBackfillForEnrollment,
} from "./membershipBillingBackfill.mjs";

const src = readFileSync(new URL("../backfill-membership-billing-period/index.ts", import.meta.url), "utf8");
const code = src.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");

const paid = {
  id: "in_paid",
  status: "paid",
  paid: true,
  billing_reason: "subscription_cycle",
  lines: {
    data: [{
      type: "subscription",
      period: {
        start: Date.UTC(2026, 11, 21, 8, 0) / 1000,
        end: Date.UTC(2027, 0, 21, 8, 0) / 1000,
      },
    }],
  },
};

test("only owner or admin may backfill, and dry-run is the default", () => {
  assert.equal(isOwnerOrAdmin("owner"), true);
  assert.equal(isOwnerOrAdmin("admin"), true);
  assert.equal(isOwnerOrAdmin("coach"), false);
  assert.match(code, /dryRun = body\.dryRun !== false && body\.apply !== true/);
  assert.match(code, /isOwnerOrAdmin/);
  assert.doesNotMatch(code, /invoices\.pay/);
});

test("unpaid, voided, and frozen invoices cannot backfill a period", () => {
  assert.equal(invoiceMayBackfillPeriod({ ...paid, status: "open", paid: false }).ok, false);
  assert.equal(invoiceMayBackfillPeriod({ ...paid, status: "void", paid: false }).ok, false);
  assert.equal(invoiceMayBackfillPeriod(paid, { frozen: true }).ok, false);
  assert.equal(invoiceMayBackfillPeriod(paid).ok, true);
});

test("dry-run planning writes verified paid periods and skips past_due subscriptions", () => {
  const entry = { planId: "ten", status: "active", subscriptionId: "sub_1" };
  assert.equal(enrollmentNeedsBackfill(entry), true);
  const planned = planBackfillForEnrollment(entry, [paid], { frozen: false, subscriptionStatus: "active" });
  assert.equal(planned.changed, true);
  assert.equal(planned.enrollment.billingPeriodStart, "2026-12-21");
  assert.equal(planned.enrollment.billingPeriodEnd, "2027-01-21");
  assert.equal(planned.enrollment.billingPeriodInvoiceId, "in_paid");
  const skipped = planBackfillForEnrollment(entry, [paid], { subscriptionStatus: "past_due" });
  assert.equal(skipped.changed, false);
  assert.equal(skipped.reason, "past_due");
  assert.equal(pickVerifiedPaidInvoice([{ ...paid, status: "open", paid: false }]), null);
});
