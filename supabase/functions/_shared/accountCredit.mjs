// A positive clients.balance_cents is credit. It can reduce the next
// renewal or an in-app purchase. It is not applied to a $0 invoice, a
// paused membership, or a freeze.

export function renewalCreditAllowed({
  billingReason,
  amountDue,
  status,
  paused,
  frozen,
  balanceCents,
}) {
  if (billingReason !== "subscription_cycle") return false;
  if (status !== "draft") return false;
  if (!(Number(amountDue) > 0)) return false;
  if (paused) return false;
  if (frozen) return false;
  if (!(Number(balanceCents) > 0)) return false;
  return true;
}

export function renewalCreditCents(balanceCents, amountDue) {
  const balance = Math.max(0, Math.round(Number(balanceCents) || 0));
  const due = Math.max(0, Math.round(Number(amountDue) || 0));
  return Math.min(balance, due);
}

/// Credit against the price of a package or a single session.
/// A processing fee is left on the charge. A PaymentIntent cannot be $0,
/// so when the credit would wipe the charge out, 50 cents remains and the
/// rest of the credit stays on the account.
export function purchaseCredit({ balanceCents, goodsCents, feeCents = 0 }) {
  const goods = Math.max(0, Math.round(Number(goodsCents) || 0));
  const fees = Math.max(0, Math.round(Number(feeCents) || 0));
  const credit = Math.max(0, Math.round(Number(balanceCents) || 0));
  const total = goods + fees;
  if (credit <= 0 || goods <= 0 || total <= 0) {
    return { creditCents: 0, chargeCents: total };
  }
  let applied = Math.min(credit, goods);
  let charge = total - applied;
  if (charge === 0 || (charge > 0 && charge < 50)) {
    if (total >= 50) {
      applied = total - 50;
      charge = 50;
    } else {
      applied = 0;
      charge = total;
    }
  }
  return { creditCents: applied, chargeCents: charge };
}
