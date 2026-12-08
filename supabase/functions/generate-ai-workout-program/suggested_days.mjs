// Suggested-day ladder.
//
// The count, the slot type, the minutes and the effort are decided here.
// The model only fills exercises and one client-facing sentence. The same
// intake therefore cannot come back with a different week each time.
//
// The week aims at 5 active days. Committed days are the ones the client
// signed up for. Suggested days fill the gap with gym sessions: extra lifts
// first, then gym conditioning or cardio. Walks, steps, mobility and balance
// do not fill that gap for an intermediate or advanced client. They show up
// as light extras once the client is at 4 committed days, on the optional
// card past 5, or as the gentler version of a day when sleep or a minor
// injury calls for it.

import { deriveClientGoal } from "./goal_reps.mjs";

const EVENT_TEXT =
  /hyrox|marathon|half[- ]?marathon|10 ?k|5 ?k|triathlon|spartan|tough mudder|iron ?man|race|competition|comp\b|meet\b/;

const GYM_TYPES = new Set(["lift", "practice_lift", "zone2", "intervals"]);
const LIGHT_TYPES = new Set(["walk", "mobility", "recovery_walk"]);
const LIFT_TYPES = new Set(["lift", "practice_lift"]);

const GOAL_PHRASE = {
  tone: "lose fat and tone up",
  muscle: "build muscle",
  strength: "get stronger",
  recomp: "lose fat and build muscle",
  general: "feel healthier",
  endurance: "build your endurance",
};

export function isGymType(type) {
  return GYM_TYPES.has(type);
}

export function isLightType(type) {
  return LIGHT_TYPES.has(type);
}

export function isLiftType(type) {
  return LIFT_TYPES.has(type);
}

/** Free text that answers "do you have X?" with something other than "no". */
export function mentionsSomething(value) {
  const text = String(value ?? "").trim().toLowerCase();
  if (!text) return false;
  return !/^(no|none|n\/?a|nope|never|nil|-+|no issues?|not really|none that i know of)\.?$/.test(text);
}

export function asList(value) {
  if (Array.isArray(value)) return value.map((v) => String(v));
  if (value == null || value === "") return [];
  return [String(value)];
}

/**
 * Committed days from the intake answer alone.
 * Missing or vague falls back to 3. Capped at 6 so one rest day remains.
 */
export function committedDayCount(statedDaysPerWeek) {
  const n = Number(String(statedDaysPerWeek ?? "").match(/\d+/)?.[0] ?? NaN);
  if (!Number.isFinite(n) || n < 1) return 3;
  return Math.min(6, n);
}

/**
 * Weekly pace from a monthly membership: floor(sessions per month / 4).
 * Packages, programs, and a membership with no sessions have no weekly pace.
 */
export function weeklyDaysFromMembership(kind, maxSessions) {
  if (String(kind ?? "").toLowerCase() !== "membership") return null;
  const sessions = Number(maxSessions);
  if (!Number.isFinite(sessions) || sessions <= 0) return null;
  return Math.floor(sessions / 4);
}

/** The higher of the intake answer and the membership pace, still capped at 6. */
export function resolveCommittedDays(statedDaysPerWeek, kind, maxSessions) {
  const intake = committedDayCount(statedDaysPerWeek);
  const fromMembership = weeklyDaysFromMembership(kind, maxSessions);
  if (fromMembership == null) {
    return { committed: intake, intake, fromMembership: null, raisedByMembership: false };
  }
  const committed = Math.min(6, Math.max(intake, fromMembership));
  return {
    committed,
    intake,
    fromMembership,
    raisedByMembership: committed > intake,
  };
}

export function membershipNote(resolved) {
  if (!resolved?.raisedByMembership) return null;
  return `Committed days are ${resolved.committed}: the membership covers ${resolved.fromMembership} days a week, which is higher than the ${resolved.intake} the intake stated.`;
}

function hasGoal(goals, name) {
  const wanted = name.toLowerCase();
  return goals.some((goal) => goal.toLowerCase() === wanted);
}

/** Which fixed ladder this intake uses. Endurance, a named event, or athletic performance wins. */
export function ladderFor(answers = {}) {
  const goals = asList(answers.primaryGoal);
  const eventText = `${answers.success ?? ""} ${answers.primaryGoalOther ?? ""}`.toLowerCase();
  if (EVENT_TEXT.test(eventText) || hasGoal(goals, "Endurance") || hasGoal(goals, "Athletic Performance")) {
    return "endurance";
  }
  const goal = deriveClientGoal(answers);
  if (goal.id === "tone") return "tone";
  if (goal.id === "muscle" || goal.id === "strengthMuscle") return "muscle";
  if (goal.id === "strength") return "strength";
  if (goal.id === "recomp" || goal.id === "strengthTone" || goal.id === "strengthMixed") return "recomp";
  return "general";
}

export function focusNamed(answers = {}) {
  return mentionsSomething(answers.improve);
}

function ageOf(answers) {
  const n = Number(String(answers?.age ?? "").match(/\d+/)?.[0] ?? NaN);
  return Number.isFinite(n) ? n : null;
}

function formatCount(n) {
  return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

function stepsRange(ladder, age) {
  const older = age != null && age >= 60;
  if (ladder === "muscle") return older ? [6000, 8000] : [7000, 9000];
  if (ladder === "strength" || ladder === "endurance") return [6000, 8000];
  return older ? [6000, 8000] : [8000, 10000];
}

function stepsText(ladder, age, beginner) {
  const [low, high] = stepsRange(ladder, age);
  const line = `Daily steps: aim for ${formatCount(low)} to ${formatCount(high)}. This is a recommendation, not something the app tracks.`;
  if (beginner) return `Walking between gym days is encouraged. ${line}`;
  return line;
}

function cardioCap(ladder) {
  return ladder === "tone" || ladder === "endurance" ? 60 : 45;
}

function slot(fields) {
  return {
    type: fields.type,
    minutes: fields.minutes,
    effort: fields.effort,
    priority: 0,
    startHere: false,
    countsTowardFive: fields.countsTowardFive !== false,
    lift: isLiftType(fields.type),
    titleHint: fields.titleHint,
    reason: fields.reason,
  };
}

const GYM_REASON = "An extra gym day moves you toward your goal faster.";

function targetLifts(ladder, experienced) {
  if (ladder === "tone") return 3;
  if (ladder === "muscle") return experienced ? 4 : 3;
  if (ladder === "strength") return 4;
  if (ladder === "recomp") return experienced ? 4 : 3;
  if (ladder === "endurance") return 1;
  return 2;
}

function liftSlot(ladder, index, beginner) {
  if (beginner) {
    return slot({
      type: "practice_lift",
      minutes: 40,
      effort: "easy",
      titleHint: "Easy practice lift",
      reason: "An easy gym session builds the habit. An extra gym day moves you toward your goal faster.",
    });
  }
  if (ladder === "strength") {
    return slot({
      type: "lift",
      minutes: 40,
      effort: "easy",
      titleHint: index % 2 === 0 ? "Technique lift" : "Light full-body lift",
      reason: GYM_REASON,
    });
  }
  if (ladder === "muscle") {
    return slot({
      type: "lift",
      minutes: 50,
      effort: index === 0 ? "steady" : "easy",
      titleHint: index % 2 === 0 ? "Upper body lift" : "Lower body lift",
      reason: GYM_REASON,
    });
  }
  return slot({
    type: "lift",
    minutes: 45,
    effort: index === 0 ? "steady" : "easy",
    titleHint: "Full-body lift",
    reason: GYM_REASON,
  });
}

function cardioSlot(ladder, cardioIndex, gentle, experienced, committed) {
  const cap = cardioCap(ladder);
  if (ladder === "endurance") {
    if (cardioIndex === 0) {
      return slot({
        type: "zone2",
        minutes: Math.min(cap, gentle ? 50 : 60),
        effort: "easy",
        titleHint: "Long easy gym session",
        reason: GYM_REASON,
      });
    }
    if (cardioIndex === 2 && !gentle && experienced) {
      return slot({
        type: "intervals",
        minutes: 30,
        effort: "hard",
        titleHint: "Gym quality session",
        reason: GYM_REASON,
      });
    }
    return slot({
      type: "zone2",
      minutes: 40,
      effort: "easy",
      titleHint: "Easy gym cardio",
      reason: GYM_REASON,
    });
  }
  if (ladder === "tone") {
    if (cardioIndex === 1 && !gentle && experienced) {
      return slot({
        type: "intervals",
        minutes: 30,
        effort: "hard",
        titleHint: "Gym intervals",
        reason: GYM_REASON,
      });
    }
    const minutes = gentle ? 45 : (committed >= 4 && cardioIndex === 0 ? 60 : 50);
    return slot({
      type: "zone2",
      minutes: Math.min(cap, minutes),
      effort: gentle ? "easy" : "steady",
      titleHint: "Zone 2 gym cardio",
      reason: GYM_REASON,
    });
  }
  let minutes = 35;
  if (ladder === "muscle") minutes = gentle ? 30 : 40;
  else if (ladder === "strength") minutes = 30;
  else if (ladder === "recomp") minutes = gentle ? 40 : 45;
  else minutes = gentle ? 30 : 35;
  return slot({
    type: "zone2",
    minutes: Math.min(45, minutes),
    effort: "easy",
    titleHint: "Zone 2 gym cardio",
    reason: GYM_REASON,
  });
}

function asGymCardio(entry, ladder) {
  const cap = cardioCap(ladder);
  entry.type = "zone2";
  entry.lift = false;
  entry.effort = "easy";
  entry.minutes = Math.min(cap, Math.max(30, entry.minutes > cap ? 40 : entry.minutes));
  entry.titleHint = "Gym conditioning";
  entry.reason = GYM_REASON;
  return entry;
}

function asSafetyLight(entry, ladder) {
  if (ladder === "general") {
    entry.type = "mobility";
    entry.minutes = 20;
    entry.titleHint = "Mobility and balance";
    entry.reason = "Kept gentle because recovery comes first. This still counts toward the week.";
  } else {
    entry.type = "walk";
    entry.minutes = 30;
    entry.titleHint = "Easy walk";
    entry.reason = "Kept gentle because recovery comes first. This still counts toward the week.";
  }
  entry.lift = false;
  entry.effort = "easy";
  entry.countsTowardFive = true;
  return entry;
}

function lightExtra(ladder, committed) {
  if (committed >= 5) {
    return slot({
      type: "recovery_walk",
      minutes: 25,
      effort: "easy",
      countsTowardFive: false,
      titleHint: "Recovery walk",
      reason: "Optional easy walk. Your committed days already cover the week.",
    });
  }
  if (ladder === "general" || ladder === "endurance") {
    return slot({
      type: "mobility",
      minutes: 20,
      effort: "easy",
      countsTowardFive: false,
      titleHint: "Mobility and balance",
      reason: "Optional mobility on top of the gym days.",
    });
  }
  return slot({
    type: "walk",
    minutes: 30,
    effort: "easy",
    countsTowardFive: false,
    titleHint: "Recovery walk",
    reason: "Optional easy walk on top of the gym days.",
  });
}

/**
 * Ordered suggestion slots for one client.
 * [committed] is the already-resolved committed-day count (1 to 6).
 */
export function planSuggestedSlots(answers = {}, committed) {
  const days = Math.min(6, Math.max(1, Number(committed) || 1));
  const goals = asList(answers.primaryGoal);
  const styles = asList(answers.style);
  const hasStyle = (name) => styles.some((style) => style.toLowerCase() === name.toLowerCase());
  const reasons = [];

  if (hasGoal(goals, "Injury Recovery")) {
    reasons.push("No suggested days: the client's stated goal is injury recovery, so extra unsupervised load works against the program.");
    return emptyPlan(days, "general", reasons);
  }
  if (mentionsSomething(answers.redFlags)) {
    reasons.push("No suggested days: the intake reports dizziness, fainting, chest pain or breathlessness during exercise. That needs clearing before any extra work is added.");
    return emptyPlan(days, "general", reasons);
  }

  const ladder = ladderFor(answers);
  const experience = String(answers.experience ?? "").trim().toLowerCase();
  const beginner = experience === "" || experience === "beginner";
  const experienced = experience === "intermediate" || experience === "advanced";
  const sleep = Number(String(answers.sleep ?? "").match(/\d+(\.\d+)?/)?.[0] ?? NaN);
  const poorSleep = Number.isFinite(sleep) && sleep < 6;
  const injury = mentionsSomething(answers.currentInjuries) || mentionsSomething(answers.limitations);
  const hiit = hasStyle("HIIT") || (days >= 4 && (hasStyle("Powerlifting") || hasGoal(goals, "Strength")));
  const safetyLight = poorSleep || injury;
  const gentle = safetyLight || hiit || beginner;
  const namedFocus = focusNamed(answers);
  const age = ageOf(answers);

  const gap = days >= 5 ? 0 : 5 - days;
  const liftsWanted = namedFocus ? 0 : Math.max(0, targetLifts(ladder, experienced) - days);
  const counted = [];
  let liftsLeft = liftsWanted;
  let cardioIndex = 0;
  for (let i = 0; i < gap; i++) {
    if (liftsLeft > 0) {
      counted.push(liftSlot(ladder, liftsWanted - liftsLeft, beginner));
      liftsLeft -= 1;
    } else {
      counted.push(cardioSlot(ladder, cardioIndex, gentle, experienced, days));
      cardioIndex += 1;
    }
  }

  if (namedFocus) {
    for (const entry of counted) {
      if (isLiftType(entry.type)) asGymCardio(entry, ladder);
    }
  }
  if (safetyLight && counted.length > 0) {
    asSafetyLight(counted[counted.length - 1], ladder);
  }
  for (const entry of counted) {
    if (gentle && entry.type === "intervals") {
      entry.type = "zone2";
      entry.effort = "easy";
      entry.lift = false;
      entry.titleHint = "Easy gym cardio";
    }
    if (gentle && entry.effort === "hard") entry.effort = "easy";
    if ((safetyLight || hiit) && entry.effort === "steady" && isGymType(entry.type)) entry.effort = "easy";
    if (entry.type === "zone2" || entry.type === "intervals") {
      entry.minutes = Math.min(entry.minutes, cardioCap(ladder));
    }
  }

  const hardSessions = counted.filter((entry) => entry.effort === "hard" || entry.type === "intervals");
  if (hardSessions.length > 1) {
    for (const entry of hardSessions.slice(1)) {
      entry.type = "zone2";
      entry.effort = "easy";
      entry.titleHint = "Easy gym cardio";
    }
  }

  counted.forEach((entry, index) => {
    entry.priority = index + 1;
    entry.startHere = index === 0;
    entry.lift = isLiftType(entry.type);
  });

  const extras = days >= 4 && days < 6 ? [lightExtra(ladder, days)] : [];
  extras.forEach((entry, index) => {
    entry.priority = counted.length + index + 1;
    entry.startHere = false;
    entry.lift = false;
    entry.countsTowardFive = false;
  });

  if (counted.length > 0) {
    reasons.push(GYM_REASON);
    reasons.push(`${days} committed gym days plus ${counted.length} suggested gym day${counted.length === 1 ? "" : "s"} fills the week out to 5 active days.`);
  } else {
    reasons.push("Optional extras only: a daily steps goal and at most one easy recovery session. A seventh day is never suggested.");
  }
  if (beginner && counted.length > 0) {
    reasons.push("The suggested gym days are kept easy because the client is a beginner. Daily steps and walking are encouraged on top of those gym days, not instead of them.");
  }
  if (namedFocus && counted.length > 0) {
    reasons.push("No suggested lift days: focus muscles were named, so these extra days are gym conditioning. A new committed lift day is built when the plan is upgraded, so the focus rule stays intact.");
  }
  if (poorSleep) reasons.push(`The days stay on the plan, and they are gentler, because ${sleep} hours of sleep leaves little recovery to spend.`);
  if (injury) reasons.push("The days stay on the plan, and they are gentler, because the intake notes a current injury or limitation.");
  if (hiit) reasons.push("The days stay gym sessions, and they are easier, because the committed block is already high intensity.");

  const [low, high] = stepsRange(ladder, age);
  return {
    ladder,
    committed: days,
    slots: counted,
    extras,
    steps: { low, high, text: stepsText(ladder, age, beginner) },
    reasons,
    hardStop: false,
    gentle,
    focusNamed: namedFocus,
    beginner,
    goalPhrase: GOAL_PHRASE[ladder],
  };
}

function emptyPlan(committed, ladder, reasons) {
  return {
    ladder,
    committed,
    slots: [],
    extras: [],
    steps: null,
    reasons,
    hardStop: true,
    gentle: false,
    focusNamed: false,
    beginner: false,
    goalPhrase: GOAL_PHRASE[ladder] ?? GOAL_PHRASE.general,
  };
}

/** Counted slots first, then the light extras. This is what the model fills. */
export function slotsInOrder(plan) {
  return [...(plan?.slots ?? []), ...(plan?.extras ?? [])];
}

export function formatSlotBrief(plan) {
  const slots = slotsInOrder(plan);
  if (!slots.length) {
    return "SUGGESTED SLOTS: none. Produce no suggested days.";
  }
  const lines = slots.map((entry, index) => {
    const role = entry.countsTowardFive ? "fills toward 5 active days" : "optional extra, not part of the 5";
    return `  ${index + 1}. type ${entry.type}, ${entry.minutes} min, effort ${entry.effort}. Title like "${entry.titleHint}". ${role}.`;
  });
  return [
    "SUGGESTED SLOTS (already decided — produce exactly these, in this order):",
    ...lines,
    "Copy each slot's type, minutes and effort. Do not add, drop, or reorder slots.",
    "If a slot needs an exercise the catalog does not have, use the closest exercise that is in the catalog. For a cardio, walk, or mobility slot, prefer an existing cardio exercise.",
  ].join("\n");
}

export function activeDaysLine(committed, suggested) {
  if (committed >= 5 || suggested <= 0) return null;
  return `${committed} committed + ${suggested} suggested = ${committed + suggested} active days`;
}

/**
 * Which existing suggestion days become committed, which new committed days
 * the model must write, and which suggestions fall off so the week stays coherent.
 * Day ids of promoted days are kept by the caller.
 */
export function planPromotion(days, targetCommitted, focusNamedFlag) {
  const list = Array.isArray(days) ? days : [];
  const suggested = list.filter((day) => day && (day.kind === "suggested" || day.suggested === true));
  const current = list.length - suggested.length;
  const target = Math.min(6, Math.max(current, Number(targetCommitted) || current));
  const toAdd = target - current;
  const byPriority = (a, b) => (a.priority ?? 99) - (b.priority ?? 99);
  const lifts = suggested.filter((day) => isLiftType(day.suggestionType)).sort(byPriority);
  const promoteIds = [];
  let generateCount = toAdd;
  if (!focusNamedFlag && toAdd > 0) {
    const take = Math.min(lifts.length, toAdd);
    for (let i = 0; i < take; i++) promoteIds.push(lifts[i].id);
    generateCount = toAdd - take;
  }
  const promoteSet = new Set(promoteIds);
  const remaining = suggested.filter((day) => !promoteSet.has(day.id));
  const dropIds = [];
  if (target >= 6) {
    for (const day of remaining) dropIds.push(day.id);
  } else {
    const maxCounted = target >= 5 ? 0 : 5 - target;
    const counted = remaining.filter((day) => day.countsTowardFive !== false).sort(byPriority);
    for (let i = maxCounted; i < counted.length; i++) dropIds.push(counted[i].id);
    const extras = remaining.filter((day) => day.countsTowardFive === false).sort(byPriority);
    if (target >= 4) {
      for (let i = 1; i < extras.length; i++) dropIds.push(extras[i].id);
    } else {
      for (const day of extras) dropIds.push(day.id);
    }
  }
  return { promoteIds, generateCount, dropIds, targetCommitted: target };
}

/** Exercises the rep-range warning should see: committed days and suggested lifts only. */
export function exercisesForRepCheck(days) {
  const out = [];
  for (const day of days || []) {
    const suggested = day?.kind === "suggested" || day?.suggested === true;
    if (suggested && !isLiftType(day?.suggestionType)) continue;
    for (const exercise of day?.exercises || []) out.push(exercise);
  }
  return out;
}
