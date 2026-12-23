// Paid membership billing periods, evaluated in America/Los_Angeles.
//
// Same rules as lib/core/utils/membership_billing_period.dart. A successful
// Stripe renewal covering Dec 21–Jan 20 is one period. January 1 does not
// start a new one. Failed, voided, and frozen renewals do not open a period.

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;
const ISO_MONTH = /^\d{4}-\d{2}$/;

function pacificDate(date) {
  const fmt = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  });
  const parts = Object.fromEntries(fmt.formatToParts(date).map((p) => [p.type, p.value]));
  return `${parts.year}-${parts.month}-${parts.day}`;
}

export function clampBillingAnchor(day) {
  const n = Math.trunc(Number(day));
  if (!Number.isFinite(n) || n < 1) return null;
  return Math.min(28, n);
}

export function pacificDayFromUnix(seconds) {
  const n = Number(seconds);
  if (!Number.isFinite(n) || n <= 0) return null;
  return pacificDate(new Date(n * 1000));
}

export function addCalendarMonths(isoDay, months, dayOfMonth) {
  const [year, month] = String(isoDay).split("-").map(Number);
  const index = year * 12 + (month - 1) + months;
  const nextYear = Math.floor(index / 12);
  const nextMonth = (index % 12) + 1;
  const last = new Date(Date.UTC(nextYear, nextMonth, 0)).getUTCDate();
  const day = Math.min(dayOfMonth, last);
  return `${nextYear}-${String(nextMonth).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

function dayBefore(isoDay) {
  const [y, m, d] = String(isoDay).split("-").map(Number);
  const prev = new Date(Date.UTC(y, m - 1, d - 1));
  return `${prev.getUTCFullYear()}-${String(prev.getUTCMonth() + 1).padStart(2, "0")}-${String(prev.getUTCDate()).padStart(2, "0")}`;
}

/// The anchor-day window that contains [today].
export function fallbackPeriodForDay(today, { anchorDay = null, startDate = null } = {}) {
  let day = clampBillingAnchor(anchorDay);
  if (day == null && startDate && String(startDate).length >= 10) {
    day = clampBillingAnchor(String(startDate).slice(8, 10));
  }
  if (day == null) {
    const start = `${String(today).slice(0, 7)}-01`;
    return { start, end: addCalendarMonths(start, 1, 1), openEnded: false, source: "fallback", key: start };
  }
  const todayDay = Number(String(today).slice(8, 10));
  let start;
  let end;
  if (todayDay >= day) {
    start = addCalendarMonths(today, 0, day);
    end = addCalendarMonths(today, 1, day);
  } else {
    start = addCalendarMonths(today, -1, day);
    end = addCalendarMonths(today, 0, day);
  }
  return { start, end, openEnded: false, source: "fallback", key: start };
}

function storedPeriod(enrollment) {
  const start = enrollment?.billingPeriodStart || "";
  const end = enrollment?.billingPeriodEnd || "";
  return ISO_DAY.test(start) && ISO_DAY.test(end);
}

/// Current counting window for one membership.
///
/// A stored paid Stripe period wins. If today is on or after its end, the
/// window stays open until a successful renewal writes the next period.
/// With nothing stored, the window is estimated from the billing anchor.
/// An unpaid renewal does not advance that estimate onto the next anchor
/// day or calendar month.
export function resolveMembershipPeriod({ today, enrollment = null, anchorDay = null, unpaid = false } = {}) {
  if (storedPeriod(enrollment)) {
    const start = enrollment.billingPeriodStart;
    const end = enrollment.billingPeriodEnd;
    const openEnded = String(today) >= end;
    return { start, end, openEnded, source: "stripe", key: start };
  }
  const current = fallbackPeriodForDay(today, { anchorDay, startDate: enrollment?.startDate || null });
  if (!unpaid) return current;
  const previous = fallbackPeriodForDay(dayBefore(current.start), {
    anchorDay,
    startDate: enrollment?.startDate || current.start,
  });
  return { start: previous.start, end: previous.end, openEnded: true, source: "fallback", key: previous.start };
}

export function periodContains(period, date) {
  if (!period || !date) return false;
  if (String(date) < period.start) return false;
  if (period.openEnded) return true;
  return String(date) < period.end;
}

/// True when a YYYY-MM or YYYY-MM-DD stamp belongs to this period.
///
/// A new stamp is the period start. An older YYYY-MM stamp matches when
/// the period started in that month, so a December override stays in
/// force on January 1 of a Dec 21 period. Today's calendar month is not
/// enough on its own.
export function periodStampApplies(stamp, { periodKey, today, periodStart = null } = {}) {
  if (!stamp) return false;
  if (stamp === periodKey) return true;
  if (!ISO_MONTH.test(stamp)) return false;
  if (periodKey === stamp || String(periodKey).startsWith(`${stamp}-`)) return true;
  const start = periodStart || periodKey;
  return String(start || "").startsWith(stamp);
}

export function overrideStampApplies(stamp, { membership, periodKey, today, periodStart = null } = {}) {
  if (stamp == null || stamp === "") return true;
  if (!membership) {
    return stamp === periodKey || stamp === String(today || "").slice(0, 7)
      || periodStampApplies(stamp, { periodKey, today, periodStart });
  }
  if (stamp === periodKey) return true;
  return periodStampApplies(stamp, { periodKey, today, periodStart });
}

export function previousMembershipPeriod(current, { anchorDay = null, startDate = null } = {}) {
  const before = dayBefore(current.start);
  const anchor = anchorDay ?? Number(String(current.start).slice(8, 10));
  return fallbackPeriodForDay(before, { anchorDay: anchor, startDate: startDate || current.start });
}

/// Stripe invoice period, preferring the subscription line.
export function periodFromInvoice(invoice) {
  const lines = invoice?.lines?.data;
  const line = Array.isArray(lines)
    ? (lines.find((row) => row?.type === "subscription" && row?.period?.start && row?.period?.end)
      || lines.find((row) => row?.period?.start && row?.period?.end && row?.proration !== true)
      || lines.find((row) => row?.period?.start && row?.period?.end))
    : null;
  const startUnix = line?.period?.start ?? invoice?.period_start;
  const endUnix = line?.period?.end ?? invoice?.period_end;
  const start = pacificDayFromUnix(startUnix);
  const end = pacificDayFromUnix(endUnix);
  if (!start || !end) return null;
  return { start, end };
}

export function renewalMayOpenPeriod({ invoiceStatus, paid, frozen, voided } = {}) {
  if (frozen || voided || !paid) return false;
  const status = String(invoiceStatus || "").toLowerCase();
  if (status === "void" || status === "uncollectible" || status === "open" || status === "draft") return false;
  return status === "" || status === "paid";
}

/// Write a successful paid period onto one enrollment. Same invoice or the
/// same start and end is a no-op. Overrides, held sessions, and package
/// fields are left alone.
export function applyPaidBillingPeriod(enrollment, { periodStart, periodEnd, invoiceId = null } = {}) {
  if (!enrollment || !ISO_DAY.test(periodStart || "") || !ISO_DAY.test(periodEnd || "")) {
    return { enrollment, changed: false };
  }
  if (invoiceId && enrollment.billingPeriodInvoiceId === invoiceId) {
    return { enrollment, changed: false };
  }
  if (enrollment.billingPeriodStart === periodStart && enrollment.billingPeriodEnd === periodEnd) {
    return { enrollment, changed: false };
  }
  const next = {
    ...enrollment,
    billingPeriodStart: periodStart,
    billingPeriodEnd: periodEnd,
  };
  if (invoiceId) next.billingPeriodInvoiceId = invoiceId;
  return { enrollment: next, changed: true };
}

/// Pick the enrollment a subscription renews. Additional memberships keep
/// their own subscription id; the slot is the fallback.
export function enrollmentForSubscription(plans, subscriptionId, slotPlanId) {
  const list = Array.isArray(plans) ? plans : [];
  const bySub = list.find((entry) => entry?.subscriptionId === subscriptionId && entry?.status === "active");
  if (bySub) return bySub;
  return list.find((entry) => entry?.planId === slotPlanId && entry?.status === "active") || null;
}

export function applyPaidPeriodToPlans(plans, {
  subscriptionId,
  slotPlanId,
  periodStart,
  periodEnd,
  invoiceId,
  frozen = false,
  paid = true,
  voided = false,
  invoiceStatus = "paid",
} = {}) {
  if (!renewalMayOpenPeriod({ invoiceStatus, paid, frozen, voided })) {
    return { plans: plans || [], changed: false, reason: "renewal-not-eligible" };
  }
  const target = enrollmentForSubscription(plans, subscriptionId, slotPlanId);
  if (!target) return { plans: plans || [], changed: false, reason: "no-enrollment" };
  let changed = false;
  const next = (plans || []).map((entry) => {
    if (entry !== target) return entry;
    const applied = applyPaidBillingPeriod(entry, { periodStart, periodEnd, invoiceId });
    if (applied.changed) changed = true;
    return applied.enrollment;
  });
  return { plans: next, changed, reason: changed ? "applied" : "already-applied" };
}

/// Backfill a missing stored period from the anchor. Does not change
/// overrides, rollover counts, held sessions, or package entries.
export function backfillEnrollmentPeriod(enrollment, { today, anchorDay, kind } = {}) {
  if (!enrollment || enrollment.status !== "active") return { enrollment, changed: false };
  if (kind && kind !== "membership") return { enrollment, changed: false };
  if (storedPeriod(enrollment)) return { enrollment, changed: false };
  const period = fallbackPeriodForDay(today, { anchorDay, startDate: enrollment.startDate });
  return {
    enrollment: {
      ...enrollment,
      billingPeriodStart: period.start,
      billingPeriodEnd: period.end,
    },
    changed: true,
  };
}
