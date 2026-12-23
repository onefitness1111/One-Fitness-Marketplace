import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  classifyInvoicePay,
  confirmationIsStale,
  invoiceRetryBlock,
  isOwnerOrAdmin,
  paymentIntentNeedsCustomer,
  paymentIntentNeedsNewMethod,
  paymentMethodSummary,
  retryEligible,
  retryIdempotencyKey,
  safeDeclineMessage,
} from "./retryInvoicePayment.mjs";

const src = readFileSync(new URL("../retry-invoice-payment/index.ts", import.meta.url), "utf8");
const code = src.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");

const openFailed = {
  id: "in_failed",
  status: "open",
  paid: false,
  attempted: true,
  attempt_count: 1,
  amount_remaining: 9900,
  amount_due: 9900,
  hosted_invoice_url: "https://invoice.stripe.com/i/test",
  payment_intent: { id: "pi_failed", status: "requires_payment_method" },
  metadata: {},
};

test("only owner or admin may retry", () => {
  assert.equal(isOwnerOrAdmin("owner"), true);
  assert.equal(isOwnerOrAdmin("admin"), true);
  assert.equal(isOwnerOrAdmin("coach"), false);
  assert.equal(isOwnerOrAdmin("client"), false);
  assert.equal(isOwnerOrAdmin(""), false);
});

test("the function checks the caller role on the server and pays the existing invoice", () => {
  assert.match(code, /auth\.getUser\(\)/);
  assert.match(code, /isOwnerOrAdmin\(me\?\.role\)/);
  assert.match(code, /stripe\.invoices\.retrieve/);
  assert.match(code, /stripe\.invoices\.pay\(/);
  assert.match(code, /payment_method: confirmedPaymentMethodId/);
  assert.match(code, /confirmedInvoiceId/);
  assert.match(code, /confirmedAmountDueCents/);
  assert.match(code, /confirmedPaymentMethodId/);
  assert.match(code, /confirmation_stale/);
  assert.match(code, /idempotencyKey/);
  assert.doesNotMatch(code, /paymentIntents\.create/);
  assert.doesNotMatch(code, /invoices\.create/);
  assert.doesNotMatch(code, /charges\.create/);
  assert.match(code, /invoice_payment_retry_audit/);
  assert.match(code, /invoice_retry_locks/);
});

test("an open failed unpaid invoice can be retried", () => {
  assert.equal(retryEligible({ invoice: openFailed, paymentIntent: openFailed.payment_intent }), true);
  assert.equal(invoiceRetryBlock({ invoice: openFailed, paymentIntent: openFailed.payment_intent }), null);
});

test("paid, voided, draft, uncollectible, and skipped invoices are rejected", () => {
  assert.equal(invoiceRetryBlock({ invoice: { ...openFailed, status: "paid", paid: true } }).code, "invoice_paid");
  assert.equal(invoiceRetryBlock({ invoice: { ...openFailed, status: "void" } }).code, "invoice_voided");
  assert.equal(invoiceRetryBlock({ invoice: { ...openFailed, status: "draft" } }).code, "invoice_draft");
  assert.equal(invoiceRetryBlock({ invoice: { ...openFailed, status: "uncollectible" } }).code, "invoice_uncollectible");
  assert.equal(
    invoiceRetryBlock({ invoice: { ...openFailed, metadata: { intentionally_skipped: "true" } } }).code,
    "invoice_skipped",
  );
  assert.equal(
    invoiceRetryBlock({ invoice: openFailed, client: { invoice_skipped: true } }).code,
    "invoice_skipped",
  );
});

test("an open invoice that has not failed yet is not retried", () => {
  const block = invoiceRetryBlock({
    invoice: { ...openFailed, attempted: false, attempt_count: 0 },
  });
  assert.equal(block.code, "invoice_not_failed");
});

test("a processing PaymentIntent is not paid again", () => {
  const block = invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: { id: "pi_failed", status: "processing" },
  });
  assert.equal(block.code, "payment_processing");
  assert.equal(block.outcome, "processing");
});

test("requires_action is needs customer action, not a second charge", () => {
  const block = invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: { id: "pi_failed", status: "requires_action" },
  });
  assert.equal(block.outcome, "needs_customer_action");
});

test("idempotency key is scoped to the invoice, attempt, and confirmed payment method", () => {
  assert.equal(
    retryIdempotencyKey("in_failed", 1, "pm_visa"),
    "retry-invoice:in_failed:1:pm_visa",
  );
  assert.notEqual(
    retryIdempotencyKey("in_failed", 1, "pm_visa"),
    retryIdempotencyKey("in_failed", 2, "pm_visa"),
  );
  assert.notEqual(
    retryIdempotencyKey("in_failed", 1, "pm_visa"),
    retryIdempotencyKey("in_failed", 1, "pm_other"),
  );
});

test("stale confirmation is detected when invoice, amount, or payment method changed", () => {
  const method = { id: "pm_visa", customer: "cus_1" };
  assert.equal(confirmationIsStale({
    invoice: openFailed,
    paymentMethod: method,
    confirmedInvoiceId: "in_failed",
    confirmedAmountDueCents: 9900,
    confirmedPaymentMethodId: "pm_visa",
  }), false);
  assert.equal(confirmationIsStale({
    invoice: { ...openFailed, amount_due: 12000 },
    paymentMethod: method,
    confirmedInvoiceId: "in_failed",
    confirmedAmountDueCents: 9900,
    confirmedPaymentMethodId: "pm_visa",
  }), true);
  assert.equal(confirmationIsStale({
    invoice: openFailed,
    paymentMethod: { id: "pm_other", customer: "cus_1" },
    confirmedInvoiceId: "in_failed",
    confirmedAmountDueCents: 9900,
    confirmedPaymentMethodId: "pm_visa",
  }), true);
});

test("requires_action, next_action, and authentication_required need the customer", () => {
  assert.equal(paymentIntentNeedsCustomer({ status: "requires_action" }), true);
  assert.equal(paymentIntentNeedsCustomer({ status: "requires_confirmation" }), true);
  assert.equal(paymentIntentNeedsCustomer({ status: "requires_payment_method", next_action: { type: "use_stripe_sdk" } }), true);
  assert.equal(paymentIntentNeedsCustomer({
    status: "requires_payment_method",
    last_payment_error: { decline_code: "authentication_required" },
  }), true);
});

test("a hard decline or detached payment method needs a new method", () => {
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { decline_code: "stolen_card" } },
    { id: "pm_visa", customer: "cus_1" },
    "cus_1",
  ), true);
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method" },
    { id: "pm_visa", customer: null },
    "cus_1",
  ), true);
});

test("paused or frozen memberships cannot retry", () => {
  assert.equal(
    invoiceRetryBlock({ invoice: openFailed, client: { membership_paused: true } }).code,
    "invoice_skipped",
  );
});

test("an imminent Stripe automatic retry is treated as processing", () => {
  const soon = Math.floor(Date.now() / 1000) + 60;
  const block = invoiceRetryBlock({
    invoice: { ...openFailed, next_payment_attempt: soon },
    paymentIntent: openFailed.payment_intent,
  });
  assert.equal(block.code, "automatic_retry_imminent");
  assert.equal(block.outcome, "processing");
});

test("classifies succeeded, declined, processing, and needs_customer_action", () => {
  assert.equal(classifyInvoicePay({ invoice: { ...openFailed, status: "paid", paid: true } }).outcome, "succeeded");
  assert.equal(
    classifyInvoicePay({
      invoice: openFailed,
      paymentIntent: { status: "requires_payment_method" },
      error: { code: "card_declined", message: "Your card was declined." },
    }).outcome,
    "declined",
  );
  assert.equal(
    classifyInvoicePay({
      invoice: openFailed,
      paymentIntent: { status: "processing" },
    }).outcome,
    "processing",
  );
  const action = classifyInvoicePay({
    invoice: openFailed,
    error: { code: "invoice_payment_intent_requires_action" },
  });
  assert.equal(action.outcome, "needs_customer_action");
  assert.equal(action.hostedInvoiceUrl, openFailed.hosted_invoice_url);
});

test("decline messages stay safe and payment method labels show brand and last 4", () => {
  assert.equal(safeDeclineMessage({ message: "Your card was declined." }), "Your card was declined.");
  assert.equal(safeDeclineMessage({ message: "bad sk_test_abc123" }), "The payment was declined.");
  assert.equal(paymentMethodSummary(null).label, "No payment method on file.");
  assert.equal(
    paymentMethodSummary({ type: "card", card: { brand: "visa", last4: "4242" } }).label,
    "Visa •••• 4242",
  );
});
