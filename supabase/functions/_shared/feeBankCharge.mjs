// Staff fee charged to a saved card or a saved US bank account.
//
// A bank debit stays "processing" for a few business days. That is pending,
// not a decline and not money already collected. The webhook settles it
// when Stripe later sends payment_intent.succeeded or
// payment_intent.payment_failed. A session fee charged to a saved bank
// uses the same ledger. The amount comes from the PaymentIntent when the
// charge recorded it, so a saved fee setting is not forced back to $15/$25.

export const STAFF_FEE_CENTS = { late: 1500, close: 2500, noshow: 2500 };

export const STAFF_FEE_LABELS = {
  late: "Late cancellation fee",
  close: "Short-notice cancellation fee",
  noshow: "No-show fee",
};

export const BANK_PROCESSING_OWNER_MESSAGE =
  "Bank payment processing (usually 3 to 5 business days)";

export const BANK_RECONNECT_MESSAGE =
  "This bank account can't be charged until the client reconnects it in the app.";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value) {
  return UUID.test(String(value || "").trim());
}

export function cardBrandTitle(brand) {
  switch (String(brand || "").toLowerCase()) {
    case "visa":
      return "Visa";
    case "mastercard":
      return "Mastercard";
    case "amex":
      return "American Express";
    case "discover":
      return "Discover";
    case "diners":
      return "Diners Club";
    case "jcb":
      return "JCB";
    case "unionpay":
      return "UnionPay";
    default:
      return "Card";
  }
}

function fourDigits(value) {
  const text = String(value || "");
  return /^\d{4}$/.test(text) ? text : "";
}

/// Stripe PaymentMethod → the fields this charge flow is allowed to keep.
/// Routing numbers, fingerprints, and bank names are not copied.
export function normalizeSavedMethod(pm, defaultId) {
  if (!pm || typeof pm !== "object") return null;
  const id = String(pm.id || "");
  if (!id) return null;
  const isDefault = Boolean(defaultId) && pm.id === defaultId;
  if (pm.type === "card") {
    return {
      id,
      type: "card",
      brand: String(pm.card?.brand || "card"),
      last4: fourDigits(pm.card?.last4),
      isDefault,
      hasAddress: String(pm.billing_details?.address?.line1 || "").trim().length > 0,
    };
  }
  if (pm.type === "us_bank_account") {
    return {
      id,
      type: "bank",
      brand: "Bank account",
      last4: fourDigits(pm.us_bank_account?.last4),
      isDefault,
      hasAddress: true,
    };
  }
  return null;
}

/// Customer's default payment method, otherwise a card, otherwise a bank.
export function pickChargeMethod(methods) {
  const list = (methods || []).filter((m) => m && (m.type === "card" || m.type === "bank"));
  return list.find((m) => m.isDefault) || list.find((m) => m.type === "card") || list.find((m) => m.type === "bank") || null;
}

/// A saved card, chosen the way charge-client always has: the customer's
/// default when that default is a card, otherwise the first card.
export function cardOnlyMethod(methods) {
  const cards = (methods || []).filter((m) => m && m.type === "card");
  return cards.find((m) => m.isDefault) || cards[0] || null;
}

/// What the installed app charges when it does not send a payment method id.
/// A card wins, including when a bank is the customer's default, so a client
/// who already has a card is charged on that card. A bank is used only when
/// there is no card.
export function legacyChargeMethod(methods) {
  const card = cardOnlyMethod(methods);
  if (card) return card;
  const banks = (methods || []).filter((m) => m && m.type === "bank");
  return banks.find((m) => m.isDefault) || banks[0] || null;
}

/// The `card` object the installed Charge card panel prints as
/// "$brand •••• $last4". Card brands stay as Stripe sends them. A bank is
/// labeled "Bank account". The last 4 is included only for the owner.
export function legacyPreviewCard(method, { revealBankLast4 = false } = {}) {
  if (!method) return null;
  if (method.type !== "bank") {
    return { brand: String(method.brand || "card"), last4: fourDigits(method.last4) };
  }
  return {
    brand: "Bank account",
    last4: revealBankLast4 ? fourDigits(method.last4) : "",
  };
}

/// hasCard / card / needsAddress for the installed app. A bank counts only
/// when it has an active off-session mandate. Otherwise the panel keeps
/// "No card on file".
export function legacyPreviewFields(method, { revealBankLast4 = false } = {}) {
  if (!method || (method.type === "bank" && method.offSession !== true)) {
    return { hasCard: false, card: null, needsAddress: false };
  }
  return {
    hasCard: true,
    card: legacyPreviewCard(method, { revealBankLast4 }),
    needsAddress: method.type !== "bank" && !method.hasAddress,
  };
}

/**
 * Body for a bank fee. The installed app (1.2.2) treats the charge as
 * accepted only when `charged` is true, and it does not read `processing`.
 * A processing debit therefore sets both: charged so that app confirms,
 * processing so a newer app can say the bank still has it.
 */
export function staffBankChargeBody({ interpretation, method, revealBankLast4 = false, settled }) {
  const card = legacyPreviewCard(method, { revealBankLast4 });
  if (interpretation === "pending") {
    return {
      ok: true,
      charged: true,
      processing: true,
      pending: true,
      status: "processing",
      message: BANK_PROCESSING_OWNER_MESSAGE,
      card,
    };
  }
  if (interpretation === "paid") {
    return {
      ok: true,
      charged: true,
      processing: false,
      pending: false,
      status: "succeeded",
      amountCents: settled?.amountCents ?? null,
      card,
    };
  }
  return {
    ok: false,
    charged: false,
    processing: false,
    pending: false,
    balanceRecorded: true,
    status: "failed",
    ledgerId: settled?.ledgerId ?? null,
    balanceCents: settled?.balanceCents ?? null,
    amountCents: settled?.amountCents ?? null,
    alreadyRecorded: settled?.alreadyRecorded === true,
    card,
  };
}

export function sortChargeMethods(methods) {
  const rank = (m) => (m.isDefault ? 0 : m.type === "card" ? 1 : 2);
  return [...(methods || [])].sort((a, b) => rank(a) - rank(b) || String(a.id).localeCompare(String(b.id)));
}

export function chargeMethodLabel(method, { revealBankLast4 = false } = {}) {
  if (!method) return "No payment method on file";
  const bank = method.type === "bank";
  if (bank) {
    const last4 = fourDigits(method.last4);
    if (revealBankLast4 && last4) return `Bank account •••• ${last4}`;
    return "Bank account on file";
  }
  const name = cardBrandTitle(method.brand);
  const last4 = fourDigits(method.last4);
  return last4 ? `${name} •••• ${last4}` : name;
}

/// What the app is allowed to see. Coaches do not receive a bank's last 4.
export function presentChargeMethod(method, { revealBankLast4 = false } = {}) {
  if (!method) return null;
  const bank = method.type === "bank";
  const reveal = bank ? revealBankLast4 === true : true;
  const last4 = reveal ? fourDigits(method.last4) : "";
  const shown = { ...method, type: bank ? "bank" : "card", last4, brand: bank ? "Bank account" : method.brand };
  return {
    id: method.id,
    type: shown.type,
    brand: bank ? "Bank account" : cardBrandTitle(method.brand),
    last4,
    isDefault: Boolean(method.isDefault),
    offSession: bank ? method.offSession === true : true,
    hasAddress: Boolean(method.hasAddress),
    label: chargeMethodLabel(shown, { revealBankLast4: reveal }),
  };
}

export function mandateIdOf(value) {
  if (typeof value === "string" && value) return value;
  if (value && typeof value === "object" && typeof value.id === "string" && value.id) return value.id;
  return null;
}

/// Active multi-use mandates are the ones Stripe will use off-session.
/// A single-use mandate was for one purchase and cannot be charged again.
export function mandateUsableOffSession(mandate) {
  if (!mandate || typeof mandate !== "object") return false;
  return mandate.status === "active" && mandate.type === "multi_use";
}

/// Mandate ids to retrieve, newest-list order preserved. SetupIntents and
/// PaymentIntents both carry the mandate created when the bank was saved.
export function offSessionMandateIds(intents, paymentMethodId) {
  const ids = [];
  for (const intent of intents || []) {
    if (!intent) continue;
    if (intent.status !== "succeeded" && intent.status !== "processing") continue;
    if (paymentMethodId) {
      const pm = typeof intent.payment_method === "string" ? intent.payment_method : intent.payment_method?.id;
      if (pm !== paymentMethodId) continue;
    }
    const id = mandateIdOf(intent.mandate);
    if (id && !ids.includes(id)) ids.push(id);
  }
  return ids;
}

/// Fields for an off-session bank debit. Card charges do not use this.
export function bankPaymentIntentFields(mandateId) {
  return {
    payment_method_types: ["us_bank_account"],
    off_session: true,
    confirm: true,
    mandate: mandateId,
  };
}

/**
 * processing → the bank has the debit and it is not a failure.
 * succeeded → paid.
 * requires_action → the saved mandate cannot be used; the client reconnects.
 * anything else (declined, canceled, missing) → failed.
 */
export function interpretBankIntentStatus(status) {
  if (status === "succeeded") return "paid";
  if (status === "processing") return "pending";
  if (status === "requires_action" || status === "requires_confirmation") return "reconnect";
  return "failed";
}

export function feeChargeOutcome(status) {
  const interpreted = interpretBankIntentStatus(status);
  if (interpreted === "pending") return "pending";
  if (interpreted === "paid") return "paid";
  return "failed";
}

/// A processing debit must be left alone. Canceling it can void the payment
/// or, once the bank has it, fail and get mistaken for a decline.
export function shouldCancelBankIntent(interpretation) {
  return interpretation === "failed" || interpretation === "reconnect";
}

export function staffFeeMetadata({
  clientId,
  kind,
  ledgerId,
  createdBy,
  paymentMethodId,
  amountCents,
  chargeId,
  bookingId,
}) {
  const amount = Number(amountCents);
  return {
    client_id: String(clientId || ""),
    fee_kind: String(kind || ""),
    staff_fee: "1",
    ledger_id: ledgerId ? String(ledgerId) : "",
    created_by: createdBy ? String(createdBy) : "",
    payment_method_id: paymentMethodId ? String(paymentMethodId) : "",
    ...(Number.isInteger(amount) && amount > 0 ? { amount_cents: String(amount) } : {}),
    ...(isUuid(chargeId) ? { charge_id: String(chargeId) } : {}),
    ...(isUuid(bookingId) ? { booking_id: String(bookingId) } : {}),
  };
}

export function isStaffFeeMetadata(meta) {
  if (!meta || typeof meta !== "object") return false;
  if (String(meta.staff_fee || "") !== "1") return false;
  if (!STAFF_FEE_CENTS[String(meta.fee_kind || "")]) return false;
  return isUuid(meta.client_id);
}

export function staffFeeLedgerId(meta) {
  const id = String(meta?.ledger_id || "").trim();
  return isUuid(id) ? id : null;
}

export function staffFeeChargeId(meta) {
  const id = String(meta?.charge_id || "").trim();
  return isUuid(id) ? id : null;
}

export function paymentMethodIdOf(pi) {
  const fromMeta = String(pi?.metadata?.payment_method_id || "").trim();
  if (fromMeta) return fromMeta.slice(0, 255);
  const pm = pi?.payment_method;
  if (typeof pm === "string" && pm.trim()) return pm.trim().slice(0, 255);
  if (pm && typeof pm === "object" && typeof pm.id === "string" && pm.id) return pm.id.slice(0, 255);
  return null;
}

/// Null when this PaymentIntent is not a staff fee. `{ error }` when it
/// claims to be one but the amount or the client id cannot be trusted.
export function staffFeeSpec(pi) {
  const meta = pi?.metadata || {};
  if (String(meta.staff_fee || "") !== "1") return null;
  if (!isStaffFeeMetadata(meta)) return { error: "fee" };
  const kind = String(meta.fee_kind);
  const recorded = Number(meta.amount_cents);
  const expected = Number.isInteger(recorded) && recorded > 0 ? recorded : STAFF_FEE_CENTS[kind];
  if (Number(pi.amount) !== expected) return { error: "amount" };
  const paymentIntentId = String(pi.id || "").trim();
  if (!paymentIntentId) return { error: "intent" };
  return {
    paymentIntentId,
    clientId: String(meta.client_id),
    kind,
    amountCents: expected,
    paymentMethodId: paymentMethodIdOf(pi),
    ledgerId: staffFeeLedgerId(meta),
    chargeId: staffFeeChargeId(meta),
    createdBy: isUuid(meta.created_by) ? String(meta.created_by) : null,
  };
}

export function staffFeeEventAction(eventType) {
  if (eventType === "payment_intent.processing") return "pending";
  if (eventType === "payment_intent.succeeded") return "paid";
  if (eventType === "payment_intent.payment_failed") return "failed";
  if (eventType === "payment_intent.canceled") return "canceled";
  return "ignore";
}

/// A cancel only means the fee is still owed when a debit was already
/// pending. A cancel before that row exists is the reconnect path.
export function canceledFeeShouldOwe(existingStatus) {
  return existingStatus === "processing";
}

export function dollarsFromCents(cents) {
  return `$${(Number(cents) / 100).toFixed(2)}`;
}

export function staffFeeProcessingClientBody(kind, amountCents) {
  const label = STAFF_FEE_LABELS[kind] || "Fee";
  const cents = Number.isInteger(Number(amountCents)) && Number(amountCents) > 0
    ? Number(amountCents)
    : (STAFF_FEE_CENTS[kind] || 0);
  return `A ${dollarsFromCents(cents)} ${label.toLowerCase()} was sent to your bank account. ${BANK_PROCESSING_OWNER_MESSAGE}.`;
}

export function staffFeePaidClientBody(kind, amountCents) {
  const label = STAFF_FEE_LABELS[kind] || "Fee";
  const cents = Number.isInteger(Number(amountCents)) && Number(amountCents) > 0
    ? Number(amountCents)
    : (STAFF_FEE_CENTS[kind] || 0);
  return `A ${dollarsFromCents(cents)} ${label.toLowerCase()} was charged to your bank account.`;
}

export function outstandingBalanceBody(balanceCents) {
  const owed = Math.abs(Number(balanceCents) || 0);
  return `You have an outstanding balance of ${dollarsFromCents(owed)}. Please pay your balance to book sessions.`;
}

export function chargeTypeForKind(kind) {
  return kind === "late" ? "late" : "noshow";
}
