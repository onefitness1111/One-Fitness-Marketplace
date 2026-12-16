import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { mentionsAi } from "./aiWords.mjs";
import {
  ANSWERING_STAFF_MS,
  CLARIFY_AMPM_REPLY,
  CLARIFY_HOURS,
  CUTOFF_EMPTY_HOURS,
  CUTOFF_OCCUPIED_HOURS,
  EXPIRED_REPLY,
  NOT_OFFERED_REPLY,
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
  answeringStaff,
  bookingReplyRow,
  clearlyAsksToBook,
  earlyBookingQuiet,
  messageCameBySms,
  openQuestionExpired,
  parseRegex,
  prefilter,
  smsReplyAllowed,
  staffBookingClosesWaitingQuestion,
  staffTurnClosesWaitingQuestion,
  waitingQuestionDeadline,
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

test("a named coach is used, and an unnamed time still asks", () => {
  const day = "2026-12-05";
  const chris = slot({ trainerId: "chris", coachName: "Coach Chris", date: day, names: ["Chris McCarthy"] });
  const will = slot({ trainerId: "will", coachName: "Coach Will", date: day, names: ["William Campbell"] });
  const both = [chris, will];
  const book = (text) => decideTextBooking({
    parse: parseRegex(text, NOW),
    now: NOW,
    slots: both,
    hourlyCount: 0,
  });

  for (const text of [
    "@coachChris can I book a session Saturday at 5 PM",
    "@CoachWill Saturday at 5 PM",
    "with Coach Chris Saturday at 5pm",
    "Chris's 5pm Saturday",
    "Will Saturday at 5 PM",
  ]) {
    const decision = book(text);
    assert.equal(decision.action, "book", text);
    const want = /will/i.test(text) ? "will" : "chris";
    assert.equal(decision.slot.trainerId, want, text);
  }

  const unnamed = book("Can I get added for a 5pm session Saturday?");
  assert.equal(unnamed.action, "clarify");
  assert.equal(unnamed.reason, "coach");
  assert.match(unnamed.reply, /Which coach/);

  const englishWill = book("I will book Saturday at 5pm");
  assert.equal(englishWill.action, "clarify");
  assert.equal(englishWill.reason, "coach");
});

test("a named coach with no session at that time is offered their nearest times", () => {
  const day = "2026-12-05";
  const chrisEarly = slot({ trainerId: "chris", coachName: "Coach Chris", date: day, slot: 15 * 60 });
  const chrisLate = slot({ trainerId: "chris", coachName: "Coach Chris", date: day, slot: 19 * 60 });
  const will = slot({ trainerId: "will", coachName: "Coach Will", date: day, slot: 17 * 60 });
  const decision = decideTextBooking({
    parse: parseRegex("with Coach Chris Saturday at 5pm", NOW),
    now: NOW,
    slots: [chrisEarly, chrisLate, will],
    hourlyCount: 0,
  });
  assert.equal(decision.action, "offer");
  assert.equal(decision.reason, "coach_not_at_time");
  assert.match(decision.reply, /Coach Chris doesn't have a session at that time/);
  assert.equal(decision.options.length, 2);
  assert.ok(decision.options.every((o) => o.trainerId === "chris"));
  assert.equal(decision.options[0].slot, 15 * 60);
  assert.equal(decision.options[1].slot, 19 * 60);
  assert.doesNotMatch(decision.reply, /William|McCarthy/);
});

test("an ambiguous coach name asks the existing question", () => {
  const day = "2026-12-05";
  const slots = [
    slot({ trainerId: "chris", coachName: "Coach Chris", date: day }),
    slot({ trainerId: "cj", coachName: "Coach CJ", date: day, names: ["Chris"] }),
  ];
  const decision = decideTextBooking({
    parse: parseRegex("Chris's Saturday at 5pm", NOW),
    now: NOW,
    slots,
    hourlyCount: 0,
  });
  assert.equal(decision.action, "clarify");
  assert.equal(decision.reason, "coach");
  assert.match(decision.reply, /Which coach/);
});

test("the coach question stays open for the next message, from the app or by text", () => {
  const day = "2026-12-05";
  const chris = slot({ trainerId: "chris", coachName: "Coach Chris", date: day });
  const will = slot({ trainerId: "will", coachName: "Coach Will", date: day });
  const first = decideTextBooking({
    parse: parseRegex("Can I get added for a 5pm session Saturday?", NOW),
    now: NOW,
    slots: [chris, will],
    hourlyCount: 0,
  });
  assert.equal(first.action, "clarify");
  assert.equal(first.phase, "clarify");
  const offer = {
    status: "open",
    request: { phase: "clarify", partial: first.partial },
    options: [],
    expiresAt: new Date(NOW.getTime() + 3600000).toISOString(),
  };
  const ownerId = "owner-1";
  const clientId = "client-1";
  for (const origin of ["app", "sms"]) {
    const answer = decideTextBooking({
      parse: parseRegex("Chris", NOW),
      now: NOW,
      slots: [chris, will],
      openOffer: offer,
      hourlyCount: 0,
    });
    assert.equal(answer.action, "book", origin);
    assert.equal(answer.slot.trainerId, "chris", origin);
    const row = bookingReplyRow({
      clientId,
      trainerId: null,
      routedTo: "business",
      senderId: ownerId,
      reply: first.reply,
    });
    assert.equal(row.sender_id, ownerId);
    assert.notEqual(row.sender_id, clientId);
    assert.notEqual(row.who, "client");
    assert.equal(row.who, "auto");
    assert.equal(row.channel, "auto");
    assert.match(row.body, /^ONE Fitness Marketplace: /);
    assert.equal(messageCameBySms({
      origin_channel: origin,
      channel: origin === "sms" ? "sms" : "inapp",
    }), origin === "sms");
  }
  const run = readFileSync(new URL("./textBookingRun.ts", import.meta.url), "utf8");
  assert.doesNotMatch(run, /sender_id:\s*null/);
});

test("this path never reads a coach assignment", () => {
  const sql = readFileSync(new URL("../../migrations/20261211120000_text_booking.sql", import.meta.url), "utf8");
  const js = readFileSync(new URL("./textBooking.mjs", import.meta.url), "utf8");
  assert.doesNotMatch(sql, /primary_trainer_id/);
  assert.doesNotMatch(js, /primary_trainer_id/);
  assert.doesNotMatch(sql, /stripe/i);
});

const MATT_YES = "Yes please. I swear I'll get better at reserving my time lol";
const MATT_AT = new Date("2026-12-16T16:37:36Z"); // 8:37:36 AM Pacific
const COACH_AT = "2026-12-16T16:35:56Z"; // 8:35:56 AM Pacific
const DEC14_OFFER = {
  status: "open",
  createdAt: "2026-12-14T20:01:00Z",
  request: {
    phase: "clarify",
    partial: {
      intent: "book",
      date: "2026-12-14",
      minutes: 17 * 60,
      time: "5:00 PM",
      text: "Can I get added for a 5pm session today?",
    },
  },
  options: [],
};

test("Dec 16: Matt answering Coach Chris gets no business reply", () => {
  const parsed = parseRegex(MATT_YES, MATT_AT);
  assert.equal(parsed.intent, "accept");
  assert.equal(clearlyAsksToBook(MATT_YES), false);
  const openToday = slot({
    date: "2026-12-16",
    slot: 17 * 60,
    seats: 1,
    cap: 4,
    trainerId: "chris",
    coachName: "Coach Chris",
  });
  const prior = { role: "owner", who: "trainer", createdAt: COACH_AT };
  assert.equal(answeringStaff(prior, MATT_AT), true);
  const decision = decideTextBooking({
    parse: parsed,
    now: MATT_AT,
    slots: [openToday],
    openOffer: DEC14_OFFER,
    priorTurn: prior,
    hourlyCount: 0,
  });
  assert.equal(decision.action, "ignore");
  assert.equal(decision.reason, "answering_coach");
  assert.equal(decision.reply, undefined);
  assert.equal(decision.supersede, true);
  assert.notEqual(decision.reply, NOT_OFFERED_REPLY);

  const quiet = earlyBookingQuiet({
    parse: parsed,
    now: MATT_AT,
    openOffer: DEC14_OFFER,
    priorTurn: prior,
  });
  assert.equal(quiet.action, "ignore");
  assert.equal(quiet.reply, undefined);
});

test("a yes to a waiting question whose day has passed is ignored", () => {
  const openToday = slot({ date: "2026-12-16", slot: 17 * 60, seats: 1, cap: 4 });
  const decision = decideTextBooking({
    parse: parseRegex(MATT_YES, MATT_AT),
    now: MATT_AT,
    slots: [openToday],
    openOffer: DEC14_OFFER,
    hourlyCount: 0,
  });
  assert.equal(decision.action, "ignore");
  assert.equal(decision.reason, "day_passed");
  assert.equal(decision.reply, undefined);
  assert.notEqual(decision.reply, NOT_OFFERED_REPLY);
  assert.equal(decision.supersede, true);

  const alreadyClosed = decideTextBooking({
    parse: parseRegex("yes", MATT_AT),
    now: MATT_AT,
    slots: [openToday],
    openOffer: { ...DEC14_OFFER, status: "expired" },
    hourlyCount: 0,
  });
  assert.equal(alreadyClosed.action, "ignore");
  assert.equal(alreadyClosed.reply, undefined);
  assert.notEqual(alreadyClosed.reply, EXPIRED_REPLY);
});

test("a timed-out offer for a day that has not passed still says it expired", () => {
  const open = slot({ date: "2026-12-05" });
  const decision = decideTextBooking({
    parse: parseRegex("yes", NOW),
    now: NOW,
    slots: [open],
    openOffer: {
      status: "expired",
      request: { phase: "confirm", partial: { date: "2026-12-05" } },
      options: [open],
      expiresAt: new Date(NOW.getTime() - 1000).toISOString(),
    },
    hourlyCount: 0,
  });
  assert.equal(decision.action, "reply");
  assert.equal(decision.reply, EXPIRED_REPLY);
});

test("yes still books when the previous message is the business, not the coach", () => {
  const open = slot({ date: "2026-12-05" });
  const offer = {
    status: "open",
    request: { phase: "confirm", partial: { date: "2026-12-05", intent: "ask_space" } },
    options: [open],
    expiresAt: new Date(NOW.getTime() + 3600000).toISOString(),
  };
  const booked = decideTextBooking({
    parse: parseRegex("yes", NOW),
    now: NOW,
    slots: [open],
    openOffer: offer,
    priorTurn: { role: "owner", who: "auto", createdAt: new Date(NOW.getTime() - 60 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(booked.action, "book");
  assert.equal(booked.slot.date, "2026-12-05");

  const coachJustSpoke = decideTextBooking({
    parse: parseRegex("yes", NOW),
    now: NOW,
    slots: [open],
    openOffer: offer,
    priorTurn: { role: "coach", who: "trainer", createdAt: new Date(NOW.getTime() - 2 * 60 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(coachJustSpoke.action, "ignore");
  assert.equal(coachJustSpoke.reason, "answering_coach");
  assert.equal(coachJustSpoke.reply, undefined);

  const coachEarlier = decideTextBooking({
    parse: parseRegex("yes", NOW),
    now: NOW,
    slots: [open],
    openOffer: offer,
    priorTurn: { role: "coach", who: "trainer", createdAt: new Date(NOW.getTime() - ANSWERING_STAFF_MS - 60 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(coachEarlier.action, "book");
});

test("a clear booking request still runs while the client is answering the coach", () => {
  const day = "2026-12-16";
  const chris = slot({ trainerId: "chris", coachName: "Coach Chris", date: day });
  const will = slot({ trainerId: "will", coachName: "Coach Will", date: day });
  const decision = decideTextBooking({
    parse: parseRegex("Can I get added for a 5pm session today?", MATT_AT),
    now: MATT_AT,
    slots: [chris, will],
    openOffer: DEC14_OFFER,
    priorTurn: { role: "coach", who: "trainer", createdAt: COACH_AT },
    hourlyCount: 0,
  });
  assert.equal(decision.action, "clarify");
  assert.equal(decision.reason, "coach");
  assert.match(decision.reply, /Which coach/);
  assert.equal(decision.partial.date, day);
  assert.ok(decision.expiresAt);
  const deadline = Date.parse(decision.expiresAt);
  assert.ok(deadline <= MATT_AT.getTime() + CLARIFY_HOURS * 3600000 + 1000);
  assert.ok(deadline > MATT_AT.getTime());

  const named = decideTextBooking({
    parse: parseRegex("I will book Saturday at 5pm", NOW),
    now: NOW,
    slots: [
      slot({ trainerId: "chris", coachName: "Coach Chris", date: "2026-12-05" }),
      slot({ trainerId: "will", coachName: "Coach Will", date: "2026-12-05" }),
    ],
    priorTurn: { role: "coach", who: "trainer", createdAt: new Date(NOW.getTime() - 60 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(named.action, "clarify");
  assert.equal(named.reason, "coach");
});

test("naming a coach still answers the business, and not a coach who just wrote", () => {
  const day = "2026-12-05";
  const chris = slot({ trainerId: "chris", coachName: "Coach Chris", date: day });
  const will = slot({ trainerId: "will", coachName: "Coach Will", date: day });
  const offer = {
    status: "open",
    request: {
      phase: "clarify",
      partial: parseRegex("Can I get added for a 5pm session Saturday?", NOW),
    },
    options: [],
    expiresAt: new Date(NOW.getTime() + 3600000).toISOString(),
  };
  const afterBusiness = decideTextBooking({
    parse: parseRegex("Chris", NOW),
    now: NOW,
    slots: [chris, will],
    openOffer: offer,
    priorTurn: { role: "owner", who: "auto", createdAt: new Date(NOW.getTime() - 30 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(afterBusiness.action, "book");
  assert.equal(afterBusiness.slot.trainerId, "chris");

  const afterCoach = decideTextBooking({
    parse: parseRegex("Chris", NOW),
    now: NOW,
    slots: [chris, will],
    openOffer: offer,
    priorTurn: { role: "owner", who: "trainer", createdAt: new Date(NOW.getTime() - 30 * 1000).toISOString() },
    hourlyCount: 0,
  });
  assert.equal(afterCoach.action, "ignore");
  assert.equal(afterCoach.reason, "answering_coach");
  assert.equal(afterCoach.reply, undefined);
});

test("a waiting question expires after 6 hours or at the end of the asked day", () => {
  const noon = new Date("2026-12-14T20:00:00Z");
  const sixHours = waitingQuestionDeadline(noon, "2026-12-14");
  assert.equal(sixHours.toISOString(), new Date(noon.getTime() + CLARIFY_HOURS * 3600000).toISOString());

  const late = new Date("2026-12-17T06:00:00Z"); // 10:00 PM Pacific on Dec 16
  const endOfDay = waitingQuestionDeadline(late, "2026-12-16");
  assert.ok(endOfDay.getTime() < late.getTime() + CLARIFY_HOURS * 3600000);
  assert.equal(endOfDay.toISOString(), waitingQuestionDeadline(late, "2026-12-16").toISOString());
  const midnight = zonedWallTime("America/Los_Angeles", 2026, 12, 17, 0, 0);
  assert.equal(endOfDay.toISOString(), midnight.toISOString());

  const legacy = {
    status: "open",
    createdAt: "2026-12-14T20:01:00Z",
    request: { phase: "clarify", partial: { date: "2026-12-14" } },
  };
  assert.equal(openQuestionExpired(legacy, MATT_AT), true);
  const fresh = {
    status: "open",
    createdAt: new Date(MATT_AT.getTime() - 30 * 60 * 1000).toISOString(),
    expiresAt: new Date(MATT_AT.getTime() + 3600000).toISOString(),
    request: { phase: "clarify", partial: { date: "2026-12-16" } },
  };
  assert.equal(openQuestionExpired(fresh, MATT_AT), false);
});

test("staff writing or booking closes a waiting question, and an auto note does not", () => {
  assert.equal(staffTurnClosesWaitingQuestion({
    clientId: "matt",
    senderId: "chris",
    who: "trainer",
    role: "owner",
  }), true);
  assert.equal(staffTurnClosesWaitingQuestion({
    clientId: "matt",
    senderId: "coach-2",
    who: "trainer",
    role: "coach",
  }), true);
  assert.equal(staffTurnClosesWaitingQuestion({
    clientId: "matt",
    senderId: "chris",
    who: "auto",
    role: "owner",
  }), false);
  assert.equal(staffTurnClosesWaitingQuestion({
    clientId: "matt",
    senderId: "matt",
    who: "client",
    role: "client",
  }), false);
  assert.equal(staffBookingClosesWaitingQuestion({ clientId: "matt", actorRole: "coach" }), true);
  assert.equal(staffBookingClosesWaitingQuestion({ clientId: "matt", actorRole: "owner" }), true);
  assert.equal(staffBookingClosesWaitingQuestion({ clientId: "matt", actorRole: "client" }), false);
  assert.equal(staffBookingClosesWaitingQuestion({ clientId: "matt", actorRole: "coach", cancelledAt: "2026-12-16" }), false);

  const sql = readFileSync(new URL("../../migrations/20261216180000_close_text_booking_when_staff_steps_in.sql", import.meta.url), "utf8");
  assert.match(sql, /who = 'auto'/);
  assert.match(sql, /outcome = 'coach_replied'/);
  assert.match(sql, /outcome = 'coach_booked'/);
  assert.match(sql, /cancelled_at is not null/);
  assert.match(sql, /auth\.uid\(\)/);
  assert.match(sql, /status = 'open'/);
  assert.doesNotMatch(sql, /stripe/i);
  assert.doesNotMatch(sql, /primary_trainer_id/);

  const run = readFileSync(new URL("./textBookingRun.ts", import.meta.url), "utf8");
  assert.match(run, /priorTurn/);
  assert.match(run, /earlyBookingQuiet/);
  assert.match(run, /openQuestionExpired/);
  assert.match(run, /expires_at: status === "open"/);
  const chat = readFileSync(new URL("../chat-auto-reply-sms/index.ts", import.meta.url), "utf8");
  assert.match(chat, /staffTurnClosesWaitingQuestion/);
  assert.match(chat, /closeOpenTextBooking/);
});
