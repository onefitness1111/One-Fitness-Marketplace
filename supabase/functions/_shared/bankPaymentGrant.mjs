// Bank (ACH) payments stay in Stripe "processing" for days. A plan bought
// that way is granted immediately and linked to its PaymentIntent. Success
// later must not grant again or rewrite the enrollment (an owner may have
// edited the remaining-session count). Failure removes only what this
// payment added.

import { EMAIL_SIGNOFF } from "./businessName.mjs";

export function idOf(value) {
  if (typeof value === "string" && value) return value;
  if (value && typeof value === "object" && typeof value.id === "string") return value.id;
  return null;
}

/// True when the PaymentIntent or its expanded charge/payment method is a
/// US bank debit. An unexpanded id is not enough to decide.
export function usBankAccountFromIntent(pi) {
  if (!pi || typeof pi !== "object") return false;
  const charge = pi.latest_charge;
  if (charge && typeof charge === "object") {
    const type = charge.payment_method_details?.type;
    if (type) return type === "us_bank_account";
  }
  const method = pi.payment_method;
  if (method && typeof method === "object" && method.type) return method.type === "us_bank_account";
  return false;
}

export function bankProcessingSentence(kind) {
  const what = kind === "membership" ? "membership" : "package";
  return `Bank payment processing, your ${what} is active`;
}

export function bankProcessingNotice({ clientName, planName, kind }) {
  const sentence = bankProcessingSentence(kind);
  const who = String(clientName || "").trim() || "there";
  const plan = String(planName || "").trim();
  const detail = plan ? `${sentence}. ${plan} is on your account.` : `${sentence}.`;
  return {
    subject: "Bank payment processing",
    title: "Bank payment processing",
    body: sentence,
    text:
      `Hi ${who},\n\n${detail} The bank has not finished this payment yet. ` +
      `You can use it while the bank processes it. Another email arrives when the bank accepts it.\n\n${EMAIL_SIGNOFF}`,
  };
}

export function bankFailedNotice({ clientName, planName }) {
  const who = String(clientName || "").trim() || "there";
  const plan = String(planName || "").trim() || "That plan";
  const sentence = `Your bank payment didn't go through. ${plan} has been removed.`;
  return {
    subject: "Bank payment didn't go through",
    title: "Bank payment didn't go through",
    body: sentence,
    text: `Hi ${who},\n\n${sentence} Any other plan on your account is unchanged.\n\n${EMAIL_SIGNOFF}`,
  };
}

export function duplicateProcessingMessage(planName) {
  const name = String(planName || "").trim() || "this plan";
  return `A bank payment for ${name} is still processing. This plan can't be bought again until that payment finishes.`;
}

/// The open bank payment for this client and plan, if one is in the list.
export function processingPlanPayment(intents, { planId, profileId }) {
  for (const pi of intents || []) {
    if (!pi || pi.status !== "processing") continue;
    const meta = pi.metadata || {};
    if (String(meta.plan_id || "") === String(planId) && String(meta.profile_id || "") === String(profileId)) {
      return pi;
    }
  }
  return null;
}

export function slotCountsAsBankPaid(plans, slotPlanId) {
  if (!slotPlanId) return false;
  return (plans || []).some((entry) =>
    entry &&
    entry.planId === slotPlanId &&
    entry.status === "active" &&
    entry.bankPaymentStatus === "processing" &&
    entry.paymentIntentId
  );
}

function activeFor(plans, planId) {
  return (plans || []).find((entry) => entry && entry.planId === planId && entry.status === "active") || null;
}

function freshEnrollment(spec) {
  const row = {
    planId: spec.planId,
    status: "active",
    startDate: spec.today,
  };
  if (spec.termMonths != null) row.termMonths = spec.termMonths;
  if (spec.subscriptionId) row.subscriptionId = spec.subscriptionId;
  if (spec.priceFields && typeof spec.priceFields === "object") Object.assign(row, spec.priceFields);
  if (spec.endsAt) row.endsAt = spec.endsAt;
  if (spec.paymentIntentId) row.paymentIntentId = spec.paymentIntentId;
  if (spec.bankProcessing) row.bankPaymentStatus = "processing";
  return row;
}

/**
 * First grant for this payment, or a no-op when this PaymentIntent already
 * owns the active enrollment. Success after a processing grant only clears
 * the processing flag. It does not rebuild the enrollment, so a remaining
 * session count edited by hand stays as it was.
 */
export function composePlanGrant(client, spec) {
  const row = client || {};
  const plans = Array.isArray(row.plans) ? row.plans : [];
  const owned = plans.find((entry) =>
    entry &&
    entry.planId === spec.planId &&
    entry.status === "active" &&
    spec.paymentIntentId &&
    entry.paymentIntentId === spec.paymentIntentId
  );
  if (owned) {
    if (spec.bankProcessing || owned.bankPaymentStatus !== "processing") {
      return { alreadyGranted: true, patch: null, snapshot: null };
    }
    const next = plans.map((entry) => {
      if (entry !== owned) return entry;
      const copy = { ...entry };
      delete copy.bankPaymentStatus;
      return copy;
    });
    return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
  }

  // This payment was already granted. The enrollment may have lost its
  // payment id when an older app version saved the plan. Keep every field
  // on it, including a session count edited by hand.
  const grantStatus = spec.existingGrantStatus || null;
  const current = activeFor(plans, spec.planId);
  if (grantStatus === "succeeded" && spec.bankProcessing) {
    return { alreadyGranted: true, patch: null, snapshot: null };
  }
  if ((grantStatus === "processing" || grantStatus === "succeeded") && !spec.bankProcessing && current) {
    const marker = current.paymentIntentId || null;
    if (marker && marker !== spec.paymentIntentId) {
      return { alreadyGranted: true, patch: null, snapshot: null };
    }
    const next = plans.map((entry) => {
      if (entry !== current) return entry;
      const copy = { ...entry };
      if (spec.paymentIntentId) copy.paymentIntentId = spec.paymentIntentId;
      delete copy.bankPaymentStatus;
      return copy;
    });
    return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
  }

  const replaced = activeFor(plans, spec.planId);
  const nextPlans = [
    ...plans.filter((entry) => entry?.planId !== spec.planId),
    freshEnrollment(spec),
  ];
  const takesSlot = spec.takesSlot === true;
  const slotChanged = takesSlot && row.membership_plan_id !== spec.planId;
  const patch = {
    plans: nextPlans,
    stripe_customer_id: spec.customerId ?? null,
  };
  if (takesSlot) patch.membership_plan_id = spec.planId;
  if (takesSlot && spec.isMembership && spec.subscriptionId) patch.stripe_subscription_id = spec.subscriptionId;
  if (takesSlot && spec.isMembership) patch.membership_cancels_at = null;
  if (spec.billingAnchorDay && takesSlot && spec.isMembership) patch.billing_anchor_day = spec.billingAnchorDay;
  return {
    alreadyGranted: false,
    patch,
    snapshot: {
      tookSlot: slotChanged,
      previousMembershipPlanId: row.membership_plan_id ?? null,
      previousStripeSubscriptionId: row.stripe_subscription_id ?? null,
      previousMembershipCancelsAt: row.membership_cancels_at ?? null,
      previousBillingAnchorDay: row.billing_anchor_day ?? null,
      replacedEnrollment: replaced,
    },
  };
}

/**
 * Undo one processing grant. A later payment that owns the enrollment is
 * left alone. Bookings are not part of the patch. A second call is a no-op
 * once the enrollment no longer belongs to this payment.
 */
export function revokePlanGrant(client, grant) {
  const status = grant?.status;
  if (status === "succeeded") return { noop: true, reason: "succeeded" };
  if (status === "revoked") return { noop: true, reason: "revoked" };
  if (!grant || status !== "processing") return { noop: true, reason: "not-open" };

  const planId = grant.plan_id ?? grant.planId;
  const paymentIntentId = grant.payment_intent_id ?? grant.paymentIntentId;
  const snap = grant.snapshot || {};
  const plans = Array.isArray(client?.plans) ? client.plans : [];
  const current = activeFor(plans, planId);
  if (!current) return { noop: true, reason: "missing" };

  const marker = current.paymentIntentId || null;
  if (marker && marker !== paymentIntentId) return { noop: true, reason: "superseded" };
  // The phone rewrote the entry and dropped the payment id. Don't guess
  // when this payment had replaced a plan the client already held.
  if (!marker && snap.replacedEnrollment) return { noop: true, reason: "unmarked" };

  const nextPlans = snap.replacedEnrollment
    ? plans.map((entry) => (entry === current ? snap.replacedEnrollment : entry))
    : plans.filter((entry) => entry !== current);
  const patch = { plans: nextPlans };
  if (snap.tookSlot && client?.membership_plan_id === planId) {
    patch.membership_plan_id = snap.previousMembershipPlanId ?? null;
    patch.stripe_subscription_id = snap.previousStripeSubscriptionId ?? null;
    patch.membership_cancels_at = snap.previousMembershipCancelsAt ?? null;
    patch.billing_anchor_day = snap.previousBillingAnchorDay ?? null;
  }
  return { noop: false, patch };
}
