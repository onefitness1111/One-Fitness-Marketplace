// Plan, price and date tokens for a waiver or plan agreement.
//
// The app copy is buildMergeTokenValues in lib/core/utils/merge_token_utils.dart.
// Both have to produce the same words: the client reads the agreement on
// the signing screen, then sign-waiver stores that text. This module is the
// server's copy. It takes the plan row and the client's stored enrollment.
// It does not take a price from the signing request.
//
// The document version hash is NOT computed here. sign-waiver hashes the
// raw template body first, and only then fills these tokens in.

import { OWNER_DISPLAY_NAME } from "./businessName.mjs";
import { enrollmentChargeCents } from "./membershipPrice.mjs";

export const NO_EXPIRATION_DATE = "no expiration date";
export const NO_ACCESS_END_DATE = "no end date";
export const MEMBERSHIP_START_FALLBACK = "the date your membership begins";
export const BILLING_ANCHOR_FALLBACK = "your billing date";
export const ACCESS_START_FALLBACK = "the date your access begins";

const PACIFIC = "America/Los_Angeles";
const MONTHS = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

function money(cents) {
  const n = Math.round(Number(cents) || 0);
  return `$${(Math.abs(n) / 100).toFixed(2)}`;
}

function ordinalDay(day) {
  if (day >= 11 && day <= 13) return `${day}th`;
  const suffix = { 1: "st", 2: "nd", 3: "rd" }[day % 10] || "th";
  return `${day}${suffix}`;
}

function longDate(parts) {
  return `${MONTHS[parts.month - 1]} ${parts.day}, ${parts.year}`;
}

/// Calendar fields of [now] in America/Los_Angeles.
export function pacificDateParts(now) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: PACIFIC,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const get = (type) => Number(parts.find((p) => p.type === type)?.value);
  return { year: get("year"), month: get("month"), day: get("day") };
}

/// yyyy-MM-dd (or a timestamp that starts with one) as calendar fields.
/// "2026-09-01" stays September 1 in any time zone.
function calendarParts(raw) {
  const text = String(raw ?? "").trim();
  if (!/^\d{4}-\d{2}-\d{2}/.test(text)) return null;
  const year = Number(text.slice(0, 4));
  const month = Number(text.slice(5, 7));
  const day = Number(text.slice(8, 10));
  if (!year || month < 1 || month > 12 || day < 1 || day > 31) return null;
  return { year, month, day };
}

function addDays(parts, days) {
  const utc = new Date(Date.UTC(parts.year, parts.month - 1, parts.day + days));
  return { year: utc.getUTCFullYear(), month: utc.getUTCMonth() + 1, day: utc.getUTCDate() };
}

function addMonths(parts, months) {
  const utc = new Date(Date.UTC(parts.year, parts.month - 1 + months, parts.day));
  return { year: utc.getUTCFullYear(), month: utc.getUTCMonth() + 1, day: utc.getUTCDate() };
}

function activeEnrollment(enrollments, planId) {
  if (!planId || !Array.isArray(enrollments)) return null;
  return enrollments.find((e) => e && e.status === "active" && e.planId === planId) ?? null;
}

function expirationDayCount(plan) {
  const exp = plan?.expiration;
  if (!exp || exp.enabled !== true) return 0;
  const days = Math.round(Number(exp.days));
  return Number.isFinite(days) && days > 0 ? days : 0;
}

function termMonthCount(plan) {
  const n = Math.round(Number(plan?.termMonths));
  return Number.isFinite(n) && n > 0 ? n : 0;
}

function sessionCount(plan) {
  if (plan?.maxSessions == null || plan.maxSessions === "") return 0;
  const n = Math.round(Number(plan.maxSessions));
  return Number.isFinite(n) && n > 0 ? n : 0;
}

function sessionsLabel(plan) {
  if (!plan || plan.maxSessions == null || plan.maxSessions === "") return "";
  const n = Math.round(Number(plan.maxSessions));
  return Number.isFinite(n) ? String(n) : "";
}

function dayInMonth(value) {
  const n = Math.round(Number(value));
  return Number.isFinite(n) && n >= 1 && n <= 31 ? n : null;
}

function businessLabel(configured) {
  const name = String(configured ?? "").trim();
  return name || OWNER_DISPLAY_NAME;
}

/**
 * Tokens for the plan a waiver is attached to. [plan] is membership_plans.data
 * (id included). [enrollments] is clients.plans. [billingAnchorDay] is
 * clients.billing_anchor_day. [now] is the signing instant.
 */
export function planAgreementTokens({
  plan = null,
  enrollments = null,
  billingAnchorDay = null,
  businessName = "",
  now = new Date(),
} = {}) {
  const purchase = pacificDateParts(now);
  const enrollment = plan ? activeEnrollment(enrollments, plan.id) : null;
  const billed = plan ? enrollmentChargeCents(enrollment, plan.priceCents) : null;
  const price = billed == null ? "" : money(billed);
  const sessions = plan ? sessionCount(plan) : 0;
  const days = plan ? expirationDayCount(plan) : 0;
  const started = calendarParts(enrollment?.startDate);
  const ended = calendarParts(enrollment?.endsAt);
  const accessStart = started || purchase;

  let packageExpiration = NO_EXPIRATION_DATE;
  if (plan && days > 0) packageExpiration = longDate(addDays(purchase, days));

  let accessEnd = NO_ACCESS_END_DATE;
  if (plan && ended) accessEnd = longDate(ended);
  else if (plan && termMonthCount(plan) > 0) accessEnd = longDate(addMonths(accessStart, termMonthCount(plan)));
  else if (plan && days > 0) accessEnd = longDate(addDays(purchase, days));

  const anchor = dayInMonth(billingAnchorDay) ?? (plan ? dayInMonth(plan.renewalDay) : null);

  return {
    business_name: businessLabel(businessName),
    plan_name: !plan ? "" : (String(plan.name || "").trim() || "this plan"),
    sessions_per_month: sessionsLabel(plan),
    billing_amount: price,
    package_price: price,
    access_price: price,
    program_price: price,
    session_rate: plan && sessions > 0 ? money(Math.round(billed / sessions)) : "",
    purchase_date: longDate(purchase),
    package_expiration: packageExpiration,
    billing_anchor_date: anchor ? ordinalDay(anchor) : (plan ? BILLING_ANCHOR_FALLBACK : ""),
    membership_start_date: started ? longDate(started) : (plan ? MEMBERSHIP_START_FALLBACK : ""),
    access_start_date: plan ? longDate(accessStart) : ACCESS_START_FALLBACK,
    access_end_date: accessEnd,
  };
}
