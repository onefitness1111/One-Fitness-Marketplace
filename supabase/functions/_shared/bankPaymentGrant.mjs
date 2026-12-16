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

function whole(value) {
  if (value == null || value === "") return null;
  const n = Number(value);
  return Number.isFinite(n) ? Math.trunc(n) : null;
}

/// Extra purchases stacked onto one plan entry while another payment for
/// that plan is still open. Each credit is one payment. The app keeps this
/// list when it saves the plan, so a failure can remove only that payment.
export function purchaseCredits(entry) {
  const raw = entry?.purchaseCredits;
  if (!Array.isArray(raw)) return [];
  const out = [];
  for (const credit of raw) {
    if (!credit || typeof credit.key !== "string" || !credit.key) continue;
    const sessions = whole(credit.sessions);
    if (sessions == null || sessions < 0) continue;
    const row = { key: credit.key, sessions };
    if (credit.processing === true) row.processing = true;
    out.push(row);
  }
  return out;
}

function allowanceOf(entry, planSessions) {
  const override = whole(entry?.maxSessionsOverride);
  if (override != null) return Math.max(0, override);
  const base = whole(planSessions);
  return base != null ? Math.max(0, base) : 0;
}

function creditsTotal(credits) {
  return credits.reduce((sum, credit) => sum + credit.sessions, 0);
}

function ownerWasProcessing(entry) {
  if (!entry) return false;
  if (entry.bankOwnerProcessing === true) return true;
  if (entry.bankOwnerProcessing === false) return false;
  return entry.bankPaymentStatus === "processing" && !!entry.paymentIntentId;
}

function applyBankFlag(entry) {
  const copy = { ...entry };
  const owner = copy.bankOwnerProcessing === true;
  const creditOpen = purchaseCredits(copy).some((credit) => credit.processing);
  if (owner || creditOpen) copy.bankPaymentStatus = "processing";
  else delete copy.bankPaymentStatus;
  if (copy.bankOwnerProcessing !== true && copy.bankOwnerProcessing !== false) {
    delete copy.bankOwnerProcessing;
  }
  return copy;
}

function clearOwnerProcessing(entry) {
  const copy = { ...entry };
  delete copy.bankOwnerProcessing;
  delete copy.bankPaymentStatus;
  if (purchaseCredits(copy).some((credit) => credit.processing)) {
    copy.bankOwnerProcessing = false;
    copy.bankPaymentStatus = "processing";
  }
  return copy;
}

/// Add one purchase onto an enrollment another payment already holds.
/// A repeat of the same key does not add the sessions again.
export function stackPurchase(entry, { key, sessions, processing, planSessions }) {
  const credits = purchaseCredits(entry);
  if (!key || credits.some((credit) => credit.key === key)) {
    return { entry, added: false };
  }
  const add = Math.max(0, whole(sessions) ?? 0);
  const nextCredit = { key, sessions: add };
  if (processing) nextCredit.processing = true;
  const ownerOpen = ownerWasProcessing(entry);
  const copy = { ...entry, purchaseCredits: [...credits, nextCredit] };
  if (add > 0) copy.maxSessionsOverride = allowanceOf(entry, planSessions ?? add) + add;
  if (ownerOpen) copy.bankOwnerProcessing = true;
  else if (processing) copy.bankOwnerProcessing = false;
  return { entry: applyBankFlag(copy), added: true };
}

function settleCredit(entry, key) {
  const credits = purchaseCredits(entry);
  const mine = credits.find((credit) => credit.key === key);
  if (!mine?.processing) return { entry, changed: false };
  const next = credits.map((credit) => (
    credit.key === key ? { key: credit.key, sessions: credit.sessions } : credit
  ));
  return { entry: applyBankFlag({ ...entry, purchaseCredits: next }), changed: true };
}

function subtractSessions(entry, { key, sessions, dropOwner }) {
  const credits = purchaseCredits(entry);
  const mine = key ? credits.find((credit) => credit.key === key) : null;
  const remove = mine ? mine.sessions : Math.max(0, whole(sessions) ?? 0);
  const nextCredits = key ? credits.filter((credit) => credit.key !== key) : credits;
  const currentAllowance = allowanceOf(entry, remove);
  let nextAllowance = Math.max(0, currentAllowance - remove);
  const floor = creditsTotal(nextCredits);
  if (nextAllowance < floor) nextAllowance = floor;
  const copy = { ...entry };
  if (nextCredits.length) copy.purchaseCredits = nextCredits;
  else delete copy.purchaseCredits;
  if (remove > 0 || whole(entry.maxSessionsOverride) != null) copy.maxSessionsOverride = nextAllowance;
  if (dropOwner) {
    copy.bankOwnerProcessing = false;
    if (copy.paymentIntentId === key) delete copy.paymentIntentId;
  }
  return applyBankFlag(copy);
}

function newEntryId() {
  return crypto.randomUUID();
}

function ownsPayment(entry, paymentIntentId) {
  if (!entry || !paymentIntentId) return false;
  if (entry.paymentIntentId === paymentIntentId) return true;
  return purchaseCredits(entry).some((credit) => credit.key === paymentIntentId);
}

/// A second purchase while a bank payment is still open. The open entry stays
/// as it is. This purchase is its own membership. Null when nothing is open,
/// so the caller writes a normal new entry.
export function addPurchaseBesideProcessing(plans, { planId, key, sessions, today }) {
  const list = Array.isArray(plans) ? plans : [];
  const open = list.find((entry) =>
    entry &&
    entry.planId === planId &&
    entry.status === "active" &&
    (entry.bankPaymentStatus === "processing" || entry.bankOwnerProcessing === true)
  );
  if (!open) return null;
  if (key && list.some((entry) => entry && ownsPayment(entry, key))) {
    return { plans: list, alreadyApplied: true };
  }
  if (key && String(key).startsWith("cash:") && list.some((entry) => entry && entry.cashReceiptKey === String(key).slice(5))) {
    return { plans: list, alreadyApplied: true };
  }
  const sessionsAdded = Math.max(0, whole(sessions) ?? 0);
  const fresh = {
    planId,
    status: "active",
    startDate: today || new Date().toISOString().slice(0, 10),
    entryId: newEntryId(),
  };
  if (sessionsAdded > 0) fresh.maxSessionsOverride = sessionsAdded;
  if (key && String(key).startsWith("cash:")) {
    fresh.paymentMethod = "cash";
    fresh.cashReceiptKey = String(key).slice(5);
  }
  return { plans: [...list, fresh], alreadyApplied: false };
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
  if (spec.bankProcessing) {
    row.bankPaymentStatus = "processing";
    row.bankOwnerProcessing = true;
  }
  return row;
}

/**
 * First grant for this payment, or a no-op when this PaymentIntent already
 * owns the active enrollment. Success after a processing grant only clears
 * the processing flag. It does not rebuild the enrollment, so a remaining
 * session count edited by hand stays as it was.
 */
/**
 * One purchase, one membership. A second purchase of the same plan is
 * appended. It does not add its sessions onto an entry that is already
 * there, and it does not replace that entry.
 *
 * Success after a processing grant only clears the processing flag on the
 * membership this payment already created. A hand-edited session count on
 * that membership stays as it was.
 */
export function composePlanGrant(client, spec) {
  const row = client || {};
  const plans = Array.isArray(row.plans) ? row.plans : [];
  const owned = plans.find((entry) => entry && entry.status === "active" && ownsPayment(entry, spec.paymentIntentId)) || null;
  if (owned && spec.paymentIntentId && owned.paymentIntentId === spec.paymentIntentId) {
    const processing = owned.bankPaymentStatus === "processing" || owned.bankOwnerProcessing === true;
    if (spec.bankProcessing || !processing) {
      return { alreadyGranted: true, patch: null, snapshot: null };
    }
    const next = plans.map((entry) => (entry === owned ? clearOwnerProcessing(entry) : entry));
    return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
  }
  if (owned && spec.paymentIntentId) {
    if (spec.bankProcessing) return { alreadyGranted: true, patch: null, snapshot: null };
    const settled = settleCredit(owned, spec.paymentIntentId);
    if (settled.changed) {
      const next = plans.map((entry) => (entry === owned ? settled.entry : entry));
      return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
    }
    return { alreadyGranted: true, patch: null, snapshot: null };
  }

  const grantStatus = spec.existingGrantStatus || null;
  if (grantStatus === "succeeded" && spec.bankProcessing) {
    return { alreadyGranted: true, patch: null, snapshot: null };
  }
  if ((grantStatus === "processing" || grantStatus === "succeeded") && !spec.bankProcessing) {
    const credited = plans.find((entry) => entry && purchaseCredits(entry).some((credit) => credit.key === spec.paymentIntentId));
    if (credited) {
      const settled = settleCredit(credited, spec.paymentIntentId);
      if (!settled.changed) return { alreadyGranted: true, patch: null, snapshot: null };
      const next = plans.map((entry) => (entry === credited ? settled.entry : entry));
      return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
    }
    const actives = plans.filter((entry) => entry && entry.planId === spec.planId && entry.status === "active");
    // An older app can save the plan and drop the payment id. When this
    // payment is the only membership of that plan, keep that membership
    // and its session count. When another membership is already there,
    // do not attach this payment to it.
    if (actives.length === 1 && !actives[0].paymentIntentId) {
      const next = plans.map((entry) => {
        if (entry !== actives[0]) return entry;
        const copy = clearOwnerProcessing(entry);
        if (spec.paymentIntentId) copy.paymentIntentId = spec.paymentIntentId;
        return copy;
      });
      return { alreadyGranted: true, patch: { plans: next }, snapshot: null };
    }
    if (actives.length >= 1) {
      return { alreadyGranted: true, patch: null, snapshot: null };
    }
  }

  const fresh = freshEnrollment(spec);
  fresh.entryId = newEntryId();
  const sessionsAdded = Math.max(0, whole(spec.sessionCount) ?? 0);
  if (sessionsAdded > 0) fresh.maxSessionsOverride = sessionsAdded;
  const hasActive = plans.some((entry) => entry && entry.status === "active");
  if (!hasActive) fresh.primary = true;
  const nextPlans = [...plans, fresh];
  const alreadyHeld = plans.some((entry) => entry && entry.planId === spec.planId && entry.status === "active");
  const takesSlot = spec.takesSlot === true && !alreadyHeld;
  const slotChanged = takesSlot && row.membership_plan_id !== spec.planId;
  const patch = { plans: nextPlans, stripe_customer_id: spec.customerId ?? null };
  if (takesSlot) patch.membership_plan_id = spec.planId;
  if (takesSlot && spec.isMembership && spec.subscriptionId) patch.stripe_subscription_id = spec.subscriptionId;
  if (takesSlot && spec.isMembership) patch.membership_cancels_at = null;
  if (spec.billingAnchorDay && takesSlot && spec.isMembership) patch.billing_anchor_day = spec.billingAnchorDay;
  return {
    alreadyGranted: false,
    patch,
    snapshot: {
      tookSlot: slotChanged,
      separate: true,
      stacked: false,
      replacedEnrollment: null,
      entryId: fresh.entryId,
      sessionsAdded,
      previousMembershipPlanId: row.membership_plan_id ?? null,
      previousStripeSubscriptionId: row.stripe_subscription_id ?? null,
      previousMembershipCancelsAt: row.membership_cancels_at ?? null,
      previousBillingAnchorDay: row.billing_anchor_day ?? null,
    },
  };
}

function promoteIfPrimaryRemoved(previous, next, removed) {
  const activeBefore = previous.filter((entry) => entry && entry.status === "active" && entry.planId);
  const marked = activeBefore.find((entry) => entry.primary === true);
  const implicit = marked || [...activeBefore].sort((a, b) => String(a.startDate || "").localeCompare(String(b.startDate || "")))[0];
  if (!implicit || implicit !== removed) return next;
  const remaining = next.filter((entry) => entry && entry.status === "active" && entry.planId);
  if (remaining.some((entry) => entry.primary === true) || remaining.length === 0) return next;
  const chosen = [...remaining].sort((a, b) => String(b.startDate || "").localeCompare(String(a.startDate || "")))[0];
  return next.map((entry) => (entry === chosen ? { ...entry, primary: true } : entry));
}

/**
 * Undo one processing grant. Only the membership this payment created is
 * removed. Another membership paid separately stays, including a second
 * purchase of the same plan. Bookings are not part of the patch.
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

  if (snap.stacked) {
    const host = plans.find((entry) => entry && purchaseCredits(entry).some((credit) => credit.key === paymentIntentId))
      || activeFor(plans, planId);
    if (!host) return { noop: true, reason: "missing" };
    const credits = purchaseCredits(host);
    const mine = credits.find((credit) => credit.key === paymentIntentId);
    const marker = host.paymentIntentId || null;
    if (!mine && marker && marker !== paymentIntentId) return { noop: true, reason: "superseded" };
    const next = subtractSessions(host, {
      key: paymentIntentId,
      sessions: mine ? mine.sessions : snap.sessionsAdded,
      dropOwner: false,
    });
    return { noop: false, patch: { plans: plans.map((entry) => (entry === host ? next : entry)) } };
  }

  const owned = plans.find((entry) => entry && entry.status === "active" && entry.paymentIntentId === paymentIntentId) || null;
  if (!owned) {
    const actives = plans.filter((entry) => entry && entry.planId === planId && entry.status === "active");
    if (actives.length !== 1) {
      if (actives.some((entry) => entry.paymentIntentId && entry.paymentIntentId !== paymentIntentId)) {
        return { noop: true, reason: "superseded" };
      }
      return { noop: true, reason: actives.length === 0 ? "missing" : "unmarked" };
    }
    const current = actives[0];
    const marker = current.paymentIntentId || null;
    if (marker && marker !== paymentIntentId) return { noop: true, reason: "superseded" };
    if (!marker && snap.replacedEnrollment) return { noop: true, reason: "unmarked" };
    if (purchaseCredits(current).length > 0) {
      const recorded = whole(snap.sessionsAdded);
      const ownerSessions = recorded != null
        ? recorded
        : Math.max(0, allowanceOf(current, 0) - creditsTotal(purchaseCredits(current)));
      const next = subtractSessions(current, {
        key: paymentIntentId,
        sessions: ownerSessions,
        dropOwner: true,
      });
      return { noop: false, patch: { plans: plans.map((entry) => (entry === current ? next : entry)) } };
    }
    const restored = snap.replacedEnrollment && !snap.separate
      ? plans.map((entry) => (entry === current ? snap.replacedEnrollment : entry))
      : promoteIfPrimaryRemoved(plans, plans.filter((entry) => entry !== current), current);
    const patch = { plans: restored };
    const still = restored.some((entry) => entry && entry.planId === planId && entry.status === "active");
    if (snap.tookSlot && client?.membership_plan_id === planId && !still) {
      patch.membership_plan_id = snap.previousMembershipPlanId ?? null;
      patch.stripe_subscription_id = snap.previousStripeSubscriptionId ?? null;
      patch.membership_cancels_at = snap.previousMembershipCancelsAt ?? null;
      patch.billing_anchor_day = snap.previousBillingAnchorDay ?? null;
    }
    return { noop: false, patch };
  }

  const restored = snap.replacedEnrollment && !snap.separate
    ? plans.map((entry) => (entry === owned ? snap.replacedEnrollment : entry))
    : promoteIfPrimaryRemoved(plans, plans.filter((entry) => entry !== owned), owned);
  const patch = { plans: restored };
  const still = restored.some((entry) => entry && entry.planId === planId && entry.status === "active");
  if (snap.tookSlot && client?.membership_plan_id === planId && !still) {
    patch.membership_plan_id = snap.previousMembershipPlanId ?? null;
    patch.stripe_subscription_id = snap.previousStripeSubscriptionId ?? null;
    patch.membership_cancels_at = snap.previousMembershipCancelsAt ?? null;
    patch.billing_anchor_day = snap.previousBillingAnchorDay ?? null;
  } else if (!still && client?.membership_plan_id === planId) {
    const next = restored.find((entry) => entry && entry.status === "active" && entry.primary)
      || restored.find((entry) => entry && entry.status === "active" && entry.planId);
    patch.membership_plan_id = next?.planId ?? null;
  }
  return { noop: false, patch };
}
