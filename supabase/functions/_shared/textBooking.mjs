// Booking by text. Pure rules: no database, no Twilio, no model call.
//
// The model (when one is used) only returns a JSON intent. Every sentence
// a client or coach sees is one of the templates below. Those sentences
// never say how they were written.
//
// Cutoff replaces the in-app lead time for this path only:
//   a session that already has someone: 2 hours before start
//   a session with nobody in it yet: 4 hours before start
// Inside that window we do not book. Horizon is 30 days, same as the app.
// An offer lasts 2 hours and never past the cutoff. It does not hold a seat.
//
// A waiting question, including "which coach?", also expires. It lasts 6
// hours, or until the end of the Los Angeles day they asked about if that
// is sooner. Six hours is long enough to finish a same-morning booking
// and short enough that a question from an earlier day is not still open.
// A yes, or any other follow-up, to a question whose day has already
// passed is ignored. So is a client who is answering a coach or the owner
// from the last 6 hours, unless that message itself clearly asks to book.

import { businessText } from "./businessName.mjs";

export const TEXT_BOOKING_HORIZON_DAYS = 30;
export const CUTOFF_OCCUPIED_HOURS = 2;
export const CUTOFF_EMPTY_HOURS = 4;
export const OFFER_HOURS = 2;
export const CLARIFY_HOURS = 6;
export const ANSWERING_STAFF_MS = 6 * 60 * 60 * 1000;
export const TEXT_BOOKING_HOURLY_LIMIT = 6;
export const LA_ZONE = "America/Los_Angeles";

const RETIRED_TYPES = new Set(["assessment-call", "assessment-in-person"]);
const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const WEEKDAY_SHORT = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

const TIME_RE = /\b(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?\b/gi;
const BOOK_RE = /\b(book me|book a|book the|put me in|sign me up|can i book|i want to book|i'd like to book|id like to book|reserve me|get me in|add me)\b/i;
const ASK_RE = /\b(is there space|any space|any spots?|is there room|any room|do you have (any )?(space|room|spots?)|spots? (left|open)|is .+ open|how many spots)\b/i;
const OTHER_RE = /\b(cancel|reschedul|bill|invoice|payment|refund|charged|charge my|my card|unsubscribe|membership fee)\b/i;
const YES_RE = /^(yes|y|yeah|yep|yup|sure|ok|okay|please|do it)\b/i;
const NO_RE = /^(no|nope|nah|no thanks|not now)\b/i;
const NUMBER_RE = /^\s*(?:(?:option|number|#)\s*)?([12])\b/i;
const ORDINAL_RE = /\b(first|1st|second|2nd)\b/i;

/** Hours before start. One or more people already in the session: 2. Empty: 4. */
export function cutoffHours(seatCount) {
  return Number(seatCount) >= 1 ? CUTOFF_OCCUPIED_HOURS : CUTOFF_EMPTY_HOURS;
}

export function overHourlyLimit(count) {
  return Number(count) >= TEXT_BOOKING_HOURLY_LIMIT;
}

/**
 * A direct reply still goes out during quiet hours. "defer" is the quiet-hours
 * result from autoSmsDecision; consent failures stay skips.
 */
export function smsReplyAllowed(decision) {
  return decision === "send" || decision === "defer";
}

/** Cheap gate. An open offer is always a candidate. Otherwise a time or a booking word. */
export function prefilter(text, hasOpenOffer) {
  if (hasOpenOffer) return true;
  const t = String(text || "");
  if (BOOK_RE.test(t) || ASK_RE.test(t)) return true;
  return hasTimeToken(t);
}

function hasTimeToken(text) {
  const re = new RegExp(TIME_RE.source, "gi");
  let m;
  while ((m = re.exec(text))) {
    const hour = Number(m[1]);
    if (hour >= 1 && hour <= 12) return true;
    if (hour >= 13 && hour <= 23 && m[2] != null) return true;
  }
  return false;
}

export function formatSlot(minutes) {
  const slot = ((Number(minutes) % 1440) + 1440) % 1440;
  const h = Math.floor(slot / 60);
  const m = slot % 60;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${String(m).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
}

/** "Sat, Dec 12 at 5:00 PM". The date is a calendar day, not a UTC instant. */
export function formatWhen(dateIso, slotMin) {
  const [y, m, d] = String(dateIso).split("-").map(Number);
  const wd = WEEKDAY_SHORT[new Date(Date.UTC(y, m - 1, d)).getUTCDay()];
  return `${wd}, ${MONTHS[m - 1]} ${d} at ${formatSlot(slotMin)}`;
}

export function withCoach(name) {
  const chosen = String(name || "").trim();
  if (!chosen || chosen.toLowerCase() === "your coach") return "your coach";
  if (/^coach\b/i.test(chosen)) return chosen;
  return `Coach ${chosen}`;
}

function placeName(name) {
  const n = String(name || "").trim();
  return n || "the gym";
}

export function bookedReply({ when, coach, location, sessionsLeft }) {
  const who = withCoach(coach);
  const where = placeName(location);
  const left = sessionsLeft == null ? "" : ` You have ${sessionsLeft} session${sessionsLeft === 1 ? "" : "s"} left.`;
  return `You're booked for ${when} with ${who} at ${where}.${left} See you there!`;
}

export function spaceReply({ when, coach, location }) {
  return `Yes, there's space ${when} with ${withCoach(coach)} at ${placeName(location)}. Reply YES to book.`;
}

export function forwardReply(coach) {
  return `Thanks! We've sent your request to ${withCoach(coach)}, who will get back to you shortly.`;
}

export function fullReply(options) {
  const lines = (options || []).slice(0, 2);
  if (lines.length === 0) return waitlistReply(null);
  if (lines.length === 1) {
    const o = lines[0];
    return `That time is full. ${optionLabel(o, 1)} is open. Reply YES to book it, or NO to skip it.`;
  }
  return `That time is full. Reply 1 for ${optionLabel(lines[0], 1)}, or 2 for ${optionLabel(lines[1], 2)}. Reply YES and I'll ask which, or NO to skip them.`;
}

function optionLabel(slot, n) {
  const when = formatWhen(slot.date, slot.slot);
  return `${when} with ${withCoach(slot.coachName)}`;
}

export function whichReply() {
  return "Which one should I book? Reply 1 or 2.";
}

export function waitlistReply(slot) {
  if (!slot) return "Nothing is open near that time. Tell me another day and time if you want one.";
  const when = formatWhen(slot.date, slot.slot);
  return `Nothing else is open near ${when}. Reply YES to join the waitlist for that session with ${withCoach(slot.coachName)}, or NO to skip it.`;
}

export function waitlistJoinedReply(slot) {
  return `You're on the waitlist for ${formatWhen(slot.date, slot.slot)} with ${withCoach(slot.coachName)}. We'll reach out if a spot opens.`;
}

export function alreadyWaitlistedReply(slot) {
  return `You're already on the waitlist for ${formatWhen(slot.date, slot.slot)} with ${withCoach(slot.coachName)}.`;
}

export const NO_SESSIONS_REPLY = "You don't have sessions left on your plan. Open the app to add more.";
export const NO_PLAN_REPLY = "You'll need a membership before that can be booked. Open the app to get started.";
export const WAIVER_REPLY = "Please sign your waiver in the app before booking.";
export const BALANCE_REPLY = "There's a balance on the account. Open the app to pay it before booking.";
export const RESTRICTED_REPLY = "Booking is paused on this account. The team can help from this chat.";
export const FROZEN_REPLY = "The account is paused right now, so that session can't be booked.";
export const DUPLICATE_REPLY = "You already have a session at that time.";
export const HORIZON_REPLY = "Sessions can be booked up to 30 days ahead.";
export const NOT_OFFERED_REPLY = "There's no session at that time. Tell me a day and a time that works.";
export const DECLINED_REPLY = "Okay, I won't book that.";
export const EXPIRED_REPLY = "That offer has expired. Tell me a day and a time if you still want to book.";
export const GONE_REPLY = "That spot was just taken. Tell me another time if you want one.";
export const RATE_REPLY = "You've sent a few booking texts this hour. Try again in a little while, or book in the app.";
export const WRONG_TYPE_REPLY = "Your plan doesn't cover that session. Open the app to see what it includes.";
export const MEMBERSHIP_ENDING_REPLY = "Your membership ends before that date, so it can't be booked.";
export const CLARIFY_DAY_REPLY = "Which day should I book?";
export const CLARIFY_AMPM_REPLY = "Did you mean AM or PM?";

export function clarifyCoachReply(names) {
  const list = (names || []).map(withCoach).filter((n) => n && n !== "your coach");
  if (list.length >= 2) return `Two coaches have that time: ${list[0]} or ${list[1]}. Which coach do you want?`;
  return "Which coach do you want?";
}

/** The named coach has nothing at the requested time. Up to two nearest times, same as a full session. */
export function coachNotAtTimeReply(coachName, options) {
  const who = withCoach(coachName);
  const lines = (options || []).slice(0, 2);
  const lead = `${who} doesn't have a session at that time.`;
  if (lines.length === 0) return `${lead} Tell me another day and a time if you want one.`;
  if (lines.length === 1) {
    return `${lead} ${optionLabel(lines[0], 1)} is open. Reply YES to book it, or NO to skip it.`;
  }
  return `${lead} Reply 1 for ${optionLabel(lines[0], 1)}, or 2 for ${optionLabel(lines[1], 2)}.`;
}

/**
 * Row saved for an assistant reply. senderId is the business (the owner
 * profile). who stays auto so the client sees it on the incoming side and
 * the database does not text it again. channel auto is not an SMS channel.
 */
export function bookingReplyRow({ clientId, trainerId, routedTo, senderId, reply }) {
  return {
    client_id: clientId,
    trainer_id: trainerId ?? null,
    sender_id: senderId,
    who: "auto",
    body: businessText(reply),
    channel: "auto",
    routed_to: routedTo || (trainerId ? "conversation" : "business"),
    read_by_coach: false,
  };
}

/** True when the client's message arrived by text. App messages stay in the app. */
export function messageCameBySms(msg) {
  const raw = `${msg?.origin_channel || ""} ${msg?.channel || ""}`.toLowerCase();
  return raw.split(/[^a-z]+/).includes("sms");
}

export function coachBookingPush(fullName, when) {
  const who = String(fullName || "").trim() || "A client";
  return `New booking: ${who} booked ${when}`;
}

export function coachForwardPush(fullName, when) {
  const who = String(fullName || "").trim() || "A client";
  return `${who} wants ${when}. It's inside the booking window, so it wasn't booked. Add them in the app if you can.`;
}

export function coachForwardThread(fullName, when) {
  const who = String(fullName || "").trim() || "A client";
  return `${who} asked to book ${when}. It's inside the booking window, so it wasn't booked. Add them in the app if you can.`;
}

/** Every sentence this feature can show, filled with ordinary sample values. */
export function templateSamples() {
  const slot = { date: "2026-12-12", slot: 17 * 60, coachName: "Coach Chris", location: "Burbank" };
  const when = formatWhen(slot.date, slot.slot);
  const bodies = [
    bookedReply({ when, coach: "Coach Chris", location: "Burbank", sessionsLeft: 3 }),
    bookedReply({ when, coach: "Coach Chris", location: "Burbank", sessionsLeft: 1 }),
    bookedReply({ when, coach: "Coach Chris", location: "", sessionsLeft: null }),
    spaceReply({ when, coach: "Coach Chris", location: "Burbank" }),
    forwardReply("Coach Chris"),
    fullReply([slot, { ...slot, slot: 18 * 60, coachName: "Coach Sam" }]),
    fullReply([slot]),
    whichReply(),
    waitlistReply(slot),
    waitlistReply(null),
    waitlistJoinedReply(slot),
    alreadyWaitlistedReply(slot),
    NO_SESSIONS_REPLY,
    NO_PLAN_REPLY,
    WAIVER_REPLY,
    BALANCE_REPLY,
    RESTRICTED_REPLY,
    FROZEN_REPLY,
    DUPLICATE_REPLY,
    HORIZON_REPLY,
    NOT_OFFERED_REPLY,
    DECLINED_REPLY,
    EXPIRED_REPLY,
    GONE_REPLY,
    RATE_REPLY,
    WRONG_TYPE_REPLY,
    MEMBERSHIP_ENDING_REPLY,
    CLARIFY_DAY_REPLY,
    CLARIFY_AMPM_REPLY,
    clarifyCoachReply(["Coach Chris", "Coach Sam"]),
    coachNotAtTimeReply("Coach Chris", [slot, { ...slot, slot: 18 * 60, coachName: "Coach Chris" }]),
    coachNotAtTimeReply("Coach Chris", [slot]),
    coachNotAtTimeReply("Coach Chris", []),
    coachBookingPush("Jordan Lee", when),
    coachForwardPush("Jordan Lee", when),
    coachForwardThread("Jordan Lee", when),
  ];
  return bodies.map((b) => businessText(b));
}

const BANNED_CLIENT_WORD = /\b(generated|automatic|auto|bot|chatgpt)\b/i;

export function templateHasBannedWord(text) {
  return BANNED_CLIENT_WORD.test(String(text || ""));
}

/** Wall-clock time in a zone, as a UTC instant. */
export function zonedWallTime(timeZone, year, month, day, hour, minute) {
  const want = Date.UTC(year, month - 1, day, hour, minute, 0);
  const dtf = new Intl.DateTimeFormat("en-US", {
    timeZone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  });
  let ms = want;
  for (let i = 0; i < 4; i++) {
    const map = {};
    for (const p of dtf.formatToParts(new Date(ms))) map[p.type] = p.value;
    const asUtc = Date.UTC(+map.year, +map.month - 1, +map.day, +map.hour, +map.minute, +map.second);
    const diff = want - asUtc;
    if (diff === 0) return new Date(ms);
    ms += diff;
  }
  return new Date(ms);
}

export function sessionStart(dateIso, slotMin) {
  const [y, m, d] = String(dateIso).split("-").map(Number);
  const slot = Number(slotMin) || 0;
  return zonedWallTime(LA_ZONE, y, m, d, Math.floor(slot / 60), slot % 60);
}

export function hoursUntilSession(now, dateIso, slotMin) {
  const at = now instanceof Date ? now.getTime() : new Date(now).getTime();
  return (sessionStart(dateIso, slotMin).getTime() - at) / 3600000;
}

export function insideCutoff(now, dateIso, slotMin, seatCount) {
  const hours = hoursUntilSession(now, dateIso, slotMin);
  if (hours < 0) return true;
  return hours < cutoffHours(seatCount);
}

export function pastHorizon(now, dateIso, slotMin) {
  return hoursUntilSession(now, dateIso, slotMin) > TEXT_BOOKING_HORIZON_DAYS * 24;
}

/**
 * When an offer must close. Never later than the cutoff, and never more
 * than 2 hours out. Null when that moment is already past, so nothing is offered.
 */
export function offerDeadline(now, dateIso, slotMin, seatCount) {
  const at = now instanceof Date ? now : new Date(now);
  const start = sessionStart(dateIso, slotMin);
  const cutMs = cutoffHours(seatCount) * 3600000;
  const deadline = Math.min(at.getTime() + OFFER_HOURS * 3600000, start.getTime() - cutMs);
  if (!(deadline > at.getTime())) return null;
  return new Date(deadline);
}

export function laDateParts(now) {
  const dtf = new Intl.DateTimeFormat("en-US", {
    timeZone: LA_ZONE,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    weekday: "long",
  });
  const map = {};
  for (const p of dtf.formatToParts(now instanceof Date ? now : new Date(now))) map[p.type] = p.value;
  return { year: +map.year, month: +map.month, day: +map.day, weekday: String(map.weekday || "").toLowerCase() };
}

export function isoFromParts(year, month, day) {
  return `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

export function addDaysIso(iso, days) {
  const [y, m, d] = iso.split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d + days));
  return isoFromParts(dt.getUTCFullYear(), dt.getUTCMonth() + 1, dt.getUTCDate());
}

export function weekdayOfIso(iso) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay();
}

/** The next 30 calendar days in Los Angeles, for the model prompt. */
export function upcomingDays(now, count = TEXT_BOOKING_HORIZON_DAYS) {
  const today = laDateParts(now);
  const start = isoFromParts(today.year, today.month, today.day);
  const out = [];
  for (let i = 0; i <= count; i++) {
    const iso = addDaysIso(start, i);
    out.push({ date: iso, weekday: WEEKDAYS[weekdayOfIso(iso)] });
  }
  return out;
}

function catalogOffersType(catalog, sessionType) {
  if (RETIRED_TYPES.has(sessionType)) return false;
  const types = catalog?.sessionTypes;
  if (types == null) return true;
  return types.includes(sessionType);
}

function catalogOffersDiscipline(catalog, discipline) {
  const d = String(discipline || "").trim();
  if (!d || d === "assessment") return true;
  const list = catalog?.disciplines;
  if (list == null) return true;
  return list.includes(d);
}

/** Same shape as the app's capFor, including an owner class-size map. */
export function capFor(sessionType, caps, semiPrivateCap = 4) {
  const own = caps && Number(caps[sessionType]);
  if (own > 0) return own;
  if (sessionType === "one-on-one" || sessionType === "intake" || RETIRED_TYPES.has(sessionType)) return 1;
  if (sessionType === "large-group") return 15;
  return semiPrivateCap > 0 ? semiPrivateCap : 4;
}

function daySlots(byDay, weekday) {
  if (!byDay || typeof byDay !== "object") return [];
  const names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
  const raw = byDay[String(weekday)] ?? byDay[weekday] ?? byDay[names[weekday]];
  if (!Array.isArray(raw)) return [];
  return raw.map(Number).filter((n) => Number.isFinite(n));
}

function dateSlots(dates, iso) {
  if (!dates || typeof dates !== "object") return [];
  const raw = dates[iso];
  if (!Array.isArray(raw)) return [];
  return raw.map(Number).filter((n) => Number.isFinite(n));
}

function blocksWholeDay(entry) {
  if (entry?.allDay === true || entry?.full_day === true) return true;
  const start = entry?.startMin ?? entry?.start_min;
  const end = entry?.endMin ?? entry?.end_min;
  return start == null && end == null;
}

function minutesOverlap(blockStart, blockEnd, slot, duration) {
  const start = blockStart == null ? 0 : Number(blockStart);
  const end = blockEnd == null ? 24 * 60 : Number(blockEnd);
  return start < slot + duration && end > slot;
}

export function unavailabilityCovers(entries, dateIso, slot, duration) {
  for (const u of entries || []) {
    const start = String(u.startDate || u.start_date || "");
    const end = String(u.endDate || u.end_date || start);
    if (!start || dateIso < start || dateIso > end) continue;
    if (blocksWholeDay(u)) return true;
    if (minutesOverlap(u.startMin ?? u.start_min, u.endMin ?? u.end_min, slot, duration)) return true;
  }
  return false;
}

export function blockedTimeCovers(rows, trainerId, dateIso, slot, duration) {
  for (const b of rows || []) {
    if (b.trainerId !== trainerId && b.trainer_id !== trainerId) continue;
    if (String(b.date) !== dateIso) continue;
    if (b.allDay === true || b.full_day === true) return true;
    if (minutesOverlap(b.startMin ?? b.start_min, b.endMin ?? b.end_min, slot, duration)) return true;
  }
  return false;
}

/**
 * Offered slots for the horizon. One-off dates win over the weekly pattern
 * for the same slot, type, and discipline, matching trainerOfferingsOn.
 */
export function buildOfferedSlots({ trainers, blocked, catalog, fromDate, days = TEXT_BOOKING_HORIZON_DAYS }) {
  const out = [];
  const horizon = [];
  for (let i = 0; i <= days; i++) horizon.push(addDaysIso(fromDate, i));
  for (const trainer of trainers || []) {
    const blocks = Array.isArray(trainer.availability) ? trainer.availability : [];
    for (const date of horizon) {
      const weekday = weekdayOfIso(date);
      const oneOffKeys = new Set();
      const push = (block, slot, oneOff) => {
        const sessionType = String(block.sessionType || "");
        const discipline = String(block.discipline || "");
        if (!catalogOffersType(catalog, sessionType)) return;
        if (!catalogOffersDiscipline(catalog, discipline)) return;
        const key = `${slot}|${sessionType}|${discipline}`;
        if (oneOff) oneOffKeys.add(key);
        else if (oneOffKeys.has(key)) return;
        const durationMin = Number(block.durationMin) > 0 ? Number(block.durationMin) : 60;
        if (unavailabilityCovers(trainer.unavailability, date, slot, durationMin)) return;
        if (blockedTimeCovers(blocked, trainer.id, date, slot, durationMin)) return;
        out.push({
          trainerId: trainer.id,
          coachName: trainer.coachName || "your coach",
          names: Array.isArray(trainer.names) ? trainer.names.filter(Boolean) : [],
          date,
          slot,
          sessionType,
          discipline,
          location: block.locationName || trainer.locationName || "",
          durationMin,
        });
      };
      for (const block of blocks) {
        for (const slot of dateSlots(block.dates, date)) push(block, slot, true);
      }
      for (const block of blocks) {
        for (const slot of daySlots(block.byDay, weekday)) push(block, slot, false);
      }
    }
  }
  return out;
}

export function seatCount(bookings, trainerId, date, slot) {
  let n = 0;
  for (const b of bookings || []) {
    if (!holdsSeat(b)) continue;
    if (b.trainerId !== trainerId || b.date !== date || Number(b.slot) !== Number(slot)) continue;
    n += 1;
  }
  return n;
}

export function holdsSeat(b) {
  if (!b || b.status === "cancelled" || b.cancelled) return false;
  const att = String(b.attendanceStatus || b.attendance_status || "");
  return att !== "early-cancel" && att !== "late-cancel";
}

export function waitlistBlocks(waitlist, trainerId, date, slot) {
  return (waitlist || []).some((w) =>
    w.trainerId === trainerId &&
    w.date === date &&
    Number(w.slot) === Number(slot) &&
    (w.status === "waiting" || w.status === "offered")
  );
}

export function trainerOverlap(bookings, slotRow) {
  for (const b of bookings || []) {
    if (!holdsSeat(b)) continue;
    if (b.trainerId !== slotRow.trainerId || b.date !== slotRow.date) continue;
    const diff = Math.abs(Number(b.slot) - Number(slotRow.slot));
    if (diff >= 60) continue;
    if (Number(b.slot) === Number(slotRow.slot) && b.sessionType === slotRow.sessionType && String(b.discipline || "") === String(slotRow.discipline || "")) {
      continue;
    }
    return true;
  }
  return false;
}

export function clientHasSlot(bookings, clientId, date, slot) {
  return (bookings || []).some((b) =>
    holdsSeat(b) && b.clientId === clientId && b.date === date && Number(b.slot) === Number(slot)
  );
}

/**
 * A slot the client could still take: offered, inside the horizon, outside
 * the text cutoff, under capacity, nobody waiting, no coach overlap, and
 * not a time this client already holds.
 */
export function annotateSlots({ slots, bookings, waitlist, now, clientId, caps, semiPrivateCap }) {
  return (slots || []).map((slot) => {
    const seats = seatCount(bookings, slot.trainerId, slot.date, slot.slot);
    const cap = capFor(slot.sessionType, caps, semiPrivateCap);
    const queued = waitlistBlocks(waitlist, slot.trainerId, slot.date, slot.slot);
    const cutoff = insideCutoff(now, slot.date, slot.slot, seats);
    const horizon = pastHorizon(now, slot.date, slot.slot);
    const overlap = trainerOverlap(bookings, slot);
    const duplicate = clientHasSlot(bookings, clientId, slot.date, slot.slot);
    const full = seats >= cap || queued;
    const bookable = !cutoff && !horizon && !overlap && !duplicate && !full;
    return { ...slot, seats, cap, queued, cutoff, horizon, overlap, duplicate, full, bookable };
  });
}

/** Nearest bookable slot strictly before and strictly after the target instant. */
export function nearestAlternatives(targetMs, slots, { sessionType, discipline } = {}) {
  let before = null;
  let after = null;
  for (const slot of slots || []) {
    if (!slot.bookable) continue;
    if (sessionType && slot.sessionType !== sessionType) continue;
    if (discipline && String(slot.discipline || "") !== String(discipline)) continue;
    const ms = sessionStart(slot.date, slot.slot).getTime();
    if (ms < targetMs && (!before || ms > before.ms)) before = { slot, ms };
    if (ms > targetMs && (!after || ms < after.ms)) after = { slot, ms };
  }
  return [before?.slot, after?.slot].filter(Boolean);
}

function stripSenderPrefix(text) {
  return String(text || "").replace(/^\s*[^:\n]{1,40}:\s+/, "").trim();
}

function parseDaypart(token) {
  const t = String(token || "").toLowerCase().replace(/\./g, "");
  if (t.startsWith("a")) return "am";
  if (t.startsWith("p")) return "pm";
  return null;
}

function mentionedDate(text, now) {
  const raw = String(text || "").toLowerCase();
  const days = upcomingDays(now, TEXT_BOOKING_HORIZON_DAYS);
  const today = days[0]?.date;
  if (/\btoday\b/.test(raw)) return { date: today, source: "today" };
  if (/\btomorrow\b/.test(raw)) return { date: addDaysIso(today, 1), source: "tomorrow" };
  for (let i = 0; i < WEEKDAYS.length; i++) {
    const name = WEEKDAYS[i];
    const short = name.slice(0, 3);
    if (new RegExp(`\\b${name}\\b|\\b${short}\\b`).test(raw)) {
      const hit = days.find((d) => d.weekday === name);
      if (hit) return { date: hit.date, source: "weekday" };
    }
  }
  const month = raw.match(/\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\s+(\d{1,2})\b/);
  if (month) {
    const idx = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].findIndex((m) => month[1].startsWith(m));
    const day = Number(month[2]);
    const year = laDateParts(now).year;
    if (idx >= 0 && day >= 1 && day <= 31) {
      const iso = isoFromParts(year, idx + 1, day);
      const found = days.find((d) => d.date === iso) || days.find((d) => d.date.endsWith(iso.slice(5)));
      if (found) return { date: found.date, source: "month" };
    }
  }
  return { date: null, source: null };
}

function mentionedTimes(text) {
  const out = [];
  const re = new RegExp(TIME_RE.source, "gi");
  let m;
  while ((m = re.exec(text))) {
    let hour = Number(m[1]);
    const minute = m[2] != null ? Number(m[2]) : 0;
    const daypart = parseDaypart(m[3]);
    if (!Number.isFinite(hour) || minute < 0 || minute > 59) continue;
    if (hour === 0 && daypart == null && m[2] != null) {
      out.push({ minutes: minute, daypart: "am", explicit: true });
      continue;
    }
    if (daypart == null && hour >= 13 && hour <= 23) {
      out.push({ minutes: hour * 60 + minute, daypart: hour >= 12 ? "pm" : "am", explicit: true });
      continue;
    }
    if (hour < 1 || hour > 12) continue;
    if (daypart === "pm" && hour !== 12) hour += 12;
    if (daypart === "am" && hour === 12) hour = 0;
    if (daypart) out.push({ minutes: hour * 60 + minute, daypart, explicit: true });
    else out.push({ hour12: Number(m[1]), minute, daypart: null, explicit: false });
  }
  return out;
}

function intentOf(text) {
  if (OTHER_RE.test(text)) return "other";
  if (YES_RE.test(text) && !BOOK_RE.test(text) && !ASK_RE.test(text)) return "accept";
  if (NO_RE.test(text)) return "decline";
  if (NUMBER_RE.test(text) || ORDINAL_RE.test(text)) return "choose";
  if (ASK_RE.test(text) && !BOOK_RE.test(text)) return "ask_space";
  if (BOOK_RE.test(text)) return "book";
  if (ASK_RE.test(text)) return "ask_space";
  if (hasTimeToken(text)) return "book";
  return "other";
}

/** Regex fallback. Returns the same shape the model is asked for. */
export function parseRegex(text, now) {
  const body = stripSenderPrefix(text);
  const intent = intentOf(body);
  const date = mentionedDate(body, now);
  const times = mentionedTimes(body);
  const first = times[0] || {};
  const ambiguity = [];
  let time = null;
  let daypart = first.daypart || null;
  if (!daypart && /^(?:a\.?m\.?|morning)$/i.test(body)) daypart = "am";
  if (!daypart && /^(?:p\.?m\.?|evening|afternoon)$/i.test(body)) daypart = "pm";
  const coachHit = body.match(/\bcoach\s+([a-z][a-z'-]{1,30})\b/i);
  if (first.explicit && first.minutes != null) time = formatSlot(first.minutes);
  else if (first.hour12 != null) {
    time = `${first.hour12}${first.minute ? `:${String(first.minute).padStart(2, "0")}` : ""}`;
    ambiguity.push("ampm");
  }
  if ((intent === "book" || intent === "ask_space") && !date.date) ambiguity.push("day");
  let choice = null;
  const num = body.match(NUMBER_RE);
  if (num) choice = Number(num[1]);
  else if (/\bfirst\b|\b1st\b/i.test(body)) choice = 1;
  else if (/\bsecond\b|\b2nd\b/i.test(body)) choice = 2;
  return {
    intent,
    date: date.date,
    time,
    minutes: first.explicit ? first.minutes : null,
    hour12: first.hour12 ?? null,
    minute: first.minute ?? (first.explicit ? first.minutes % 60 : null),
    daypart,
    session_type: null,
    discipline: null,
    coach: coachHit ? coachHit[1] : null,
    ambiguity: [...new Set(ambiguity)],
    choice,
    source: "regex",
    terminal: intent === "other" && OTHER_RE.test(body),
    text: body,
  };
}

const INTENTS = new Set(["book", "ask_space", "accept", "decline", "choose", "other"]);

/** Strict read of the model JSON. Anything else becomes other. The text is never used as a reply. */
export function normalizeModelParse(raw) {
  let obj = raw;
  if (typeof raw === "string") {
    try {
      const trimmed = raw.trim().replace(/^```(?:json)?\s*/i, "").replace(/```$/, "").trim();
      obj = JSON.parse(trimmed);
    } catch {
      return null;
    }
  }
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) return null;
  const intent = INTENTS.has(obj.intent) ? obj.intent : "other";
  const ambiguity = Array.isArray(obj.ambiguity) ? obj.ambiguity.map(String).slice(0, 6) : [];
  return {
    intent,
    date: isoOrNull(obj.date),
    time: obj.time == null ? null : String(obj.time).slice(0, 20),
    minutes: null,
    hour12: null,
    minute: null,
    daypart: obj.daypart === "am" || obj.daypart === "pm" ? obj.daypart : null,
    session_type: emptyToNull(obj.session_type),
    discipline: emptyToNull(obj.discipline),
    coach: emptyToNull(obj.coach),
    ambiguity,
    choice: obj.choice === 1 || obj.choice === 2 ? obj.choice : null,
    source: "model",
    terminal: intent === "other",
  };
}

function isoOrNull(value) {
  const s = String(value || "");
  return /^\d{4}-\d{2}-\d{2}$/.test(s) ? s : null;
}

function emptyToNull(value) {
  const s = String(value || "").trim();
  return s ? s.slice(0, 80) : null;
}

function clockMinutes(hour12, minute, daypart) {
  const h = Number(hour12);
  const m = Number(minute) || 0;
  if (daypart === "am") return (h === 12 ? 0 : h) * 60 + m;
  if (daypart === "pm") return (h === 12 ? 12 : h + 12) * 60 + m;
  return null;
}

function minutesFromParse(parse) {
  if (!parse) return [];
  if (parse.minutes != null && Number.isFinite(Number(parse.minutes))) return [Number(parse.minutes)];
  const fromTimes = (value, daypart) => {
    const out = [];
    for (const t of mentionedTimes(String(value || ""))) {
      if (t.explicit && t.minutes != null) out.push(t.minutes);
      else if (t.hour12 != null) {
        const which = daypart || t.daypart;
        if (which === "am" || which === "pm") out.push(clockMinutes(t.hour12, t.minute, which));
        else {
          out.push(clockMinutes(t.hour12, t.minute, "am"));
          out.push(clockMinutes(t.hour12, t.minute, "pm"));
        }
      }
    }
    return [...new Set(out.filter((n) => n != null))];
  };
  if (parse.time) return fromTimes(parse.time, parse.daypart);
  if (parse.hour12 != null) {
    const am = clockMinutes(parse.hour12, parse.minute, "am");
    const pm = clockMinutes(parse.hour12, parse.minute, "pm");
    if (parse.daypart === "am") return [am];
    if (parse.daypart === "pm") return [pm];
    return [am, pm];
  }
  return [];
}

function typeMatches(slot, parse) {
  if (parse.session_type && slot.sessionType !== parse.session_type) return false;
  if (parse.discipline && String(slot.discipline || "") !== String(parse.discipline)) return false;
  return true;
}

function replyForReason(reason, slot) {
  switch (reason) {
    case "no_sessions":
      return NO_SESSIONS_REPLY;
    case "no_plan":
      return NO_PLAN_REPLY;
    case "waiver":
      return WAIVER_REPLY;
    case "balance":
      return BALANCE_REPLY;
    case "restricted":
      return RESTRICTED_REPLY;
    case "frozen":
      return FROZEN_REPLY;
    case "duplicate":
      return DUPLICATE_REPLY;
    case "horizon":
      return HORIZON_REPLY;
    case "not_offered":
      return NOT_OFFERED_REPLY;
    case "wrong_type":
      return WRONG_TYPE_REPLY;
    case "membership_ending":
      return MEMBERSHIP_ENDING_REPLY;
    case "cutoff":
      return forwardReply(slot?.coachName);
    case "expired":
      return EXPIRED_REPLY;
    case "gone":
    case "full":
    case "capacity":
    case "overlap":
      return GONE_REPLY;
    default:
      return NOT_OFFERED_REPLY;
  }
}

function offerPayload(slot, kind) {
  return {
    trainerId: slot.trainerId,
    coachName: slot.coachName,
    date: slot.date,
    slot: slot.slot,
    sessionType: slot.sessionType,
    discipline: slot.discipline,
    location: slot.location,
    durationMin: slot.durationMin,
    kind,
  };
}

function pickChoice(offer, parse) {
  const options = offer?.options || [];
  if (!options.length) return { error: "expired" };
  let index = parse.choice;
  if (index == null && parse.intent === "choose") index = parse.choice;
  if (index == null && (parse.intent === "accept" || YES_RE.test(String(parse.time || "")))) {
    if (options.length === 1) index = 1;
    else return { askWhich: true };
  }
  const times = minutesFromParse(parse);
  if (index == null && times.length) {
    const hits = options
      .map((o, i) => ({ o, i }))
      .filter(({ o }) => times.includes(Number(o.slot)) && (!parse.date || o.date === parse.date));
    if (hits.length === 1) index = hits[0].i + 1;
  }
  if (index == null && parse.intent === "accept") {
    if (options.length === 1) index = 1;
    else return { askWhich: true };
  }
  if (index == null || index < 1 || index > options.length) return { askWhich: options.length > 1 };
  return { option: options[index - 1] };
}

/**
 * What to do with one client message. No side effects.
 * openOffer is the pending row ({status, expiresAt, options, request}) or null.
 * planCheck(slot) returns {ok, reason} using the same gates as the app.
 */
const COACH_TIME_AFTER = /^\s*(?:(?:on|this|next|at|around|for|today|tomorrow|sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)\s+)*\d{1,2}(?::\d{2})?(?:\s*(?:a\.?m\.?|p\.?m\.?))?/i;

/** Lowercase, with @ and spaces removed. Apostrophes drop so "Chris's" can match "Chris". */
export function compactCoachKey(value) {
  return String(value || "").toLowerCase().replace(/[@\s]/g, "").replace(/['’]/g, "");
}

function coachWordKeys(value) {
  const keys = [];
  for (const word of String(value || "").toLowerCase().split(/[^a-z0-9'’]+/)) {
    const key = compactCoachKey(word);
    if (!key || key === "coach" || key.length < 2) continue;
    keys.push(key);
  }
  return keys;
}

/** One entry per coach who has an offered slot. names are extra labels, never shown to a client. */
export function coachRoster(slots) {
  const byId = new Map();
  for (const slot of slots || []) {
    if (!slot?.trainerId) continue;
    const cur = byId.get(slot.trainerId) || { trainerId: slot.trainerId, coachName: "", names: [] };
    if (slot.coachName) cur.coachName = slot.coachName;
    if (Array.isArray(slot.names)) cur.names.push(...slot.names.filter(Boolean));
    byId.set(slot.trainerId, cur);
  }
  return [...byId.values()];
}

function coachTokens(text) {
  const raw = String(text || "");
  const re = /@?[A-Za-z][A-Za-z'’]*/g;
  const tokens = [];
  let m;
  while ((m = re.exec(raw))) {
    tokens.push({
      raw: m[0],
      key: compactCoachKey(m[0].replace(/^@+/, "")),
      at: m[0].startsWith("@"),
      possessive: /['’]s$/i.test(m[0]),
      end: m.index + m[0].length,
    });
  }
  return { raw, tokens };
}

/**
 * Coaches in [coaches] the text names. Titles match with @ and spaces ignored
 * ("@coachChris" and "Coach Chris"). A bare name matches when it is the whole
 * message, an @name, a possessive, after "with" or "coach", or right before a time.
 * Longest title wins, so Coach Christina beats Coach Chris when both titles are present.
 */
export function coachesNamedInText(text, coaches) {
  const identities = (coaches || []).filter((c) => c && c.trainerId).map((c) => ({
    trainerId: c.trainerId,
    coachName: c.coachName || "your coach",
    titleKey: compactCoachKey(c.coachName),
    nameKeys: [...new Set([...coachWordKeys(c.coachName), ...(c.names || []).flatMap(coachWordKeys)])],
  }));
  const { raw, tokens } = coachTokens(text);
  const compactText = compactCoachKey(raw);
  const hits = new Map();

  const titleHits = identities.filter((c) =>
    c.titleKey.startsWith("coach") && c.titleKey.length >= 7 && compactText.includes(c.titleKey)
  );
  for (const coach of titleHits) {
    const shorter = titleHits.some((other) =>
      other.trainerId !== coach.trainerId
      && other.titleKey.length > coach.titleKey.length
      && other.titleKey.startsWith(coach.titleKey)
    );
    if (!shorter) hits.set(coach.trainerId, coach);
  }

  const onlyName = tokens.filter((t) => t.key && t.key !== "coach").length === 1;
  tokens.forEach((token, i) => {
    if (!token.key || token.key === "coach") return;
    const prev = tokens[i - 1];
    const lead = prev && /^(with|coach|and|for)$/i.test(prev.key);
    const nearTime = COACH_TIME_AFTER.test(raw.slice(token.end));
    if (!(token.at || token.possessive || lead || nearTime || onlyName)) return;
    for (const coach of identities) {
      const matched = coach.nameKeys.includes(token.key) || coach.nameKeys.some((k) => token.key === `${k}s`);
      if (matched) hits.set(coach.trainerId, coach);
    }
  });

  return [...hits.values()].map((c) => ({ trainerId: c.trainerId, coachName: c.coachName }));
}

function mentionsFrom(working, roster) {
  const current = coachesNamedInText(working.text || "", roster);
  if (current.length) return current;
  return coachesNamedInText(working.priorText || "", roster);
}

function resolveNamedCoach(working, atTimeSlots, allSlots) {
  const atRoster = coachRoster(atTimeSlots);
  const roster = coachRoster(allSlots);
  const atHits = mentionsFrom(working, atRoster);
  if (atHits.length === 1) return { kind: "one", coach: atHits[0] };
  if (atHits.length > 1) return { kind: "ambiguous" };
  const allHits = mentionsFrom(working, roster);
  if (allHits.length === 1) return { kind: "missing", coach: allHits[0] };
  if (allHits.length > 1) return { kind: "ambiguous" };
  if (working.trainerId) {
    const carried = roster.find((c) => c.trainerId === working.trainerId);
    if (carried) {
      if (atRoster.some((c) => c.trainerId === carried.trainerId)) return { kind: "one", coach: carried };
      return { kind: "missing", coach: carried };
    }
  }
  if (working.coach) {
    const fromField = coachesNamedInText(working.coach, roster);
    if (fromField.length === 1) {
      const coach = fromField[0];
      if (atRoster.some((c) => c.trainerId === coach.trainerId)) return { kind: "one", coach };
      return { kind: "missing", coach };
    }
    if (fromField.length > 1) return { kind: "ambiguous" };
  }
  return { kind: "none" };
}

function namedCoachMiss({ coach, now, slots, minutes, date, sessionType, discipline }) {
  const minute = minutes[0];
  const anchor = date || upcomingDays(now, 0)[0]?.date;
  const targetMs = anchor && minute != null
    ? sessionStart(anchor, minute).getTime()
    : (now instanceof Date ? now.getTime() : new Date(now).getTime());
  const mine = (slots || []).filter((s) => s.trainerId === coach.trainerId);
  const alts = nearestAlternatives(targetMs, mine, {
    sessionType: sessionType || undefined,
    discipline: discipline || undefined,
  }).slice(0, 2);
  const reply = coachNotAtTimeReply(coach.coachName, alts);
  if (!alts.length) return { action: "reply", reply, reason: "coach_not_at_time", handled: true };
  const deadline = alts
    .map((s) => offerDeadline(now, s.date, s.slot, s.seats))
    .filter(Boolean)
    .sort((a, b) => a.getTime() - b.getTime())[0];
  if (!deadline) return { action: "reply", reply: coachNotAtTimeReply(coach.coachName, []), reason: "coach_not_at_time", handled: true };
  return {
    action: "offer",
    options: alts,
    reply,
    reason: "coach_not_at_time",
    handled: true,
    expiresAt: deadline.toISOString(),
    phase: "choose",
  };
}

/**
 * When a waiting question must close. Six hours from now, or the end of
 * the Los Angeles day they named, whichever is sooner.
 */
export function waitingQuestionDeadline(now, dateIso) {
  const at = now instanceof Date ? now : new Date(now);
  let ms = at.getTime() + CLARIFY_HOURS * 3600000;
  if (dateIso && /^\d{4}-\d{2}-\d{2}$/.test(String(dateIso))) {
    const end = sessionStart(addDaysIso(String(dateIso), 1), 0);
    if (end.getTime() < ms) ms = end.getTime();
  }
  return new Date(ms);
}

/** The previous message is a coach or the owner, and it is still recent. */
export function answeringStaff(prior, now, windowMs = ANSWERING_STAFF_MS) {
  if (!prior || prior.who === "auto") return false;
  if (prior.role !== "coach" && prior.role !== "owner") return false;
  const at = Date.parse(prior.createdAt || prior.created_at || "");
  if (!Number.isFinite(at)) return false;
  const t = now instanceof Date ? now.getTime() : new Date(now).getTime();
  const age = t - at;
  return age >= 0 && age <= windowMs;
}

/**
 * A booking request, not a bare yes. "Yes please" is not one. "Can I get
 * added for a 5pm session" and "book me Saturday" are.
 */
export function clearlyAsksToBook(text) {
  const body = stripSenderPrefix(text);
  if (BOOK_RE.test(body) || ASK_RE.test(body)) return true;
  if (/\b(get added|added for|schedule me)\b/i.test(body)) return true;
  if (/\bbook\b/i.test(body)) return true;
  return false;
}

/** A coach or the owner wrote to this client. Automatic notes do not count. */
export function staffTurnClosesWaitingQuestion(msg) {
  if (!msg) return false;
  const clientId = msg.clientId || msg.client_id || null;
  const senderId = msg.senderId || msg.sender_id || null;
  if (!clientId || !senderId) return false;
  if (String(msg.who || "") === "auto") return false;
  if (senderId === clientId) return false;
  return msg.role === "coach" || msg.role === "owner";
}

/** A coach or the owner inserted this booking. A client booking themselves does not. */
export function staffBookingClosesWaitingQuestion(booking) {
  if (!booking) return false;
  const clientId = booking.clientId || booking.client_id || null;
  if (!clientId) return false;
  if (booking.cancelled === true || booking.cancelledAt || booking.cancelled_at) return false;
  const role = booking.actorRole || booking.role;
  return role === "coach" || role === "owner";
}

/**
 * An open row should be closed. A saved deadline, the day they asked
 * about, or (for an old row that never got a deadline) six hours.
 */
export function openQuestionExpired(open, now) {
  if (!open || open.status !== "open") return false;
  const at = now instanceof Date ? now.getTime() : new Date(now).getTime();
  if (open.expiresAt && Date.parse(open.expiresAt) <= at) return true;
  const today = upcomingDays(now, 0)[0]?.date || "";
  const asked = open.request?.partial?.date || null;
  if (asked && today && asked < today) return true;
  if (!open.expiresAt && (open.createdAt || open.created_at)) {
    const created = Date.parse(open.createdAt || open.created_at);
    if (Number.isFinite(created) && at - created >= CLARIFY_HOURS * 3600000) return true;
  }
  return false;
}

/**
 * Stay quiet before any slot lookup. Returns an ignore decision, or null
 * when the message should be read as a booking. Uses the words in the
 * message, so a later model read cannot turn "yes" into a new request.
 */
export function earlyBookingQuiet({ parse, now, openOffer, priorTurn }) {
  const working = parse || { intent: "other" };
  const at = now instanceof Date ? now : new Date(now);
  const today = upcomingDays(at, 0)[0]?.date || "";
  const wasOpen = Boolean(openOffer && openOffer.status === "open");
  let offer = openOffer || null;
  if (wasOpen && openQuestionExpired(offer, at)) offer = { ...offer, status: "expired" };
  const text = String(working.text || "");
  if (answeringStaff(priorTurn, at) && !clearlyAsksToBook(text)) {
    return { action: "ignore", reason: "answering_coach", supersede: wasOpen };
  }
  const asked = offer?.request?.partial?.date || null;
  const askedPassed = Boolean(asked && today && asked < today);
  const fresh = (working.intent === "book" || working.intent === "ask_space") && (
    clearlyAsksToBook(text) || Boolean(working.date && today && working.date >= today)
  );
  if (askedPassed && !fresh) {
    return { action: "ignore", reason: "day_passed", supersede: wasOpen };
  }
  return null;
}

function stampClarify(result, now) {
  if (!result || result.action !== "clarify" || result.expiresAt) return result;
  const date = result.partial?.date || null;
  return { ...result, expiresAt: waitingQuestionDeadline(now, date).toISOString() };
}

function continueClarify(parse, openOffer) {
  const prev = openOffer?.request?.partial || {};
  const carries = Boolean(parse.date || parse.daypart || parse.time || parse.coach || parse.minutes != null || parse.hour12 != null);
  if (parse.terminal) return null;
  if (parse.intent === "other" && !carries) return null;
  const intent = parse.intent === "book" || parse.intent === "ask_space" ? parse.intent : (prev.intent || "book");
  const priorText = prev.priorText || (prev.text && prev.text !== parse.text ? prev.text : "");
  return {
    ...prev,
    intent,
    date: parse.date || prev.date || null,
    time: parse.time || prev.time || null,
    minutes: parse.minutes != null ? parse.minutes : (prev.minutes ?? null),
    hour12: parse.hour12 != null ? parse.hour12 : (prev.hour12 ?? null),
    minute: parse.minute != null ? parse.minute : (prev.minute ?? null),
    daypart: parse.daypart || prev.daypart || null,
    session_type: parse.session_type || prev.session_type || null,
    discipline: parse.discipline || prev.discipline || null,
    coach: parse.coach || prev.coach || null,
    trainerId: parse.trainerId || prev.trainerId || null,
    text: parse.text || "",
    priorText,
    ambiguity: parse.daypart ? (parse.ambiguity || []).filter((a) => a !== "ampm") : (parse.ambiguity || []),
    choice: null,
    source: parse.source,
    terminal: false,
  };
}

export function decideTextBooking({ parse, now, slots, openOffer, planCheck, hourlyCount, priorTurn }) {
  let working = parse || { intent: "other" };
  let followUp = false;
  const at = now instanceof Date ? now : new Date(now);
  const today = upcomingDays(at, 0)[0]?.date || "";
  const quiet = earlyBookingQuiet({ parse: working, now: at, openOffer, priorTurn });
  if (quiet) return quiet;
  if (openOffer && openOffer.status === "open" && openQuestionExpired(openOffer, at)) {
    openOffer = { ...openOffer, status: "expired" };
  }
  const asked = openOffer?.request?.partial?.date || null;
  if (asked && today && asked < today) openOffer = null;

  const clarifying = openOffer && openOffer.status === "open" && openOffer.request?.phase === "clarify";
  if (clarifying && working.intent !== "decline") {
    followUp = true;
    let merged = continueClarify(working, openOffer);
    if (!merged) {
      const hits = coachesNamedInText(working.text || "", coachRoster(slots));
      if (hits.length === 0) return { action: "ignore", reason: "still_unclear", supersede: true };
      const prev = openOffer?.request?.partial || {};
      merged = {
        ...prev,
        intent: prev.intent === "ask_space" ? "ask_space" : (prev.intent || "book"),
        coach: hits.length === 1 ? hits[0].coachName : null,
        trainerId: hits.length === 1 ? hits[0].trainerId : null,
        text: working.text || "",
        priorText: prev.priorText || prev.text || "",
        terminal: false,
        choice: null,
      };
    }
    working = merged;
  }

  if (followUp && working.date && today && working.date < today) {
    return { action: "ignore", reason: "day_passed", supersede: true };
  }

  const intent = working.intent || "other";
  const maybeClarify = (result) => {
    if (followUp) return { action: "ignore", reason: "still_unclear", supersede: true };
    return stampClarify({ ...result, partial: result.partial || working, handled: true }, at);
  };

  if (intent === "decline" && openOffer && openOffer.status === "open") {
    return { action: "decline", reply: DECLINED_REPLY, reason: "declined", handled: true };
  }

  if (openOffer && openOffer.status === "expired" && (intent === "accept" || intent === "choose" || intent === "decline")) {
    return { action: "reply", reply: EXPIRED_REPLY, reason: "expired" };
  }

  if (openOffer && openOffer.status === "open" && openOffer.request?.phase === "waitlist" && (intent === "accept" || intent === "choose")) {
    const slot = openOffer.options?.[0];
    if (!slot) return { action: "reply", reply: EXPIRED_REPLY, reason: "expired" };
    if (overHourlyLimit(hourlyCount)) return { action: "reply", reply: RATE_REPLY, reason: "rate_limit", handled: true };
    return { action: "join_waitlist", slot, reply: null, reason: "waitlist" };
  }

  if (!clarifying && openOffer && openOffer.status === "open" && (intent === "accept" || intent === "choose" || (intent === "book" && working.choice))) {
    const picked = pickChoice(openOffer, working);
    if (picked.askWhich) return { action: "reply", reply: whichReply(), reason: "which", handled: true };
    if (!picked.option) return { action: "reply", reply: whichReply(), reason: "which", handled: true };
    const live = (slots || []).find((s) =>
      s.trainerId === picked.option.trainerId && s.date === picked.option.date && Number(s.slot) === Number(picked.option.slot)
    );
    if (!live) return { action: "reply", reply: GONE_REPLY, reason: "gone", handled: true };
    return actOnSlot(live, "book", { now, slots, planCheck, hourlyCount, openOffer });
  }

  if (intent === "other" || intent === "accept" || intent === "choose" || intent === "decline") {
    return { action: "ignore", reason: intent === "other" ? "other" : "other" };
  }

  if (overHourlyLimit(hourlyCount)) {
    return { action: "reply", reply: RATE_REPLY, reason: "rate_limit", handled: true };
  }

  const minutes = minutesFromParse(working);
  const roster = coachRoster(slots);
  const early = mentionsFrom(working, roster);
  let focusId = early.length === 1 ? early[0].trainerId : (early.length === 0 ? (working.trainerId || null) : null);
  if (!focusId && early.length === 0 && working.coach) {
    const fromField = coachesNamedInText(working.coach, roster);
    if (fromField.length === 1) focusId = fromField[0].trainerId;
  }
  if (focusId) {
    const focused = coachRoster(slots).find((c) => c.trainerId === focusId);
    working = { ...working, trainerId: focusId, coach: focused?.coachName || working.coach || null };
  }

  let pool = (slots || []).filter((s) => typeMatches(s, working));
  if (focusId) pool = pool.filter((s) => s.trainerId === focusId);
  if (working.date) pool = pool.filter((s) => s.date === working.date);
  if (minutes.length) pool = pool.filter((s) => minutes.includes(Number(s.slot)));

  if ((intent === "book" || intent === "ask_space") && !working.date && !minutes.length) {
    return maybeClarify({ action: "clarify", reply: CLARIFY_DAY_REPLY, reason: "day", phase: "clarify" });
  }

  if (!minutes.length && (intent === "book" || intent === "ask_space")) {
    return maybeClarify({ action: "clarify", reply: CLARIFY_DAY_REPLY, reason: "day", phase: "clarify" });
  }

  const askAmpm = () => maybeClarify({ action: "clarify", reply: CLARIFY_AMPM_REPLY, reason: "ampm", phase: "clarify" });

  if (working.date && minutes.length && pool.length === 0 && !(focusId && minutes.length > 1)) {
    if (focusId) {
      const otherType = (slots || []).filter((s) =>
        s.trainerId === focusId && s.date === working.date && minutes.includes(Number(s.slot))
      );
      if (otherType.length) return { action: "reply", reply: WRONG_TYPE_REPLY, reason: "wrong_type", handled: true };
      const coach = coachRoster(slots).find((c) => c.trainerId === focusId);
      return namedCoachMiss({ coach, now, slots, minutes, date: working.date, sessionType: working.session_type, discipline: working.discipline });
    }
    const anyType = (slots || []).filter((s) => s.date === working.date && minutes.includes(Number(s.slot)));
    if (anyType.length === 0) return { action: "reply", reply: NOT_OFFERED_REPLY, reason: "not_offered", handled: true };
    return { action: "reply", reply: WRONG_TYPE_REPLY, reason: "wrong_type", handled: true };
  }

  if (!working.date && minutes.length) {
    const days = [...new Set(pool.map((s) => s.date))];
    if (days.length === 0) {
      if (focusId && minutes.length > 1) return askAmpm();
      if (focusId) {
        const coach = coachRoster(slots).find((c) => c.trainerId === focusId);
        return namedCoachMiss({ coach, now, slots, minutes, date: working.date, sessionType: working.session_type, discipline: working.discipline });
      }
      return { action: "reply", reply: NOT_OFFERED_REPLY, reason: "not_offered", handled: true };
    }
    if (days.length > 1) return maybeClarify({ action: "clarify", reply: CLARIFY_DAY_REPLY, reason: "day", phase: "clarify" });
    working = { ...working, date: days[0] };
    pool = pool.filter((s) => s.date === days[0]);
  }

  if (minutes.length > 1) {
    const offered = [...new Set(pool.map((s) => s.slot))];
    if (offered.length > 1) return askAmpm();
    if (offered.length === 1) {
      pool = pool.filter((s) => Number(s.slot) === Number(offered[0]));
      working = { ...working, minutes: offered[0] };
    } else if (focusId) {
      const coach = coachRoster(slots).find((c) => c.trainerId === focusId);
      return namedCoachMiss({
        coach,
        now,
        slots,
        minutes: [minutes[minutes.length - 1]],
        date: working.date,
        sessionType: working.session_type,
        discipline: working.discipline,
      });
    }
  }

  const atTime = (slots || []).filter((s) =>
    typeMatches(s, working)
    && (!working.date || s.date === working.date)
    && minutes.includes(Number(s.slot))
  );
  const named = resolveNamedCoach(working, atTime, slots);
  const mode = intent === "ask_space" ? "ask_space" : "book";

  if (named.kind === "ambiguous") {
    const names = [...new Set(atTime.map((s) => s.coachName).filter(Boolean))];
    return stampClarify({
      action: "clarify",
      reply: clarifyCoachReply(names),
      reason: "coach",
      phase: "clarify",
      partial: { ...working, coach: null, trainerId: null },
      handled: true,
    }, at);
  }

  if (named.kind === "missing") {
    return namedCoachMiss({
      coach: named.coach,
      now,
      slots,
      minutes: minutes.length === 1 ? minutes : [minutes[minutes.length - 1]],
      date: working.date,
      sessionType: working.session_type,
      discipline: working.discipline,
    });
  }

  if (named.kind === "one") {
    const theirs = atTime.filter((s) => s.trainerId === named.coach.trainerId);
    if (theirs.length === 0) {
      return namedCoachMiss({
        coach: named.coach,
        now,
        slots,
        minutes: minutes.length === 1 ? minutes : [minutes[minutes.length - 1]],
        date: working.date,
        sessionType: working.session_type,
        discipline: working.discipline,
      });
    }
    working = { ...working, trainerId: named.coach.trainerId, coach: named.coach.coachName };
    return actOnSlot(theirs[0], mode, { now, slots, planCheck, hourlyCount });
  }

  const coaches = [...new Set(atTime.map((s) => s.trainerId))];
  if (coaches.length > 1) {
    const names = coaches.map((id) => atTime.find((s) => s.trainerId === id)?.coachName).filter(Boolean);
    return stampClarify({
      action: "clarify",
      reply: clarifyCoachReply(names),
      reason: "coach",
      phase: "clarify",
      partial: working,
      handled: true,
    }, at);
  }

  if (atTime.length === 0) return { action: "reply", reply: NOT_OFFERED_REPLY, reason: "not_offered", handled: true };

  return actOnSlot(atTime[0], mode, { now, slots, planCheck, hourlyCount });
}

function actOnSlot(slot, mode, { now, slots, planCheck, hourlyCount }) {
  if (overHourlyLimit(hourlyCount)) {
    return { action: "reply", reply: RATE_REPLY, reason: "rate_limit", handled: true };
  }
  if (slot.horizon || pastHorizon(now, slot.date, slot.slot)) {
    return { action: "reply", reply: HORIZON_REPLY, reason: "horizon", handled: true };
  }
  if (slot.cutoff || insideCutoff(now, slot.date, slot.slot, slot.seats)) {
    return {
      action: "forward",
      slot,
      reply: forwardReply(slot.coachName),
      reason: "cutoff",
      handled: true,
    };
  }
  if (slot.duplicate) return { action: "reply", reply: DUPLICATE_REPLY, reason: "duplicate", handled: true };

  const plan = typeof planCheck === "function" ? planCheck(slot) : { ok: true };
  if (plan && plan.ok === false) {
    return { action: "reply", reply: replyForReason(plan.reason, slot), reason: plan.reason, handled: true };
  }

  if (slot.full || slot.queued || !slot.bookable) {
    const targetMs = sessionStart(slot.date, slot.slot).getTime();
    const alts = nearestAlternatives(targetMs, slots, {
      sessionType: slot.sessionType,
      discipline: slot.discipline,
    }).filter((s) => s.trainerId !== slot.trainerId || s.date !== slot.date || s.slot !== slot.slot);
    if (alts.length) {
      const deadline = alts
        .map((s) => offerDeadline(now, s.date, s.slot, s.seats))
        .filter(Boolean)
        .sort((a, b) => a.getTime() - b.getTime())[0];
      if (!deadline) {
        return { action: "forward", slot, reply: forwardReply(slot.coachName), reason: "cutoff", handled: true };
      }
      return {
        action: "offer",
        slot,
        options: alts.slice(0, 2),
        reply: fullReply(alts.slice(0, 2)),
        reason: "full",
        handled: true,
        expiresAt: deadline.toISOString(),
        phase: "choose",
      };
    }
    const deadline = offerDeadline(now, slot.date, slot.slot, slot.seats || 1);
    if (!deadline) {
      return { action: "forward", slot, reply: forwardReply(slot.coachName), reason: "cutoff", handled: true };
    }
    return {
      action: "offer_waitlist",
      slot,
      options: [slot],
      reply: waitlistReply(slot),
      reason: "waitlist",
      handled: true,
      expiresAt: deadline.toISOString(),
      phase: "waitlist",
    };
  }

  if (mode === "ask_space") {
    const deadline = offerDeadline(now, slot.date, slot.slot, slot.seats);
    if (!deadline) {
      return { action: "forward", slot, reply: forwardReply(slot.coachName), reason: "cutoff", handled: true };
    }
    return {
      action: "offer",
      slot,
      options: [slot],
      reply: spaceReply({ when: formatWhen(slot.date, slot.slot), coach: slot.coachName, location: slot.location }),
      reason: "space",
      handled: true,
      expiresAt: deadline.toISOString(),
      phase: "confirm",
    };
  }

  return { action: "book", slot, reply: null, reason: "book", handled: true };
}

/**
 * Plan choice the way canBookOffering does it, minus the in-app lead time
 * (text booking uses cutoffHours instead). Memberships before packages.
 * A null allowance means the plan has no session cap (the database treats
 * that as unlimited). A number is a hard cap: used must be strictly less.
 */
export function choosePlan({
  plans,
  sessionType,
  membershipCancelsAt,
  date,
  usedByPlanId = {},
  allowanceByPlanId = {},
  restricted = false,
  frozen = false,
  waiverOk = true,
  duplicate = false,
  isStaff = false,
}) {
  if (duplicate) return { ok: false, reason: "duplicate" };
  if (isStaff) return { ok: true, planId: null, reason: null };
  if (restricted) return { ok: false, reason: "restricted" };
  if (frozen) return { ok: false, reason: "frozen" };
  if (!waiverOk) return { ok: false, reason: "waiver" };
  const held = Array.isArray(plans) ? plans : [];
  if (held.length === 0) return { ok: false, reason: "no_plan" };
  const membershipEnded = membershipCancelsAt && String(date) > String(membershipCancelsAt);
  const covering = held.filter((p) => sessionType === "large-group" || (p.allowedTypes || []).includes(sessionType));
  if (covering.length === 0) return { ok: false, reason: "wrong_type" };
  let sawEnded = false;
  for (const plan of covering) {
    if (plan.kind === "membership" && membershipEnded) {
      sawEnded = true;
      continue;
    }
    const allowance = allowanceByPlanId[plan.id];
    const used = Number(usedByPlanId[plan.id] || 0);
    if (allowance == null) return { ok: true, planId: plan.id, reason: null, sessionsLeft: null };
    if (used < Number(allowance)) {
      return { ok: true, planId: plan.id, reason: null, sessionsLeft: Number(allowance) - used - 1 };
    }
  }
  if (sawEnded && covering.every((p) => p.kind === "membership")) {
    return { ok: false, reason: "membership_ending" };
  }
  return { ok: false, reason: "no_sessions" };
}

/**
 * The in-app gate, including minBookingLeadHours, so a parity test can
 * compare it with the text cutoff. Mirrors canBookOffering's branches.
 */
export function canBookOfferingRules({
  hoursAway,
  minBookingLeadHours = 2,
  maxBookingHorizonDays = TEXT_BOOKING_HORIZON_DAYS,
  duplicate = false,
  isStaff = false,
  plans = [],
  sessionType,
  membershipCancelsAt,
  date,
  usedByPlanId,
  allowanceByPlanId,
  restricted = false,
  frozen = false,
}) {
  if (hoursAway < minBookingLeadHours) return { ok: false, reason: "lead-time" };
  if (hoursAway > maxBookingHorizonDays * 24) return { ok: false, reason: "horizon" };
  return choosePlan({
    plans,
    sessionType,
    membershipCancelsAt,
    date,
    usedByPlanId,
    allowanceByPlanId,
    restricted,
    frozen,
    waiverOk: true,
    duplicate,
    isStaff,
  });
}

export function reasonReply(reason, slot) {
  return replyForReason(reason, slot);
}

export { businessText, offerPayload };
