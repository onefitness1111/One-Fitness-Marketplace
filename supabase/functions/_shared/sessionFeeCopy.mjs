// Sentences for a session fee after the charge is tried.
// Charged, still with the bank, or added to the balance.
// No payment-method digits, and no words about how the text was produced.

export const SESSION_FEE_NAMES = {
  late: "late cancellation fee",
  close: "short-notice fee",
  noshow: "no-show fee",
};

export const BALANCE_BANK_PENDING_MESSAGE =
  "Bank payment processing, usually 3 to 5 business days";

export function dollarsFromCents(cents) {
  return `$${(Number(cents) / 100).toFixed(2)}`;
}

export function sessionFeeName(kind) {
  return SESSION_FEE_NAMES[kind] || "fee";
}

/// What the client is told. The coach sentence is written in the database
/// so the first name stays there.
export function sessionFeeClientMessage({ kind, cents, outcome }) {
  const name = sessionFeeName(kind);
  const amount = dollarsFromCents(cents);
  const back = kind === "noshow" ? "" : " Your session is back on your plan.";
  if (outcome === "processing") {
    return `A ${amount} ${name} was sent to your bank. ${BALANCE_BANK_PENDING_MESSAGE}.${back}`;
  }
  if (outcome === "balance") {
    return `A ${amount} ${name} was added to your balance because the charge didn't go through.${back}`;
  }
  if (outcome === "charged") {
    return `A ${amount} ${name} was charged.${back}`;
  }
  return "";
}

export function sessionFeeDisposition({ charged, processing, balanceRecorded }) {
  if (processing) return "processing";
  if (charged && !balanceRecorded) return "charged";
  if (balanceRecorded) return "balance";
  return "none";
}
