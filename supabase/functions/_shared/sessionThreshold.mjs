// Session thresholds and the 48-hour package end.
//
// Remaining sessions are the allowance minus sessions already checked in
// or marked no-show. Booking a session does not lower the count. An early
// or late cancel puts it back. A package counts sessions on or after the
// current enrollment's start, so buying it again starts a fresh count.
// A membership counts the current Pacific month (or the held-session
// window after a freeze).
//
// 2 left, and 0 left, are each sent once per plan per cycle. A package
// cycle is that enrollment's start date. A membership cycle is the
// Pacific month, which is when the count refills. Buying again, or a new
// month, starts a new cycle.
//
// A package at 0 stays visible for 48 hours, then ends. It is not deleted.
// A future session on that package moves the end to 48 hours after the
// last one. Raising the count above 0, or buying again, cancels the end.
// A membership is never ended at 0. A bank payment still processing is
// never ended. Nothing here talks to Stripe.

export const LOW_THRESHOLD = 2;
export const ZERO_THRESHOLD = 0;
export const PACKAGE_END_HOURS = 48;

const MONTHS = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

export function pacificParts(date) {
  const fmt = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  });
  const parts = Object.fromEntries(fmt.formatToParts(date).map((p) => [p.type, p.value]));
  return { year: Number(parts.year), month: Number(parts.month), day: Number(parts.day) };
}

export function pacificMonth(date) {
  const p = pacificParts(date);
  return `${p.year}-${String(p.month).padStart(2, "0")}`;
}

function clampAnchor(day) {
  const n = Math.trunc(Number(day));
  if (!Number.isFinite(n) || n < 1) return null;
  return Math.min(28, n);
}

function shiftMonth(year, month, delta) {
  const index = year * 12 + (month - 1) + delta;
  return { year: Math.floor(index / 12), month: (index % 12) + 1 };
}

export function prettyDate(year, month, day) {
  return `${MONTHS[month - 1]} ${day}, ${year}`;
}

/// The day the membership's sessions come back. A saved billing day is the
/// renewal day. With no billing day, the count comes back on the 1st.
export function nextRefill(now, anchorDay) {
  const today = pacificParts(now);
  const anchor = clampAnchor(anchorDay);
  let year = today.year;
  let month = today.month;
  let day;
  if (!anchor) {
    const next = shiftMonth(year, month, 1);
    year = next.year;
    month = next.month;
    day = 1;
  } else if (today.day < anchor) {
    day = anchor;
  } else {
    const next = shiftMonth(year, month, 1);
    year = next.year;
    month = next.month;
    day = anchor;
  }
  const iso = `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
  return { iso, label: prettyDate(year, month, day) };
}

export function sessionsPhrase(n) {
  const count = Math.max(0, Math.trunc(Number(n) || 0));
  return `${count} session${count === 1 ? "" : "s"}`;
}

/// Which thresholds to deliver, and which to mark done without a message.
/// Hitting 0 does not also send the "2 left" note.
export function thresholdPlan(remaining) {
  if (remaining == null || !Number.isFinite(Number(remaining))) return { send: [], silence: [] };
  const left = Math.trunc(Number(remaining));
  if (left > LOW_THRESHOLD) return { send: [], silence: [] };
  if (left <= ZERO_THRESHOLD) return { send: [ZERO_THRESHOLD], silence: [LOW_THRESHOLD] };
  return { send: [LOW_THRESHOLD], silence: [] };
}

export function cycleKey({ kind, enrollmentStart, month }) {
  if (kind === "membership") return `m:${String(month || "").slice(0, 7)}`;
  return `p:${String(enrollmentStart || "").slice(0, 10)}`;
}

export function alertRef(planId, key) {
  return `${String(planId || "")}:${key}`;
}

export function alertKind(threshold) {
  return Number(threshold) === 0 ? "sessions-0" : "sessions-2";
}

/**
 * What to do with a package that has run out.
 *
 * action:
 *   keep     — membership, already ended, or nothing to change
 *   skip-bank — a bank payment is still processing; do not end it
 *   cancel   — remaining is above 0, or the plan is unlimited
 *   schedule — visible until endsAt
 *   end      — the 48 hours are over
 */
export function packageEndPlan({
  kind,
  remaining,
  bankProcessing = false,
  ended = false,
  now,
  zeroAt = null,
  futureSessionAt = null,
}) {
  if (ended) return { action: "keep" };
  if (kind !== "package") return { action: "keep" };
  if (bankProcessing) return { action: "skip-bank" };
  if (remaining == null || Number(remaining) > 0) return { action: "cancel" };
  const start = zeroAt ? new Date(zeroAt) : new Date(now);
  const base = futureSessionAt ? new Date(futureSessionAt) : start;
  const endsAt = new Date(base.getTime() + PACKAGE_END_HOURS * 60 * 60 * 1000);
  const action = new Date(now).getTime() >= endsAt.getTime() ? "end" : "schedule";
  return { action, endsAt: endsAt.toISOString(), zeroAt: start.toISOString() };
}

/// Coach of the next session, otherwise the coach of the most recent one.
/// Cancelled sessions are ignored. No assigned-coach column is read.
export function coachToAlert(bookings, nowMs) {
  const open = [];
  const past = [];
  for (const b of bookings || []) {
    if (!b || b.cancelled || b.cancelledAt) continue;
    const attendance = String(b.attendance || b.attendanceStatus || "");
    if (attendance === "early-cancel" || attendance === "late-cancel") continue;
    const trainerId = b.trainerId || b.trainer_id;
    if (!trainerId) continue;
    const start = Number(b.startsAtMs);
    if (!Number.isFinite(start)) continue;
    if (start >= nowMs) open.push({ trainerId, start });
    else past.push({ trainerId, start });
  }
  open.sort((a, b) => a.start - b.start);
  if (open.length) return open[0].trainerId;
  past.sort((a, b) => b.start - a.start);
  return past.length ? past[0].trainerId : null;
}

export function emailOptedOut(flag) {
  return flag === true;
}

export function packageUsedUpBody(planName) {
  const name = String(planName || "package").trim() || "package";
  return `Your ${name} is used up. Renew now to keep booking.`;
}

export function packageLowBody(planName, remaining) {
  const name = String(planName || "package").trim() || "package";
  return `Your ${name} has ${sessionsPhrase(remaining)} left. Renew now to keep your sessions going.`;
}

export function membershipUsedUpBody(refillLabel) {
  const when = String(refillLabel || "").trim() || "your renewal date";
  return `You've used all your sessions this cycle. They refill on ${when}.`;
}

export function membershipLowBody(planName, remaining, refillLabel) {
  const name = String(planName || "membership").trim() || "membership";
  const when = String(refillLabel || "").trim() || "your renewal date";
  return `Your ${name} has ${sessionsPhrase(remaining)} left this cycle. They refill on ${when}.`;
}

export function membershipZeroNote(refillLabel) {
  const when = String(refillLabel || "").trim() || "your renewal date";
  return `0 left, refills ${when}`;
}

export function packageEndNote(whenLabel) {
  const when = String(whenLabel || "").trim();
  return when ? `Used up, ends ${when}` : "Used up";
}

export function staffLowBody(clientName, planName, remaining) {
  const who = String(clientName || "A client").trim() || "A client";
  const plan = String(planName || "their plan").trim() || "their plan";
  return `${who} has ${sessionsPhrase(remaining)} left on ${plan}.`;
}

export function staffPackageZeroBody(clientName, planName) {
  const who = String(clientName || "A client").trim() || "A client";
  const plan = String(planName || "their package").trim() || "their package";
  return `${who} has used up ${plan}.`;
}

export function staffMembershipZeroBody(clientName, planName, refillLabel) {
  const who = String(clientName || "A client").trim() || "A client";
  const plan = String(planName || "their membership").trim() || "their membership";
  const when = String(refillLabel || "").trim() || "the renewal date";
  return `${who} has used all sessions on ${plan} this cycle. They refill on ${when}.`;
}

export function clientNotice(item) {
  const kind = item?.kind === "membership" ? "membership" : "package";
  const threshold = Number(item?.threshold);
  if (threshold === 0 && kind === "package") {
    return {
      title: "Used up",
      body: packageUsedUpBody(item.planName),
      pushType: "package-used-up",
    };
  }
  if (threshold === 0) {
    return {
      title: "Sessions used up",
      body: membershipUsedUpBody(item.refillLabel),
      pushType: "membership-used-up",
    };
  }
  if (kind === "membership") {
    return {
      title: "Renew now",
      body: membershipLowBody(item.planName, item.remaining, item.refillLabel),
      pushType: "sessions-low",
    };
  }
  return {
    title: "Renew now",
    body: packageLowBody(item.planName, item.remaining),
    pushType: "sessions-low",
  };
}

export function staffNotice(item) {
  const kind = item?.kind === "membership" ? "membership" : "package";
  const threshold = Number(item?.threshold);
  if (threshold === 0 && kind === "package") {
    return { title: "Sessions used up", body: staffPackageZeroBody(item.clientName, item.planName) };
  }
  if (threshold === 0) {
    return {
      title: "Sessions used up",
      body: staffMembershipZeroBody(item.clientName, item.planName, item.refillLabel),
    };
  }
  return {
    title: "Sessions running low",
    body: staffLowBody(item.clientName, item.planName, item.remaining),
  };
}

export const ZERO_SESSIONS_WARNING = "This client has 0 sessions left on {{plan}}. Book anyway?";

export function zeroSessionsWarning(planName) {
  const plan = String(planName || "this plan").trim() || "this plan";
  return `This client has 0 sessions left on ${plan}. Book anyway?`;
}

export function lastChangedLine(staffName, whenLabel) {
  const who = String(staffName || "").trim() || "a staff member";
  const when = String(whenLabel || "").trim();
  return when ? `Last changed by ${who} on ${when}` : `Last changed by ${who}`;
}

export function ownerPlanKindLabel(kind) {
  if (kind === "package") return "PACKAGE";
  if (kind === "membership") return "MEMBERSHIP";
  if (kind === "program") return "PROGRAM";
  if (kind === "nutritionProgram") return "NUTRITION";
  return "PLAN";
}

/// Default automation-email copy. The database rows use these same sentences.
/// The owner can edit them later in Customize Platform.
export const EMAIL_TEMPLATES = {
  sessions_low: {
    name: "Sessions running low",
    trigger: "When a client has 2 sessions left on a plan",
    subject: "{{sessions_left}} left on {{plan_name}}",
    body: "Hi {{client_first_name}},\n\n{{notice}}\n\n{{business_name}}",
  },
  package_used_up: {
    name: "Package used up",
    trigger: "When a client has used every session on a package",
    subject: "{{plan_name}} is used up",
    body: "Hi {{client_first_name}},\n\nYour {{plan_name}} is used up. Renew now to keep booking.\n\n{{business_name}}",
  },
  membership_used_up: {
    name: "Membership sessions used up",
    trigger: "When a client has used every session on a membership this cycle",
    subject: "Sessions used up on {{plan_name}}",
    body: "Hi {{client_first_name}},\n\nYou've used all your sessions this cycle. They refill on {{refill_date}}.\n\n{{business_name}}",
  },
  owner_session_alert: {
    name: "Owner session alert",
    trigger: "When a client has 2 sessions left, or has used them all",
    subject: "{{client_name}} — {{plan_name}}",
    body: "Hi,\n\n{{notice}}\n\n{{business_name}}",
  },
};

export function templateKeyFor(item) {
  if (Number(item?.threshold) === 0 && item?.kind === "membership") return "membership_used_up";
  if (Number(item?.threshold) === 0) return "package_used_up";
  return "sessions_low";
}

/// Every sentence a client or the owner can read from this feature.
export function facingCopy() {
  const sample = {
    planName: "20 One-on-One",
    remaining: 2,
    refillLabel: "March 1, 2027",
    clientName: "Sam",
    kind: "package",
    threshold: 2,
  };
  const lines = [
    packageUsedUpBody("20 One-on-One"),
    packageLowBody("20 One-on-One", 2),
    packageLowBody("20 One-on-One", 1),
    membershipUsedUpBody("March 1, 2027"),
    membershipLowBody("Monthly Training", 2, "March 1, 2027"),
    membershipZeroNote("March 1, 2027"),
    packageEndNote("Fri, Dec 13, 3:45 PM"),
    staffLowBody("Sam", "20 One-on-One", 2),
    staffPackageZeroBody("Sam", "20 One-on-One"),
    staffMembershipZeroBody("Sam", "Monthly Training", "March 1, 2027"),
    zeroSessionsWarning("20 One-on-One"),
    lastChangedLine("Chris", "Dec 11, 2026"),
    ownerPlanKindLabel("package"),
    ownerPlanKindLabel("membership"),
    clientNotice(sample).title,
    clientNotice(sample).body,
    clientNotice({ ...sample, threshold: 0 }).body,
    clientNotice({ ...sample, kind: "membership", threshold: 0, planName: "Monthly Training" }).body,
    staffNotice(sample).title,
    staffNotice(sample).body,
    staffNotice({ ...sample, threshold: 0 }).body,
    "Buy again",
    "Renew now",
    "Book anyway",
    "Cancel",
    "Got it",
  ];
  for (const row of Object.values(EMAIL_TEMPLATES)) {
    lines.push(row.name, row.trigger, row.subject, row.body);
  }
  return lines;
}
