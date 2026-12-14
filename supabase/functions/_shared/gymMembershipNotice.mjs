// Wording and checks for the note the owner sends the gym when a client's
// membership is frozen, or when the owner ends that freeze before the
// scheduled end date.
//
// A freeze that reaches its end date is not a second email. The first
// note already names that date.
//
// The note carries the client's full name and the dates. It does not
// carry a phone, an email address, a payment method, or a health detail.
// The $40 figure is the gym's monthly membership, which is the thing
// being paused.
//
// Keep the sentences in step with lib/core/utils/gym_membership_notice.dart.

export const GYM_EMAIL_SIGNOFF = [
  "Coach Chris",
  "One body, One life",
  "@onefitness.workout",
  "onefitnessworkout.com",
].join("\n");

const MONTHS = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

const ISO_DAY = /^(\d{4})-(\d{2})-(\d{2})$/;
const EMAIL_ADDRESS = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/;
const EMAIL_SHAPE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

export function isIsoDay(value) {
  const match = ISO_DAY.exec(String(value ?? "").trim());
  if (!match) return false;
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  const date = new Date(Date.UTC(Number(match[1]), month - 1, day));
  return date.getUTCFullYear() === Number(match[1])
    && date.getUTCMonth() === month - 1
    && date.getUTCDate() === day;
}

/** "2026-12-15" -> "December 15, 2026". Throws when the day is not real. */
export function longDate(iso) {
  const text = String(iso ?? "").trim();
  if (!isIsoDay(text)) throw new Error("Dates must be YYYY-MM-DD.");
  const [, year, month, day] = ISO_DAY.exec(text);
  return `${MONTHS[Number(month) - 1]} ${Number(day)}, ${year}`;
}

export function noticeClientName(name) {
  const clean = String(name ?? "").replace(/\s+/g, " ").trim();
  if (!clean || clean.includes("@")) return "this client";
  return clean;
}

export function freezeNoticeSubject(name) {
  return `Membership freeze: ${noticeClientName(name)}`;
}

export function earlyUnfreezeNoticeSubject(name) {
  return `Membership unfrozen early: ${noticeClientName(name)}`;
}

export function freezeNoticeBody({ name, startOn, endOn }) {
  const who = noticeClientName(name);
  return [
    "Hello,",
    "",
    `Please pause the $40 a month gym membership for ${who}.`,
    "",
    `The freeze starts ${longDate(startOn)}. Please resume it on ${longDate(endOn)}.`,
    "",
    "Thank you,",
    "",
    GYM_EMAIL_SIGNOFF,
  ].join("\n");
}

export function earlyUnfreezeNoticeBody({ name, resumeOn, endOn }) {
  const who = noticeClientName(name);
  return [
    "Hello,",
    "",
    `${who}'s membership freeze was ended early. Please resume their gym membership from ${longDate(resumeOn)}, instead of the original end date of ${longDate(endOn)}.`,
    "",
    "Thank you,",
    "",
    GYM_EMAIL_SIGNOFF,
  ].join("\n");
}

/**
 * True only when the owner ended the freeze before its scheduled end day.
 * The end day itself, and any later day, is the date already in the first
 * email, so it does not get another note.
 */
export function unfreezeIsEarly(resumeOn, endOn) {
  const resume = String(resumeOn ?? "").trim();
  const end = String(endOn ?? "").trim();
  if (!isIsoDay(resume) || !isIsoDay(end)) return false;
  return resume < end;
}

export function looksLikeEmail(value) {
  const text = String(value ?? "").trim();
  return text.length > 0 && text.length <= 200 && EMAIL_SHAPE.test(text);
}

/**
 * "address" when the text contains an email address, "phone" when it
 * contains the client's phone, "" when it is safe to send.
 * The sign-off's @onefitness.workout handle is not an email address.
 */
export function noticeLeaksPrivate(text, contact = {}) {
  const raw = String(text ?? "");
  if (EMAIL_ADDRESS.test(raw)) return "address";
  const digits = String(contact.phone ?? "").replace(/\D/g, "");
  const significant = digits.length === 11 && digits.startsWith("1") ? digits.slice(1) : digits;
  if (significant.length >= 10) {
    const runs = raw.match(/(?:\d[\s().-]*){10,}/g) ?? [];
    for (const run of runs) {
      const compact = run.replace(/\D/g, "");
      if (compact.includes(significant)) return "phone";
    }
  }
  return "";
}

export const PRIVATE_NOTICE_ERROR =
  "Take out any email address or phone number. EnrichFit only needs the client's name and the dates.";

export function pauseNoticeSubject(name) {
  return `Membership pause: ${noticeClientName(name)}`;
}

export function resumeNoticeSubject(name) {
  return `Membership resume: ${noticeClientName(name)}`;
}

export function cancelNoticeSubject(name) {
  return `Membership canceled: ${noticeClientName(name)}`;
}

export function pauseNoticeBody({ name, startOn, endOn }) {
  const who = noticeClientName(name);
  return [
    "Hello,",
    "",
    `Please pause the $40 a month gym membership for ${who}.`,
    "",
    `The pause starts ${longDate(startOn)}. Please resume it on ${longDate(endOn)}.`,
    "",
    "Thank you,",
    "",
    GYM_EMAIL_SIGNOFF,
  ].join("\n");
}

export function resumeNoticeBody({ name, resumeOn }) {
  const who = noticeClientName(name);
  return [
    "Hello,",
    "",
    `Please resume the $40 a month gym membership for ${who} as of ${longDate(resumeOn)}.`,
    "",
    "Thank you,",
    "",
    GYM_EMAIL_SIGNOFF,
  ].join("\n");
}

export function cancelNoticeBody({ name, endsOn }) {
  const who = noticeClientName(name);
  return [
    "Hello,",
    "",
    `Please cancel the $40 a month gym membership for ${who} as of ${longDate(endsOn)}.`,
    "",
    "Thank you,",
    "",
    GYM_EMAIL_SIGNOFF,
  ].join("\n");
}

/**
 * What a change to the client's plan should do to a pending cancel note.
 * A package, a program, and a package that simply runs out are "none".
 * deleted queues a cancel as of today. Undoing a scheduled membership
 * cancel clears a note that has not been sent.
 */
export function membershipCancelChange({
  oldPlanKind = "",
  newPlanKind = "",
  oldCancelsAt = "",
  newCancelsAt = "",
  hasPending = false,
  deleted = false,
  today = "",
}) {
  if (deleted) return { action: "queue", endsOn: today };
  const wasMembership = oldPlanKind === "membership";
  const isMembership = newPlanKind === "membership";
  const oldEnd = String(oldCancelsAt ?? "").trim();
  const newEnd = String(newCancelsAt ?? "").trim();
  if (wasMembership && isMembership && oldEnd && !newEnd) return { action: "clear" };
  if (isMembership && newEnd && oldEnd !== newEnd) return { action: "queue", endsOn: newEnd };
  if (wasMembership && !isMembership) {
    return hasPending ? { action: "keep" } : { action: "queue", endsOn: today };
  }
  return { action: "none" };
}

const SHORT = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

export function historyLabel({ kind, sentAt, resumeOn = "", endOn = "" }) {
  const day = new Date(sentAt);
  const stamp = `${SHORT[day.getUTCMonth()]} ${day.getUTCDate()}`;
  if (kind === "resume" && resumeOn && endOn && resumeOn < endOn) return `Unfrozen early · ${stamp}`;
  const type = kind === "freeze" ? "Freeze"
    : kind === "pause" ? "Pause"
    : kind === "cancel" ? "Canceled"
    : kind === "resume" ? "Resume"
    : "Note";
  return `${type} · ${stamp}`;
}
