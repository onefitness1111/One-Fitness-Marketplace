// One purchase is one membership. Cancelling one does not cancel the others.
// When the primary is cancelled and another active membership remains, the
// newest of those becomes the primary.

export function membershipEntryKey(entry, index) {
  const id = String(entry?.entryId || "").trim();
  if (id) return id;
  const payment = entry?.paymentIntentId || entry?.cashReceiptKey || "";
  return `legacy:${entry?.planId || ""}:${entry?.startDate || ""}:${payment}:${index}`;
}

function activeEntries(plans) {
  return (plans || []).filter((entry) => entry && entry.status === "active" && entry.planId);
}

/**
 * Cancel the membership whose key is [entryId]. [cancelsAt] keeps it usable
 * until that date (a paid period). Otherwise it ends now.
 * Returns null when no entry has that key.
 */
export function cancelOneMembership(plans, entryId, { cancelsAt } = {}) {
  const list = Array.isArray(plans) ? plans : [];
  const index = list.findIndex((entry, i) => membershipEntryKey(entry, i) === entryId);
  if (index < 0) return null;
  const removed = list[index];
  const scheduled = typeof cancelsAt === "string" && cancelsAt.length > 0;
  let next = list.map((entry, i) => {
    if (i !== index) return entry;
    if (scheduled) return { ...entry, cancelsAt, primary: false };
    const copy = { ...entry, status: "cancelled", primary: false };
    return copy;
  });
  const before = activeEntries(list);
  const marked = before.find((entry) => entry.primary === true);
  const oldest = [...before].sort((a, b) => String(a.startDate || "").localeCompare(String(b.startDate || "")))[0];
  const wasPrimary = removed === marked || (!marked && removed === oldest);
  const remaining = next.filter((entry) => entry && entry.status === "active" && entry.planId && !entry.cancelsAt);
  if (wasPrimary && !remaining.some((entry) => entry.primary === true) && remaining.length > 0) {
    const chosen = [...remaining].sort((a, b) => String(b.startDate || "").localeCompare(String(a.startDate || "")))[0];
    next = next.map((entry) => (entry === chosen ? { ...entry, primary: true } : entry));
  }
  const promoted = next.find((entry) => entry && entry.status === "active" && entry.primary) || null;
  return {
    plans: next,
    removed,
    promotedPlanId: promoted?.planId ?? null,
    cleared: remaining.length === 0,
  };
}
