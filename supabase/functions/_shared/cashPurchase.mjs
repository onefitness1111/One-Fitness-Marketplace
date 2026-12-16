// Desk cash for a plan or a single session.
//
// Cash is not a Stripe charge. The amount is what was handed over. A
// membership bought this way is not put on a card subscription, so nothing
// is charged automatically when the period ends. That date comes due, and
// staff record cash again or the client pays in the app (which starts a
// normal card or bank membership from then on).

import { discountCents, membershipFirstCharge } from "./billingAnchor.mjs";
import { pacificCalendar } from "./membershipRollover.mjs";
import { nextPlanEnrollments } from "./membershipRollover.mjs";
import { customPriceMetadata, customPriceFields } from "./membershipPrice.mjs";
import { addPurchaseBesideProcessing } from "./bankPaymentGrant.mjs";

export function validIdempotencyKey(key) {
  return typeof key === "string" && /^[A-Za-z0-9_-]{8,80}$/.test(key);
}

/// Plan price after a coupon. A 100% coupon is zero, which is a comp, not cash.
export function cashDefaultCents(baseCents, coupon) {
  const base = Math.max(0, Math.round(Number(baseCents) || 0));
  if (!coupon || base <= 0) return base;
  return Math.max(0, base - discountCents(base, coupon));
}

/**
 * Null when [amountCents] may be recorded. Coaches must use [expectedCents]
 * (the plan or session price after a coupon). The owner may type a different
 * amount, because they are the ones who can change a price.
 */
export function cashAmountRefusal({ role, expectedCents, amountCents }) {
  if (role !== "owner" && role !== "coach") {
    return "Only a coach or the owner can record cash.";
  }
  const amount = Math.round(Number(amountCents));
  if (!Number.isFinite(amount) || amount <= 0) {
    return "Enter the cash amount. Nothing collected is given free, not recorded as cash.";
  }
  const expected = Math.round(Number(expectedCents));
  if (role !== "owner" && amount !== expected) {
    const dollars = (expected / 100).toFixed(2);
    return `Coaches record cash at the set price, $${dollars}.`;
  }
  return null;
}

export function cashReceiptAction(row) {
  if (!row) return "start";
  if (row.result) return "replay";
  if (row.granted) return "finish";
  return "busy";
}

/// A cash enrollment still in its paid period counts as paid, so another
/// membership bought the same day does not push it out of the slot.
export function enrollmentPaidInCash(entry, today) {
  if (!entry || entry.paymentMethod !== "cash" || entry.status === "ended") return false;
  if (entry.status && entry.status !== "active") return false;
  const due = String(entry.renewalDueOn || "").slice(0, 10);
  // A package paid in cash has no renewal date. It is not a paid membership
  // sitting in the slot, so a membership bought later can still take that slot.
  if (!due) return false;
  return due > String(today || "").slice(0, 10);
}

export function dayBefore(isoDate) {
  const [y, m, d] = String(isoDate).slice(0, 10).split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  dt.setUTCDate(dt.getUTCDate() - 1);
  const mm = String(dt.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(dt.getUTCDate()).padStart(2, "0");
  return `${dt.getUTCFullYear()}-${mm}-${dd}`;
}

function addCalendarMonth(isoDate) {
  const [y, m, d] = String(isoDate).slice(0, 10).split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1 + 1, d));
  const mm = String(dt.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(dt.getUTCDate()).padStart(2, "0");
  return `${dt.getUTCFullYear()}-${mm}-${dd}`;
}

/// Next date a cash membership comes due. Same billing day a card membership
/// would next charge. With no billing day, one calendar month out.
export function nextCashDueOn(now, anchorDay) {
  const quote = membershipFirstCharge(now, 100, anchorDay);
  if (quote?.nextChargeDate) return quote.nextChargeDate;
  return addCalendarMonth(pacificCalendar(now).date);
}

/// One more paid period. Paying early extends from the current due date, so
/// the days already paid are not lost. Paying once it is due starts from today.
export function extendCashDueOn(currentDue, now, anchorDay) {
  const today = pacificCalendar(now).date;
  const due = String(currentDue || "").slice(0, 10);
  const base = due && due > today ? due : today;
  return nextCashDueOn(new Date(`${base}T20:00:00Z`), anchorDay);
}

function paidThrough(dueOn, staffEndsAt) {
  const last = dayBefore(dueOn);
  const staff = staffEndsAt ? String(staffEndsAt).slice(0, 10) : "";
  if (staff && staff < last) return staff;
  return last;
}

/**
 * The plan list to store after cash is recorded.
 *
 * A membership that is already cash is extended: same start, same session
 * counts, next due date moved forward. Anything else is a new enrollment,
 * the same shape a paid purchase writes, with no Stripe subscription id.
 * [receiptKey] makes a retry a no-op.
 */
export function composeCashPlans({
  plans,
  membershipPlanId,
  sessionCountOverride,
  sessionCountOverrideMonth,
  planId,
  today,
  termMonths,
  staffEndsAt,
  isMembership,
  renewalDueOn,
  priceFields,
  receiptKey,
  packageSessions,
}) {
  const list = Array.isArray(plans) ? plans : [];
  const beside = addPurchaseBesideProcessing(list, {
    planId,
    key: `cash:${receiptKey}`,
    sessions: packageSessions ?? 0,
    today,
  });
  if (beside) {
    return {
      plans: beside.plans,
      clearLegacy: false,
      extended: false,
      alreadyApplied: beside.alreadyApplied,
      preserveExisting: true,
    };
  }
  const current = list.find((entry) => entry && entry.planId === planId && entry.status === "active") || null;
  if (list.some((entry) => entry && entry.cashReceiptKey === receiptKey)) {
    return { plans: list, clearLegacy: false, extended: true, alreadyApplied: true };
  }
  if (isMembership && current && current.paymentMethod === "cash") {
    const due = renewalDueOn;
    const next = list.map((entry) => {
      if (entry !== current) return entry;
      const copy = {
        ...entry,
        paymentMethod: "cash",
        renewalDueOn: due,
        cashReceiptKey: receiptKey,
        endsAt: paidThrough(due, null),
      };
      if (priceFields && typeof priceFields === "object") Object.assign(copy, priceFields);
      return copy;
    });
    return { plans: next, clearLegacy: false, extended: true, alreadyApplied: false };
  }
  const endsAt = isMembership ? paidThrough(renewalDueOn, staffEndsAt) : (staffEndsAt ? String(staffEndsAt).slice(0, 10) : null);
  const base = nextPlanEnrollments({
    plans: list,
    membershipPlanId,
    sessionCountOverride,
    sessionCountOverrideMonth,
    planId,
    today,
    termMonths,
    endsAt,
    keepSamePlan: true,
  });
  const written = base.plans.map((entry, index) => {
    if (index !== base.plans.length - 1) return entry;
    const row = {
      ...entry,
      paymentMethod: "cash",
      cashReceiptKey: receiptKey,
    };
    if (isMembership) row.renewalDueOn = renewalDueOn;
    if (priceFields && typeof priceFields === "object") Object.assign(row, priceFields);
    return row;
  });
  return { plans: written, clearLegacy: base.clearLegacy, extended: false, alreadyApplied: false };
}

/// Same sentences the card receipt already sends. Cash uses them too.
export function cashReceiptText({ amountCents, planName, membership, agreedCents }) {
  const amount = (Math.round(Number(amountCents) || 0) / 100).toFixed(2);
  const name = String(planName || "").trim() || "your plan";
  const agreed = agreedCents != null && Number.isFinite(Number(agreedCents))
    ? ` Your price is $${(Math.round(Number(agreedCents)) / 100).toFixed(2)}${membership ? " each month" : ""}.`
    : "";
  const tail = membership ? " Your membership is now active." : " Your package has been added to your account.";
  return `Your payment of $${amount} for ${name} was successful.${agreed}${tail}`;
}

export function agreedPriceFields(listPriceCents, overrideCents) {
  return customPriceFields(customPriceMetadata(listPriceCents, overrideCents) || {});
}

export { customPriceMetadata };
