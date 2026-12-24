// Deno wrapper so `deno test` covers the same retry helpers as node --test.
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  invoicePayParams,
  invoiceRetryBlock,
  paymentIntentNeedsNewMethod,
  resolveSavedPaymentMethod,
  retryEligible,
} from "./retryInvoicePayment.mjs";

const visa = {
  id: "pm_visa_debit",
  customer: "cus_1",
  type: "card",
  created: 1_700_000_100,
  card: { brand: "visa", last4: "4242" },
};

const openFailed = {
  id: "in_failed",
  status: "open",
  paid: false,
  attempted: true,
  attempt_count: 1,
  amount_remaining: 28000,
  amount_due: 28000,
  payment_intent: { id: "pi_failed", status: "requires_payment_method" },
  metadata: {},
};

function mockStripe(subscriptions: Record<string, unknown> = {}) {
  return {
    paymentMethods: {
      retrieve: (id: string) => {
        if (id !== visa.id) return Promise.reject(new Error("missing pm"));
        return Promise.resolve(visa);
      },
      list: () => Promise.resolve({ data: [] }),
    },
    subscriptions: {
      retrieve: (id: string) => {
        const sub = subscriptions[id];
        if (!sub) return Promise.reject(new Error("missing sub"));
        return Promise.resolve(sub);
      },
    },
    customers: {
      retrieve: () => Promise.resolve({ id: "cus_1", invoice_settings: { default_payment_method: null } }),
    },
  };
}

Deno.test("subscription default_payment_method is resolved from invoice.subscription", async () => {
  const stripe = mockStripe({ sub_1: { id: "sub_1", default_payment_method: visa.id } });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    default_payment_method: null,
    subscription: "sub_1",
  });
  assertEquals(method?.id, visa.id);
});

Deno.test("subscription default_payment_method is resolved from parent.subscription_details", async () => {
  const stripe = mockStripe({ sub_basil: { id: "sub_basil", default_payment_method: visa.id } });
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", {
    default_payment_method: null,
    parent: { subscription_details: { subscription: "sub_basil" } },
  });
  assertEquals(method?.id, visa.id);
});

Deno.test("insufficient_funds with an attached card can be retried and pays that method", async () => {
  const stripe = mockStripe({ sub_1: { id: "sub_1", default_payment_method: visa.id } });
  const invoice = { ...openFailed, default_payment_method: null, subscription: "sub_1" };
  const method = await resolveSavedPaymentMethod(stripe, "cus_1", invoice);
  const intent = {
    status: "requires_payment_method",
    last_payment_error: { decline_code: "insufficient_funds", advice_code: "try_again_later" },
  };
  assertEquals(paymentIntentNeedsNewMethod(intent, method, "cus_1"), false);
  assertEquals(retryEligible({ invoice, paymentIntent: intent, paymentMethod: method, customerId: "cus_1" }), true);
  assertEquals(invoicePayParams(method.id), { payment_method: visa.id, off_session: true });
});

Deno.test("expired_card and a missing card still need a new payment method", () => {
  const method = visa;
  assertEquals(paymentIntentNeedsNewMethod(
    { status: "requires_payment_method", last_payment_error: { decline_code: "expired_card" } },
    method,
    "cus_1",
  ), true);
  assertEquals(invoiceRetryBlock({
    invoice: openFailed,
    paymentIntent: openFailed.payment_intent,
    paymentMethod: null,
    customerId: "cus_1",
  })?.code, "needs_new_payment_method");
});
