// The price a client actually pays for a plan.
//
// A purchase can charge a different amount than the plan's list price. That
// amount is what should be stored and shown. When it was never stored (sales
// from before this was recorded), the Stripe subscription price is the
// record of what is billed. The list price is only the last resort.

export function customPriceMetadata(listPriceCents, overrideCents) {
  if (overrideCents == null || overrideCents === "") return null;
  const list = Math.round(Number(listPriceCents) || 0);
  const custom = Math.round(Number(overrideCents));
  if (!Number.isFinite(custom) || custom < 0 || custom === list) return null;
  return {
    custom_price_cents: String(custom),
    list_price_cents: String(list),
  };
}

export function customPriceFields(meta) {
  if (!meta || typeof meta !== "object") return {};
  const raw = meta.custom_price_cents;
  if (raw == null || String(raw).trim() === "") return {};
  const cents = Math.round(Number(raw));
  if (!Number.isFinite(cents) || cents < 0) return {};
  return { priceCents: cents, isCustomPrice: true };
}

/// Stored price on the client's plan entry, otherwise the plan's list price.
export function enrollmentChargeCents(enrollment, planPriceCents) {
  const stored = enrollment?.priceCents;
  if (stored != null && stored !== "" && Number.isFinite(Number(stored))) {
    const cents = Math.round(Number(stored));
    if (cents >= 0) return cents;
  }
  return Math.max(0, Math.round(Number(planPriceCents) || 0));
}

/**
 * Writes the price a subscription actually bills onto that client's plan
 * entry. A price that matches the list price clears any earlier override.
 * Returns a new array; the input is left as it was.
 */
export function applyCustomPriceToPlans(plans, { planId, subscriptionId, priceCents, listPriceCents }) {
  const list = Array.isArray(plans) ? plans.map((e) => (e && typeof e === "object" ? { ...e } : e)) : [];
  let idx = -1;
  if (subscriptionId) idx = list.findIndex((e) => e && e.subscriptionId === subscriptionId);
  if (idx < 0 && planId) idx = list.findIndex((e) => e && e.planId === planId && e.status === "active");
  if (idx < 0) return { plans: list, updated: false };
  const cents = Math.round(Number(priceCents));
  if (!Number.isFinite(cents) || cents < 0) return { plans: list, updated: false };
  const knownList = listPriceCents == null || listPriceCents === "" ? null : Math.round(Number(listPriceCents));
  const custom = knownList == null || !Number.isFinite(knownList) || cents !== knownList;
  const entry = { ...list[idx] };
  if (custom) {
    entry.priceCents = cents;
    entry.isCustomPrice = true;
  } else {
    delete entry.priceCents;
    delete entry.isCustomPrice;
  }
  list[idx] = entry;
  return { plans: list, updated: true };
}
