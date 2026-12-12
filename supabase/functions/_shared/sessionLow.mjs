// Session-count notices. Same sentences as the database scan and the app.
//
// Remaining sessions are the allowance minus sessions that were checked in
// or marked a no-show. Booking one does not use it. Cancelling gives it back.
// A one-time package at 0 stays up for 48 hours (longer when a future session
// is already booked), then ends. A membership at 0 stays and refills.

import { clampAnchorDay, prettyDate } from "./billingAnchor.mjs";

export const LOW_AT = 2;
export const PACKAGE_END_HOURS = 48;

export function packageUsedUpSentence(planName) {
  const name = String(planName || "package").trim() || "package";
  return `Your ${name} is used up. Renew now to keep booking.`;
}

export function membershipUsedUpSentence(renewalLabel) {
  const when = String(renewalLabel || "").trim() || "your next renewal";
  return `You've used all your sessions this cycle. They refill on ${when}.`;
}

export function lowSessionsSentence(planName, remaining, membership = false) {
  const name = String(planName || "plan").trim() || "plan";
  const n = Math.max(0, Math.trunc(Number(remaining) || 0));
  const word = n === 1 ? "session" : "sessions";
  if (membership) return `You have ${n} ${word} left on ${name} this cycle.`;
  return `Your ${name} has ${n} ${word} left. Renew now to keep your sessions going.`;
}

export function staffSessionAlert({ clientFirstName, planName, threshold, kind, remaining, renewalLabel }) {
  const who = String(clientFirstName || "A client").trim() || "A client";
  const plan = String(planName || "their plan").trim() || "their plan";
  if (threshold === "0" && kind === "membership") {
    const when = String(renewalLabel || "").trim() || "their next renewal";
    return `${who} has used all sessions on ${plan} this cycle. They refill on ${when}.`;
  }
  if (threshold === "0") return `${who} used up ${plan}.`;
  const n = Math.max(0, Math.trunc(Number(remaining) || 0));
  const word = n === 1 ? "session" : "sessions";
  return `${who} has ${n} ${word} left on ${plan}.`;
}

export function zeroSessionsStaffWarning(planName) {
  const plan = String(planName || "this plan").trim() || "this plan";
  return `This client has 0 sessions left on ${plan}. Book anyway?`;
}

export function usedUpEndsLine(whenLabel) {
  const when = String(whenLabel || "").trim();
  if (!when) return "Used up.";
  return `Used up, ends ${when}.`;
}

export function membershipZeroLine(whenLabel) {
  const when = String(whenLabel || "").trim() || "the next renewal";
  return `0 left, refills ${when}.`;
}

/// "0", "2", or null. Null means no notice (more than 2 left, or unlimited).
export function thresholdFor(remaining) {
  if (remaining == null || remaining === "") return null;
  const n = Number(remaining);
  if (!Number.isFinite(n)) return null;
  if (n <= 0) return "0";
  if (n <= LOW_AT) return "2";
  return null;
}

/// A package ends only when it is a one-time package, still active, at 0,
/// and the bank payment for it is not still processing. Memberships never end.
export function shouldSchedulePackageEnd({ kind, remaining, bankProcessing, status }) {
  if (kind !== "package") return false;
  if (status && status !== "active") return false;
  if (bankProcessing) return false;
  if (thresholdFor(remaining) !== "0") return false;
  return true;
}

/// 48 hours from now, or 48 hours after the last future session, whichever
/// is later. [futureStarts] are Date or ISO strings.
export function packageEndsAt(now, futureStarts = []) {
  const base = new Date(now).getTime();
  let latest = base + PACKAGE_END_HOURS * 60 * 60 * 1000;
  for (const start of futureStarts || []) {
    const at = new Date(start).getTime();
    if (!Number.isFinite(at)) continue;
    const end = at + PACKAGE_END_HOURS * 60 * 60 * 1000;
    if (end > latest) latest = end;
  }
  return new Date(latest);
}

function shiftMonth(year, month, delta) {
  const index = year * 12 + (month - 1) + delta;
  return { year: Math.floor(index / 12), month: (index % 12) + 1 };
}

function pacificParts(now) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const get = (type) => Number(parts.find((p) => p.type === type)?.value);
  return { year: get("year"), month: get("month"), day: get("day") };
}

/// Next refill day as "December 15, 2026".
/// The billing day when the client has one. Otherwise the day they started,
/// clamped the same way as a billing day. Otherwise the first of next month.
export function nextRefillLabel(now, anchorDay, startDate) {
  const today = pacificParts(now instanceof Date ? now : new Date(now));
  let day = clampAnchorDay(anchorDay);
  if (!day && startDate) {
    const startDay = Number(String(startDate).slice(8, 10));
    day = clampAnchorDay(startDay);
  }
  let target;
  if (!day) {
    target = shiftMonth(today.year, today.month, 1);
    target = { ...target, day: 1 };
  } else {
    const next = today.day >= day ? shiftMonth(today.year, today.month, 1) : { year: today.year, month: today.month };
    target = { ...next, day };
  }
  const iso = `${target.year}-${String(target.month).padStart(2, "0")}-${String(target.day).padStart(2, "0")}`;
  return prettyDate(iso);
}

export function firstName(name) {
  const word = String(name || "").trim().split(/\s+/)[0];
  return word || "A client";
}

/// Owner-editable email shells. {{message}} is the sentence above.
export const EMAIL_TEMPLATES = [
  {
    key: "sessions_low",
    name: "Sessions running low",
    trigger: "A client has 1 or 2 sessions left on a package",
    subject: "{{sessions_left}} sessions left on {{plan_name}}",
    body: "Hi {{client_first_name}},\n\n{{message}}\n",
  },
  {
    key: "sessions_low_membership",
    name: "Membership sessions running low",
    trigger: "A client has 1 or 2 sessions left on a membership this cycle",
    subject: "{{sessions_left}} sessions left on {{plan_name}}",
    body: "Hi {{client_first_name}},\n\n{{message}}\n",
  },
  {
    key: "package_used_up",
    name: "Package used up",
    trigger: "A client has used every session on a package",
    subject: "Your {{plan_name}} is used up",
    body: "Hi {{client_first_name}},\n\n{{message}}\n",
  },
  {
    key: "membership_used_up",
    name: "Membership sessions used up",
    trigger: "A client has used every session on a membership this cycle",
    subject: "Your sessions refill on {{renewal_date}}",
    body: "Hi {{client_first_name}},\n\n{{message}}\n",
  },
];

export function emailTemplateKey(kind, threshold) {
  if (threshold === "0") return kind === "membership" ? "membership_used_up" : "package_used_up";
  return kind === "membership" ? "sessions_low_membership" : "sessions_low";
}

export function pushTitle(threshold) {
  return threshold === "0" ? "Sessions used up" : "Sessions running low";
}

export const CLIENT_FACING_TEXT = [
  packageUsedUpSentence("20 One-on-One"),
  membershipUsedUpSentence("December 15, 2026"),
  lowSessionsSentence("20 One-on-One", 2, false),
  lowSessionsSentence("8 Sessions", 1, true),
  zeroSessionsStaffWarning("20 One-on-One"),
  usedUpEndsLine("December 13, 2026 at 3:45 PM"),
  membershipZeroLine("December 15, 2026"),
  ...EMAIL_TEMPLATES.flatMap((t) => [t.name, t.trigger, t.subject, t.body]),
];
