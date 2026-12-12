// Fee clock settings from platform_settings id 'global', data.scheduling.
// Each saved key stands on its own. A missing or unreadable key keeps the
// default: 12 hours and $15 for a late cancellation, 4 hours and $25 for a
// short-notice cancellation or a no-show.

export function savedInt(value) {
  if (value === undefined || value === null) return null;
  const text = String(value).trim();
  if (!/^[0-9]+$/.test(text)) return null;
  const n = Number(text);
  if (!Number.isInteger(n) || n < 0) return null;
  return n;
}

export function readFeeSettings(scheduling) {
  const saved = scheduling && typeof scheduling === "object" ? scheduling : {};
  const noshow = savedInt(saved.noShowFeeCents) ?? 2500;
  return {
    lateHours: savedInt(saved.lateCancellationHours) ?? 12,
    closeHours: savedInt(saved.noShowCancelHours) ?? 4,
    lateCents: savedInt(saved.lateCancellationFeeCents) ?? 1500,
    closeCents: noshow,
    noshowCents: noshow,
  };
}

export function feeAmounts(scheduling) {
  const read = readFeeSettings(scheduling);
  return { late: read.lateCents, close: read.closeCents, noshow: read.noshowCents };
}
