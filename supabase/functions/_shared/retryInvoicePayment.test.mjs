import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  classifyInvoicePay,
  confirmationIsStale,
  invoicePayParams,
  invoiceRetryBlock,
  isOwnerOrAdmin,
  paymentIntentNeedsCustomer,
  paymentIntentNeedsNewMethod,
  paymentMethodSummary,
  resolveSavedPaymentMethod,
  retryEligible,
  retryIdempotencyKey,
  safeDeclineMessage,
} from "./retryInvoicePayment.mjs";

const src = readFileSync(new URL("../retry-invoice-payment/index.ts", import.meta.url), "utf8");
const shared = readFileSync(new URL("./retryInvoicePayment.mjs", import.meta.url), "utf8");
const code = src.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");
const sharedCode = shared.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");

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
  assert.match(code, /invoicePayParams\(payPaymentMethodId\)/);
  assert.match(code, /resolveSavedPaymentMethod/);
  assert.match(sharedCode, /invoice\.subscription|invoiceSubscriptionRef/);
  assert.match(sharedCode, /parent\?\.subscription_details\?\.subscription/);
  assert.match(sharedCode, /subscriptions\.retrieve/);
  assert.match(sharedCode, /paymentMethods\.list\(\{ customer: customerId, type: "card", limit: 10 \}\)/);
  assert.match(sharedCode, /paymentMethods\.list\(\{ customer: customerId, limit: 10 \}\)/);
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

test("insufficient_funds with try_again_later stays retryable on an attached card", () => {
  const method = { id: "pm_visa", customer: "cus_1" };
  const intent = {
    status: "requires_payment_method",
    last_payment_error: { decline_code: "insufficient_funds", advice_code: "try_again_later" },
  };
  assert.equal(paymentIntentNeedsNewMethod(intent, method, "cus_1"), false);
  assert.equal(retryEligible({
    invoice: openFailed,
    paymentIntent: intent,
    paymentMethod: method,
    customerId: "cus_1",
  }), true);
  assert.equal(invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: intent,
    paymentMethod: method,
    customerId: "cus_1",
  }), null);
});

test("processing_error and try_again_later stay retryable on an attached card", () => {
  const method = { id: "pm_visa", customer: "cus_1" };
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { decline_code: "processing_error" } },
    method,
    "cus_1",
  ), false);
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { advice_code: "try_again_later" } },
    method,
    "cus_1",
  ), false);
});

test("permanent card declines still need a new payment method", () => {
  const method = { id: "pm_visa", customer: "cus_1" };
  for (const decline of ["expired_card", "stolen_card", "lost_card", "pickup_card", "restricted_card", "fraudulent", "incorrect_number", "invalid_account", "do_not_try_again"]) {
    assert.equal(paymentIntentNeedsNewMethod(
      { status: "requires_payment_method", last_payment_error: { decline_code: decline } },
      method,
      "cus_1",
    ), true, decline);
    assert.equal(invoiceRetryBlock({
      invoice: openFailed,
      paymentIntent: { status: "requires_payment_method", last_payment_error: { decline_code: decline } },
      paymentMethod: method,
      customerId: "cus_1",
    }).code, "needs_new_payment_method", decline);
  }
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { decline_code: "generic_decline", advice_code: "do_not_try_again" } },
    method,
    "cus_1",
  ), true);
});

test("no attached card still needs a new payment method", () => {
  assert.equal(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { decline_code: "insufficient_funds" } },
    null,
    "cus_1",
  ), true);
  assert.equal(invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: { status: "requires_payment_method", last_payment_error: { decline_code: "insufficient_funds" } },
    paymentMethod: null,
    customerId: "cus_1",
  }).code, "needs_new_payment_method");
});

function mockStripe({
  methods = {},
  subscriptions = {},
  customer = { id: "cus_1", invoice_settings: { default_payment_method: null } },
  cards = [],
  any = [],
} = {}) {
  const calls = { retrievePm: [], retrieveSub: [], list: [] };
  return {
    calls,
    paymentMethods: {
      retrieve: async (id) => {
        calls.retrievePm.push(id);
        if (!methods[id]) throw new Error("missing pm");
        return methods[id];
      },
      list: async (params) => {
        calls.list.push(params);
        if (params.type === "card") return { data: cards };
        return { data: any };
      },
    },
    subscriptions: {
      retrieve: async (id) => {
        calls.retrieveSub.push(id);
        if (!subscriptions[id]) throw new Error("missing sub");
        return subscriptions[id];
      },
    },
    customers: {
      retrieve: async () => customer,
    },
  };
}

const visa = {
  id: "pm_visa_debit",
  customer: "cus_1",
  type: "card",
  created: 1_700_000_100,
  card: { brand: "visa", last4: "4242" },
};

test("saved method comes from invoice.subscription default_payment_method", async () => {
  const stripe = mockStripe({
    methods: { pm_visa_debit: visa },
    subscriptions: { sub_1: { id: "sub_1", default_payment_method: "pm_visa_debit" } },
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
    subscription: "sub_1",
  });
  assert.equal(method.id, "pm_visa_debit");
  assert.deepEqual(stripe.calls.retrieveSub, ["sub_1"]);
});

test("saved method comes from invoice.parent.subscription_details.subscription", async () => {
  const stripe = mockStripe({
    methods: { pm_visa_debit: visa },
    subscriptions: { sub_basil: { id: "sub_basil", default_payment_method: "pm_visa_debit" } },
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
    parent: { subscription_details: { subscription: "sub_basil" } },
  });
  assert.equal(method.id, "pm_visa_debit");
  assert.deepEqual(stripe.calls.retrieveSub, ["sub_basil"]);
});

test("expanded subscription default_payment_method does not need a second retrieve when present", async () => {
  const stripe = mockStripe({
    methods: { pm_visa_debit: visa },
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
    subscription: { id: "sub_1", default_payment_method: "pm_visa_debit" },
  });
  assert.equal(method.id, "pm_visa_debit");
  assert.deepEqual(stripe.calls.retrieveSub, []);
});

test("saved method falls back to the newest attached card from paymentMethods.list", async () => {
  const older = { ...visa, id: "pm_old", created: 10 };
  const newer = { ...visa, id: "pm_new", created: 20 };
  const stripe = mockStripe({
    cards: [older, newer],
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
    subscription: null,
  });
  assert.equal(method.id, "pm_new");
  assert.equal(stripe.calls.list[0].type, "card");
  assert.equal(stripe.calls.list[0].customer, "cus_1");
  assert.equal(stripe.calls.list[0].limit, 10);
});

test("saved method lists any attached type when no cards are on file", async () => {
  const bank = { id: "pm_bank", customer: "cus_1", type: "us_bank_account", created: 5 };
  const stripe = mockStripe({
    cards: [],
    any: [bank],
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
  });
  assert.equal(method.id, "pm_bank");
  assert.equal(stripe.calls.list.length, 2);
  assert.equal(stripe.calls.list[1].type, undefined);
});

test("invoice default still wins over the subscription card", async () => {
  const invoiceCard = { ...visa, id: "pm_invoice" };
  const stripe = mockStripe({
    methods: { pm_invoice: invoiceCard, pm_visa_debit: visa },
    subscriptions: { sub_1: { id: "sub_1", default_payment_method: "pm_visa_debit" } },
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: "pm_invoice",
    subscription: "sub_1",
  });
  assert.equal(method.id, "pm_invoice");
  assert.deepEqual(stripe.calls.retrieveSub, []);
});

test("customer invoice_settings default is used after subscription lookup misses", async () => {
  const stripe = mockStripe({
    methods: { pm_customer: { ...visa, id: "pm_customer" } },
    subscriptions: { sub_1: { id: "sub_1", default_payment_method: null } },
    customer: { id: "cus_1", invoice_settings: { default_payment_method: "pm_customer" } },
  });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    id: "in_280",
    default_payment_method: null,
    subscription: "sub_1",
  });
  assert.equal(method.id, "pm_customer");
});

test("retry of a subscription-only card pays with that payment_method id", async () => {
  const stripe = mockStripe({
    methods: { pm_visa_debit: visa },
    subscriptions: { sub_1: { id: "sub_1", default_payment_method: "pm_visa_debit" } },
  });
  const invoice = {
    ...openFailed,
    amount_due: 28000,
    amount_remaining: 28000,
    default_payment_method: null,
    subscription: "sub_1",
  };
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", invoice);
  const intent = {
    status: "requires_payment_method",
    last_payment_error: { decline_code: "insufficient_funds", advice_code: "try_again_later" },
  };
  assert.equal(method.id, "pm_visa_debit");
  assert.equal(retryEligible({
    invoice,
    paymentIntent: intent,
    paymentMethod: method,
    customerId: "cus_1",
  }), true);
  assert.deepEqual(invoicePayParams(method.id), { payment_method: "pm_visa_debit", off_session: true });
});

test("retry stays blocked when no attached card exists", async () => {
  const stripe = mockStripe({ cards: [], any: [] });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    ...openFailed,
    default_payment_method: null,
    subscription: null,
  });
  assert.equal(method, null);
  assert.equal(invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: openFailed.payment_intent,
    paymentMethod: method,
    customerId: "cus_1",
  }).code, "needs_new_payment_method");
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
