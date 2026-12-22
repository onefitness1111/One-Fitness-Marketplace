import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  classifyInvoicePay,
  invoiceRetryBlock,
  isOwnerOrAdmin,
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

test("idempotency key is scoped to the invoice, attempt, and PaymentIntent", () => {
  assert.equal(
    retryIdempotencyKey("in_failed", 1, "pi_failed"),
    "retry-invoice:in_failed:1:pi_failed",
  );
  assert.notEqual(
    retryIdempotencyKey("in_failed", 1, "pi_failed"),
    retryIdempotencyKey("in_failed", 2, "pi_failed"),
  );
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
