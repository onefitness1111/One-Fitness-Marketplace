// A payment toward an existing balance. The amount credited is the balance
// that was owed, never a processing fee added on top of that balance.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value) {
  return UUID.test(String(value || "").trim());
}

export function isBalancePayment(meta) {
  if (!meta || typeof meta !== "object") return false;
  const id = meta.profile_id || meta.client_id;
  if (!isUuid(id)) return false;
  if (String(meta.kind || "") === "balance_payment") return true;
  return String(meta.purpose || "") === "balance";
}

export function balancePayerId(meta) {
  const id = String(meta?.profile_id || meta?.client_id || "").trim();
  return isUuid(id) ? id : null;
}

function positiveInt(value) {
  const n = Number(value);
  if (!Number.isInteger(n) || n <= 0) return null;
  return n;
}

/// Cents to add to the balance when a payment succeeds.
/// The saved balance amount wins over a larger PaymentIntent amount, so a
/// processing fee on the charge is not credited. Never more than was paid.
export function balanceCreditCents({ metadata, paidCents, intendedCents }) {
  const paid = positiveInt(paidCents);
  const fromMeta = positiveInt(metadata?.balance_cents);
  const intended = fromMeta ?? positiveInt(intendedCents);
  if (intended == null) return paid ?? 0;
  if (paid == null) return intended;
  return Math.min(intended, paid);
}
