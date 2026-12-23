// Rules for an owner/admin retry of a failed Stripe invoice.
// The Edge Function re-reads Stripe and the local client row, then pays
// that same invoice. These helpers never create a charge of their own.

export const RETRY_OUTCOMES = ["succeeded", "declined", "processing", "needs_customer_action"];

export const NO_PAYMENT_METHOD_NOTICE = "No payment method on file.";

/// Stripe Smart Retry within this window is treated as already in flight.
export const AUTO_RETRY_SAFETY_WINDOW_MS = 60 * 60 * 1000;

export const NEW_METHOD_DECLINE_CODES = new Set([
  "authentication_required",
  "authentication_not_handled",
  "approve_with_id",
  "call_issuer",
  "card_not_supported",
  "currency_not_supported",
  "do_not_honor",
  "expired_card",
  "fraudulent",
  "generic_decline",
  "incorrect_number",
  "invalid_account",
  "invalid_cvc",
  "invalid_expiry_month",
  "invalid_expiry_year",
  "invalid_number",
  "lost_card",
  "merchant_blacklist",
  "new_account_information_available",
  "no_action_taken",
  "not_permitted",
  "pickup_card",
  "pin_try_exceeded",
  "restricted_card",
  "revocation_of_all_authorizations",
  "revocation_of_authorization",
  "security_violation",
  "service_not_allowed",
  "stolen_card",
  "stop_payment_order",
  "transaction_not_allowed",
  "withdrawal_count_limit_exceeded",
]);

export function isOwnerOrAdmin(role) {
  return role === "owner" || role === "admin";
}

export function paymentIntentIdOf(invoice) {
  const raw = invoice?.payment_intent;
  if (typeof raw === "string" && raw) return raw;
  if (raw && typeof raw === "object" && typeof raw.id === "string") return raw.id;
  const nested = invoice?.payments?.data?.[0]?.payment?.payment_intent;
  if (typeof nested === "string" && nested) return nested;
  if (nested && typeof nested === "object" && typeof nested.id === "string") return nested.id;
  return null;
}

export function paymentIntentStatusOf(invoice, paymentIntent) {
  if (paymentIntent?.status) return String(paymentIntent.status);
  const raw = invoice?.payment_intent;
  if (raw && typeof raw === "object" && raw.status) return String(raw.status);
  return null;
}

export function invoiceIsIntentionallySkipped(invoice, client) {
  const meta = invoice?.metadata ?? {};
  const flags = [meta.skipped, meta.intentionally_skipped, meta.skip, meta.freeze_skipped];
  if (flags.some((value) => value === true || value === "true" || value === "1" || value === "yes")) {
    return true;
  }
  if (invoice?.status === "void" && (meta.freeze === "true" || meta.freeze_void === "true")) {
    return true;
  }
  // A freeze voids renewals inside the freeze window. An invoice that is
  // still marked skipped on the client row is treated the same way.
  if (client?.invoice_skipped === true) return true;
  if (client?.membership_paused === true || client?.membershipPaused === true) return true;
  const pausedAt = client?.membership_paused_at ?? client?.membershipPausedAt ?? null;
  const freezeEnds = client?.membership_freeze_ends_at ?? client?.membershipFreezeEndsAt ?? null;
  if (pausedAt && freezeEnds) {
    const today = new Date().toISOString().slice(0, 10);
    if (today >= String(pausedAt).slice(0, 10) && today < String(freezeEnds).slice(0, 10)) return true;
  }
  return false;
}

export function paymentMethodIsAttached(method, customerId) {
  if (!method?.id) return false;
  const attached = typeof method.customer === "string" ? method.customer : method.customer?.id ?? null;
  if (!attached) return false;
  if (customerId && attached !== customerId) return false;
  return true;
}

export function imminentAutomaticRetry(invoice, now = Date.now()) {
  const next = Number(invoice?.next_payment_attempt);
  if (!Number.isFinite(next) || next <= 0) return false;
  const delta = next * 1000 - now;
  return delta > -AUTO_RETRY_SAFETY_WINDOW_MS && delta < AUTO_RETRY_SAFETY_WINDOW_MS;
}

export function paymentIntentNeedsCustomer(paymentIntent) {
  if (!paymentIntent) return false;
  const status = String(paymentIntent.status ?? "");
  if (status === "requires_action" || status === "requires_confirmation") return true;
  if (paymentIntent.next_action != null) return true;
  const decline = String(paymentIntent.last_payment_error?.decline_code ?? "");
  if (decline === "authentication_required") return true;
  return false;
}

export function paymentIntentNeedsNewMethod(paymentIntent, method, customerId) {
  if (!paymentMethodIsAttached(method, customerId)) return true;
  if (!paymentIntent) return false;
  const status = String(paymentIntent.status ?? "");
  if (status !== "requires_payment_method") return false;
  const decline = String(
    paymentIntent.last_payment_error?.decline_code
      || paymentIntent.last_payment_error?.code
      || "",
  );
  if (!decline) return false;
  return NEW_METHOD_DECLINE_CODES.has(decline);
}

export function confirmationIsStale({
  invoice,
  paymentMethod,
  confirmedInvoiceId,
  confirmedAmountDueCents,
  confirmedPaymentMethodId,
} = {}) {
  if (!confirmedInvoiceId || confirmedAmountDueCents == null || !confirmedPaymentMethodId) return true;
  if (String(invoice?.id ?? "") !== String(confirmedInvoiceId)) return true;
  const amount = Number(invoice?.amount_due ?? invoice?.amount_remaining ?? NaN);
  if (!Number.isFinite(amount) || amount !== Number(confirmedAmountDueCents)) return true;
  if (String(paymentMethod?.id ?? "") !== String(confirmedPaymentMethodId)) return true;
  return false;
}

export function invoiceRetryBlock({ invoice, client, paymentIntent, paymentMethod, customerId, now } = {}) {
  if (!invoice?.id) {
    return { code: "invoice_not_found", message: "That invoice was not found." };
  }
  const status = String(invoice.status ?? "");
  if (status === "paid" || invoice.paid === true) {
    return { code: "invoice_paid", message: "This invoice is already paid." };
  }
  if (status === "void") {
    return { code: "invoice_voided", message: "This invoice was voided." };
  }
  if (status === "draft") {
    return { code: "invoice_draft", message: "This invoice is still a draft." };
  }
  if (status === "uncollectible") {
    return { code: "invoice_uncollectible", message: "This invoice was marked uncollectible." };
  }
  if (invoiceIsIntentionallySkipped(invoice, client)) {
    return { code: "invoice_skipped", message: "This invoice was intentionally skipped." };
  }
  if (status !== "open") {
    return { code: "invoice_not_open", message: "This invoice is not open." };
  }
  const remaining = Number(invoice.amount_remaining ?? invoice.amount_due ?? 0);
  if (!Number.isFinite(remaining) || remaining <= 0) {
    return { code: "invoice_paid", message: "This invoice has nothing left to pay." };
  }
  const attempted = invoice.attempted === true || Number(invoice.attempt_count ?? 0) > 0;
  if (!attempted) {
    return { code: "invoice_not_failed", message: "This invoice has not failed a payment yet." };
  }
  const piStatus = paymentIntentStatusOf(invoice, paymentIntent);
  if (piStatus === "processing") {
    return {
      code: "payment_processing",
      outcome: "processing",
      message: "A payment for this invoice is already processing.",
    };
  }
  if (paymentIntentNeedsCustomer(paymentIntent) || piStatus === "requires_action" || piStatus === "requires_confirmation") {
    return {
      code: "needs_customer_action",
      outcome: "needs_customer_action",
      message: "The customer must finish authentication before this invoice can be paid.",
    };
  }
  if (piStatus === "succeeded") {
    return { code: "invoice_paid", message: "This invoice is already paid." };
  }
  if (imminentAutomaticRetry(invoice, now ?? Date.now())) {
    return {
      code: "automatic_retry_imminent",
      outcome: "processing",
      message: "Stripe is about to retry this invoice automatically.",
    };
  }
  if (paymentMethod !== undefined && paymentIntentNeedsNewMethod(paymentIntent, paymentMethod, customerId)) {
    return {
      code: "needs_new_payment_method",
      message: "This invoice needs a new payment method before it can be retried.",
    };
  }
  return null;
}

export function retryEligible(args) {
  return invoiceRetryBlock(args) == null;
}

export function retryIdempotencyKey(invoiceId, attemptCount, paymentMethodId) {
  const id = String(invoiceId ?? "").trim();
  const attempt = Number.isFinite(Number(attemptCount)) ? Number(attemptCount) : 0;
  const method = String(paymentMethodId ?? "none").trim() || "none";
  return `retry-invoice:${id}:${attempt}:${method}`;
}

export function paymentMethodSummary(method) {
  if (!method) return { onFile: false, id: null, label: NO_PAYMENT_METHOD_NOTICE };
  const type = method.type === "us_bank_account" || method.type === "bank" ? "bank" : "card";
  const brand = type === "bank"
    ? (method.us_bank_account?.bank_name || method.brand || "Bank account")
    : (method.card?.brand || method.brand || "Card");
  const last4 = type === "bank"
    ? (method.us_bank_account?.last4 || method.last4 || "")
    : (method.card?.last4 || method.last4 || "");
  const prettyBrand = brandLabel(brand);
  const label = last4 ? `${prettyBrand} •••• ${last4}` : prettyBrand;
  return { onFile: true, id: method.id ?? null, type, brand: prettyBrand, last4, label };
}

function brandLabel(brand) {
  const key = String(brand ?? "").toLowerCase();
  switch (key) {
    case "visa":
      return "Visa";
    case "mastercard":
      return "Mastercard";
    case "amex":
      return "American Express";
    case "discover":
      return "Discover";
    default:
      return brand ? String(brand) : "Card";
  }
}

export function safeDeclineMessage(error) {
  const raw = typeof error === "string"
    ? error
    : (error?.decline_code || error?.code || error?.message || "");
  const text = String(raw ?? "").trim();
  if (!text) return "The payment was declined.";
  if (/sk_(live|test)_|rk_live_|whsec_|secret|client_secret/i.test(text)) {
    return "The payment was declined.";
  }
  if (text.length > 180) return "The payment was declined.";
  return text;
}

export function classifyInvoicePay({ invoice, paymentIntent, error } = {}) {
  const hostedInvoiceUrl = invoice?.hosted_invoice_url ?? null;
  const piStatus = paymentIntentStatusOf(invoice, paymentIntent);
  if (invoice?.status === "paid" || invoice?.paid === true || piStatus === "succeeded") {
    return {
      outcome: "succeeded",
      message: "Succeeded",
      hostedInvoiceUrl,
    };
  }
  if (piStatus === "processing") {
    return {
      outcome: "processing",
      message: "Processing",
      hostedInvoiceUrl,
    };
  }
  if (piStatus === "requires_action" || piStatus === "requires_confirmation") {
    return {
      outcome: "needs_customer_action",
      message: "Needs customer action",
      hostedInvoiceUrl,
    };
  }
  const code = String(error?.code ?? error?.raw?.code ?? "");
  if (
    code === "invoice_payment_intent_requires_action" ||
    code === "authentication_required" ||
    code === "requires_action"
  ) {
    return {
      outcome: "needs_customer_action",
      message: "Needs customer action",
      hostedInvoiceUrl: hostedInvoiceUrl ?? error?.hosted_invoice_url ?? null,
    };
  }
  if (code === "invoice_payment_intent_processing" || piStatus === "processing") {
    return {
      outcome: "processing",
      message: "Processing",
      hostedInvoiceUrl,
    };
  }
  if (error || piStatus === "requires_payment_method" || piStatus === "canceled") {
    const declineReason = safeDeclineMessage(error ?? { message: "The payment was declined." });
    return {
      outcome: "declined",
      message: "Declined",
      declineReason,
      hostedInvoiceUrl,
    };
  }
  return {
    outcome: "processing",
    message: "Processing",
    hostedInvoiceUrl,
  };
}

export function formatUsdFromCents(cents) {
  const amount = Number(cents ?? 0) / 100;
  return `$${amount.toFixed(2)}`;
}
