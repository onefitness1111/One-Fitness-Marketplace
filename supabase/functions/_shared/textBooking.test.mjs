import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { mentionsAi } from "./aiWords.mjs";
import {
  CLARIFY_AMPM_REPLY,
  CUTOFF_EMPTY_HOURS,
  CUTOFF_OCCUPIED_HOURS,
  bookedReply,
  buildOfferedSlots,
  canBookOfferingRules,
  choosePlan,
  cutoffHours,
  decideTextBooking,
  formatWhen,
  hoursUntilSession,
  insideCutoff,
  nearestAlternatives,
  offerDeadline,
  parseRegex,
  prefilter,
  smsReplyAllowed,
  templateHasBannedWord,
  templateSamples,
  zonedWallTime,
} from "./textBooking.mjs";

const NOW = new Date("2026-12-01T18:00:00Z"); // 10:00 AM Pacific

function slot(overrides = {}) {
  return {
    trainerId: "coach-1",
    coachName: "Coach Chris",
    date: "2026-12-12",
    slot: 17 * 60,
    sessionType: "semi-private",
    discipline: "boxing",
    location: "Burbank",
    durationMin: 60,
    seats: 0,
    cap: 4,
    queued: false,
    cutoff: false,
    horizon: false,
    overlap: false,
    duplicate: false,
    full: false,
    bookable: true,
    ...overrides,
  };
}

test("prefilter catches times, booking words, and an open offer", () => {
  assert.equal(prefilter("book me at 5", false), true);
  assert.equal(prefilter("is there space at 5pm?", false), true);
  assert.equal(prefilter("put me in the 6:30 class", false), true);
  assert.equal(prefilter("thanks, see you then", false), false);
  assert.equal(prefilter("thanks", true), true);
});

test("regex reads 5pm, today, tomorrow, yes, no, and a bare number", () => {
  const saturday = parseRegex("book me Saturday at 5pm", NOW);
  assert.equal(saturday.intent, "book");
  assert.equal(saturday.date, "2026-12-05");
  assert.equal(saturday.minutes, 17 * 60);

  const ask = parseRegex("is there space tomorrow at 6:30pm?", NOW);
  assert.equal(ask.intent, "ask_space");
  assert.equal(ask.date, "2026-12-02");
  assert.equal(ask.minutes, 18 * 60 + 30);

  assert.equal(parseRegex("YES", NOW).intent, "accept");
  assert.equal(parseRegex("nope", NOW).intent, "decline");
  assert.equal(parseRegex("2", NOW).choice, 2);
  assert.equal(parseRegex("the first one", NOW).choice, 1);

  const bare = parseRegex("book me at 5", NOW);
  assert.equal(bare.hour12, 5);
  assert.equal(bare.minutes, null);
  assert.ok(bare.ambiguity.includes("ampm"));

  assert.equal(parseRegex("cancel my 5pm", NOW).intent, "other");
  assert.equal(parseRegex("cancel my 5pm", NOW).terminal, true);
  assert.equal(parseRegex("can I get a refund", NOW).intent, "other");
});

test("a bare hour uses the only offered match, otherwise asks AM or PM", () => {
  const pm = slot({ date: "2026-12-05" });
  const parsed = parseRegex("book me Saturday at 5", NOW);
  const onlyPm = decideTextBooking({ parse: parsed, now: NOW, slots: [pm], hourlyCount: 0 });
  assert.equal(onlyPm.action, "book");
  assert.equal(onlyPm.slot.slot, 17 * 60);

  const both = decideTextBooking({
    parse: parsed,
    now: NOW,
    slots: [pm, slot({ date: "2026-12-05", slot: 5 * 60 })],
    hourlyCount: 0,
  });
  assert.equal(both.action, "clarify");
  assert.equal(both.reply, CLARIFY_AMPM_REPLY);
});

test("book me books, is there space asks, and a second unclear text stops", () => {
  const open = slot({ date: "2026-12-05" });
  const book = decideTextBooking({
    parse: parseRegex("put me in Saturday at 5pm", NOW),
    now: NOW,
    slots: [open],
    hourlyCount: 0,
  });
  assert.equal(book.action, "book");

  const ask = decideTextBooking({
    parse: parseRegex("is there space Saturday at 5pm?", NOW),
    now: NOW,
    slots: [open],
    hourlyCount: 0,
  });
  assert.equal(ask.action, "offer");
  assert.match(ask.reply, /Reply YES to book/);

  const again = decideTextBooking({
    parse: parseRegex("huh", NOW),
    now: NOW,
    slots: [open],
    openOffer: { status: "open", request: { phase: "clarify", partial: book.partial || {} }, options: [] },
    hourlyCount: 0,
  });
  assert.equal(again.action, "ignore");
  assert.equal(again.supersede, true);
});

test("cutoff is 2h when the session has people and 4h when it is empty", () => {
  assert.equal(cutoffHours(0), CUTOFF_EMPTY_HOURS);
  assert.equal(cutoffHours(3), CUTOFF_OCCUPIED_HOURS);
  const start = "2026-12-05";
  const at = zonedWallTime("America/Los_Angeles", 2026, 12, 5, 17, 0);
  const threeHours = new Date(at.getTime() - 3 * 3600000);
  const fiveHours = new Date(at.getTime() - 5 * 3600000);
  const ninety = new Date(at.getTime() - 90 * 60000);
  assert.equal(insideCutoff(threeHours, start, 17 * 60, 0), true);
  assert.equal(insideCutoff(threeHours, start, 17 * 60, 2), false);
  assert.equal(insideCutoff(fiveHours, start, 17 * 60, 0), false);
  assert.equal(insideCutoff(ninety, start, 17 * 60, 2), true);

  const emptyClose = slot({ date: start, seats: 0, cutoff: true, bookable: false });
  const forwarded = decideTextBooking({
    parse: { intent: "book", date: start, minutes: 17 * 60, ambiguity: [], terminal: false },
    now: threeHours,
    slots: [emptyClose],
    hourlyCount: 0,
  });
  assert.equal(forwarded.action, "forward");
  assert.match(forwarded.reply, /Coach Chris/);
  assert.doesNotMatch(forwarded.reply, /booked/i);

  const occupied = slot({ date: start, seats: 2, cutoff: false, bookable: true });
  const allowed = decideTextBooking({
    parse: { intent: "book", date: start, minutes: 17 * 60, ambiguity: [], terminal: false },
    now: threeHours,
    slots: [occupied],
    hourlyCount: 0,
  });
  assert.equal(allowed.action, "book");
});

test("an offer lasts at most 2 hours and never past the cutoff", () => {
  const start = zonedWallTime("America/Los_Angeles", 2026, 12, 5, 17, 0);
  const now = new Date(start.getTime() - 10 * 3600000);
  const deadline = offerDeadline(now, "2026-12-05", 17 * 60, 0);
  assert.ok(deadline);
  assert.ok(deadline.getTime() <= now.getTime() + 2 * 3600000);
  assert.ok(deadline.getTime() <= start.getTime() - CUTOFF_EMPTY_HOURS * 3600000);
  const tight = new Date(start.getTime() - (CUTOFF_EMPTY_HOURS * 3600000 + 30 * 60000));
  const short = offerDeadline(tight, "2026-12-05", 17 * 60, 0);
  assert.ok(short);
  assert.ok(short.getTime() <= start.getTime() - CUTOFF_EMPTY_HOURS * 3600000);
  assert.equal(offerDeadline(new Date(start.getTime() - 30 * 60000), "2026-12-05", 17 * 60, 0), null);
});

test("nearest open slots are the one before and the one after, any coach", () => {
  const target = zonedWallTime("America/Los_Angeles", 2026, 12, 5, 17, 0).getTime();
  const slots = [
    slot({ date: "2026-12-05", slot: 15 * 60, bookable: true, trainerId: "a", coachName: "Coach A" }),
    slot({ date: "2026-12-05", slot: 16 * 60, bookable: true, trainerId: "b", coachName: "Coach B" }),
    slot({ date: "2026-12-05", slot: 17 * 60, bookable: false, full: true }),
    slot({ date: "2026-12-05", slot: 19 * 60, bookable: true, trainerId: "c", coachName: "Coach C" }),
    slot({ date: "2026-12-05", slot: 20 * 60, bookable: true }),
  ];
  const alts = nearestAlternatives(target, slots, { sessionType: "semi-private", discipline: "boxing" });
  assert.equal(alts.length, 2);
  assert.equal(alts[0].slot, 16 * 60);
  assert.equal(alts[0].trainerId, "b");
  assert.equal(alts[1].slot, 19 * 60);

  const full = slot({ date: "2026-12-05", full: true, bookable: false, seats: 4 });
  const decision = decideTextBooking({
    parse: { intent: "book", date: "2026-12-05", minutes: 17 * 60, ambiguity: [], terminal: false },
    now: NOW,
    slots: [full, ...slots.filter((s) => s.slot !== 17 * 60)],
    hourlyCount: 0,
  });
  assert.equal(decision.action, "offer");
  assert.equal(decision.options.length, 2);
  assert.match(decision.reply, /Reply 1/);
});

test("nothing open near the time offers the waitlist, and YES joins it", () => {
  const full = slot({ date: "2026-12-05", full: true, bookable: false, queued: true, seats: 4 });
  const offer = decideTextBooking({
    parse: parseRegex("book me Saturday at 5pm", NOW),
    now: NOW,
    slots: [full],
    hourlyCount: 0,
  });
  assert.equal(offer.action, "offer_waitlist");
  assert.match(offer.reply, /waitlist/i);
  const yes = decideTextBooking({
    parse: parseRegex("YES", NOW),
    now: NOW,
    slots: [full],
    openOffer: { status: "open", request: { phase: "waitlist" }, options: [full], expiresAt: new Date(NOW.getTime() + 3600000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(yes.action, "join_waitlist");
});

test("YES with two open options asks which, a number picks one, NO declines", () => {
  const options = [slot({ date: "2026-12-05", slot: 16 * 60 }), slot({ date: "2026-12-05", slot: 18 * 60 })];
  const offer = {
    status: "open",
    request: { phase: "choose" },
    options,
    expiresAt: new Date(NOW.getTime() + 3600000).toISOString(),
  };
  const yes = decideTextBooking({ parse: parseRegex("yes", NOW), now: NOW, slots: options, openOffer: offer, hourlyCount: 0 });
  assert.equal(yes.reason, "which");
  const pick = decideTextBooking({ parse: parseRegex("2", NOW), now: NOW, slots: options, openOffer: offer, hourlyCount: 0 });
  assert.equal(pick.action, "book");
  assert.equal(pick.slot.slot, 18 * 60);
  const no = decideTextBooking({ parse: parseRegex("NO", NOW), now: NOW, slots: options, openOffer: offer, hourlyCount: 0 });
  assert.equal(no.action, "decline");
});

test("DST: 1:00 AM PST to 5:00 AM PDT on the spring-forward morning is 3 hours", () => {
  const now = zonedWallTime("America/Los_Angeles", 2026, 3, 8, 1, 0);
  const hours = hoursUntilSession(now, "2026-03-08", 5 * 60);
  assert.ok(Math.abs(hours - 3) < 0.02, `expected 3 real hours, got ${hours}`);
  assert.equal(insideCutoff(now, "2026-03-08", 5 * 60, 0), true);
  assert.equal(insideCutoff(now, "2026-03-08", 5 * 60, 1), false);

  const fall = zonedWallTime("America/Los_Angeles", 2026, 11, 1, 12, 0);
  const fallHours = hoursUntilSession(fall, "2026-11-01", 17 * 60);
  assert.ok(Math.abs(fallHours - 5) < 0.02, `expected 5 hours after the clock falls back, got ${fallHours}`);
});

test("confirmation copy matches the sentence the owner asked for", () => {
  const when = formatWhen("2026-12-12", 17 * 60);
  assert.equal(when, "Sat, Dec 12 at 5:00 PM");
  const line = bookedReply({ when, coach: "Coach Chris", location: "Burbank", sessionsLeft: 3 });
  assert.equal(
    line,
    "You're booked for Sat, Dec 12 at 5:00 PM with Coach Chris at Burbank. You have 3 sessions left. See you there!",
  );
});

test("every template is free of AI words, and of a phone or email", () => {
  for (const line of templateSamples()) {
    assert.equal(mentionsAi(line), false, line);
    assert.equal(templateHasBannedWord(line), false, line);
    assert.doesNotMatch(line, /@/);
    assert.doesNotMatch(line, /\b\d{3}[-.)\s]\d{3}[-.)\s]\d{4}\b/);
  }
});

test("direct replies ignore quiet hours, consent skips do not", () => {
  assert.equal(smsReplyAllowed("send"), true);
  assert.equal(smsReplyAllowed("defer"), true);
  assert.equal(smsReplyAllowed("skip: not opted in"), false);
  assert.equal(smsReplyAllowed("skip: replied STOP"), false);
});

test("plan choice matches canBookOffering, and text cutoff replaces the lead time", () => {
  const plans = [
    { id: "mem", kind: "membership", allowedTypes: ["semi-private"] },
    { id: "pkg", kind: "package", allowedTypes: ["semi-private", "one-on-one"] },
  ];
  const base = {
    plans,
    sessionType: "semi-private",
    date: "2026-12-12",
    usedByPlanId: { mem: 1, pkg: 0 },
    allowanceByPlanId: { mem: 8, pkg: 4 },
  };
  assert.deepEqual(choosePlan(base).planId, "mem");
  assert.equal(choosePlan({ ...base, usedByPlanId: { mem: 8, pkg: 0 } }).planId, "pkg");
  assert.equal(choosePlan({ ...base, usedByPlanId: { mem: 8, pkg: 4 } }).reason, "no_sessions");
  assert.equal(choosePlan({ ...base, plans: [], }).reason, "no_plan");
  assert.equal(choosePlan({ ...base, sessionType: "one-on-one", usedByPlanId: { mem: 0, pkg: 0 } }).planId, "pkg");
  assert.equal(choosePlan({ ...base, sessionType: "large-group" }).planId, "mem");
  assert.equal(
    choosePlan({ ...base, membershipCancelsAt: "2026-12-01", usedByPlanId: { mem: 0, pkg: 1 } }).planId,
    "pkg",
  );
  assert.equal(choosePlan({ ...base, restricted: true }).reason, "restricted");
  assert.equal(choosePlan({ ...base, frozen: true }).reason, "frozen");
  assert.equal(choosePlan({ ...base, duplicate: true }).reason, "duplicate");
  assert.equal(choosePlan({ ...base, waiverOk: false }).reason, "waiver");

  assert.equal(canBookOfferingRules({ ...base, hoursAway: 1, minBookingLeadHours: 24 }).reason, "lead-time");
  assert.equal(canBookOfferingRules({ ...base, hoursAway: 3, minBookingLeadHours: 2 }).planId, "mem");
  assert.equal(canBookOfferingRules({ ...base, hoursAway: 24 * 40, maxBookingHorizonDays: 30 }).reason, "horizon");
  assert.equal(canBookOfferingRules({ ...base, hoursAway: 10, duplicate: true }).reason, "duplicate");
  assert.equal(canBookOfferingRules({ ...base, hoursAway: 10, plans: [] }).reason, "no_plan");
});

test("weekly pattern, one-off, catalog, unavailability, and blocked time", () => {
  const trainers = [{
    id: "coach-1",
    coachName: "Coach Chris",
    availability: [{
      sessionType: "semi-private",
      discipline: "boxing",
      durationMin: 60,
      locationName: "Burbank",
      byDay: { 6: [17 * 60] },
      dates: { "2026-12-06": [9 * 60] },
    }, {
      sessionType: "assessment-call",
      discipline: "boxing",
      byDay: { 0: [10 * 60] },
    }],
    unavailability: [{ startDate: "2026-12-19", endDate: "2026-12-19", allDay: true }],
  }];
  const slots = buildOfferedSlots({
    trainers,
    blocked: [{ trainerId: "coach-1", date: "2026-12-12", allDay: false, startMin: 16 * 60, endMin: 18 * 60 }],
    catalog: { sessionTypes: ["semi-private"], disciplines: ["boxing"] },
    fromDate: "2026-12-01",
    days: 30,
  });
  assert.ok(slots.some((s) => s.date === "2026-12-06" && s.slot === 9 * 60));
  assert.ok(!slots.some((s) => s.date === "2026-12-12"));
  assert.ok(!slots.some((s) => s.date === "2026-12-19"));
  assert.ok(!slots.some((s) => s.sessionType === "assessment-call"));
  assert.ok(slots.some((s) => s.date === "2026-12-05" && s.slot === 17 * 60));
});

test("this path never reads a coach assignment", () => {
  const sql = readFileSync(new URL("../../migrations/20261211120000_text_booking.sql", import.meta.url), "utf8");
  const js = readFileSync(new URL("./textBooking.mjs", import.meta.url), "utf8");
  assert.doesNotMatch(sql, /primary_trainer_id/);
  assert.doesNotMatch(js, /primary_trainer_id/);
  assert.doesNotMatch(sql, /stripe/i);
});
