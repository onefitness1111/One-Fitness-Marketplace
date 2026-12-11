import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { mentionsAi } from "./aiWords.mjs";
import {
  EMAIL_TEMPLATES,
  alertKind,
  alertRef,
  coachToAlert,
  cycleKey,
  emailOptedOut,
  facingCopy,
  membershipUsedUpBody,
  packageEndNote,
  packageEndPlan,
  packageUsedUpBody,
  staffNotice,
  thresholdPlan,
  zeroSessionsWarning,
} from "./sessionThreshold.mjs";

const HOUR = 60 * 60 * 1000;
const banned = /\b(generated|automatic|automatically)\b/i;

test("2 left and 0 are each once, and 0 does not also send the 2-left note", () => {
  assert.deepEqual(thresholdPlan(null), { send: [], silence: [] });
  assert.deepEqual(thresholdPlan(8), { send: [], silence: [] });
  assert.deepEqual(thresholdPlan(3), { send: [], silence: [] });
  assert.deepEqual(thresholdPlan(2), { send: [2], silence: [] });
  assert.deepEqual(thresholdPlan(1), { send: [2], silence: [] });
  assert.deepEqual(thresholdPlan(0), { send: [0], silence: [2] });
});

test("a new month or a new package start is a new cycle", () => {
  const pack = cycleKey({ kind: "package", enrollmentStart: "2026-06-01", month: "2026-12" });
  const again = cycleKey({ kind: "package", enrollmentStart: "2026-12-11", month: "2026-12" });
  const month = cycleKey({ kind: "membership", enrollmentStart: "2026-01-01", month: "2026-12" });
  const next = cycleKey({ kind: "membership", enrollmentStart: "2026-01-01", month: "2027-01" });
  assert.notEqual(pack, again);
  assert.notEqual(month, next);
  assert.equal(alertRef("plan-1", pack), `plan-1:${pack}`);
  assert.equal(alertKind(0), "sessions-0");
  assert.equal(alertKind(2), "sessions-2");
});

test("a package at 0 stays 48 hours, then ends", () => {
  const now = new Date("2026-12-11T18:00:00.000Z");
  const open = packageEndPlan({ kind: "package", remaining: 0, now });
  assert.equal(open.action, "schedule");
  assert.equal(new Date(open.endsAt).getTime() - now.getTime(), 48 * HOUR);

  const due = packageEndPlan({
    kind: "package",
    remaining: 0,
    now: new Date(now.getTime() + 48 * HOUR),
    zeroAt: now,
  });
  assert.equal(due.action, "end");
});

test("a future session moves the end to 48 hours after that session", () => {
  const now = new Date("2026-12-11T18:00:00.000Z");
  const session = new Date(now.getTime() + 24 * HOUR);
  const plan = packageEndPlan({
    kind: "package",
    remaining: 0,
    now,
    zeroAt: now,
    futureSessionAt: session,
  });
  assert.equal(plan.action, "schedule");
  assert.equal(new Date(plan.endsAt).getTime(), session.getTime() + 48 * HOUR);
});

test("raising the count cancels the end, and a membership is never ended", () => {
  const now = new Date("2026-12-11T18:00:00.000Z");
  assert.equal(packageEndPlan({ kind: "package", remaining: 1, now }).action, "cancel");
  assert.equal(packageEndPlan({ kind: "package", remaining: null, now }).action, "cancel");
  assert.equal(packageEndPlan({ kind: "membership", remaining: 0, now }).action, "keep");
  assert.equal(packageEndPlan({ kind: "package", remaining: 0, now, ended: true }).action, "keep");
});

test("a bank payment that is still processing does not end the package", () => {
  const now = new Date("2026-12-11T18:00:00.000Z");
  assert.equal(
    packageEndPlan({ kind: "package", remaining: 0, now, bankProcessing: true }).action,
    "skip-bank",
  );
});

test("the coach is the next session, otherwise the most recent", () => {
  const now = Date.parse("2026-12-11T18:00:00.000Z");
  assert.equal(coachToAlert([
    { trainerId: "old", startsAtMs: now - HOUR },
    { trainerId: "next", startsAtMs: now + 2 * HOUR },
    { trainerId: "later", startsAtMs: now + 5 * HOUR },
    { trainerId: "cancelled", startsAtMs: now + HOUR, cancelled: true },
  ], now), "next");
  assert.equal(coachToAlert([
    { trainerId: "older", startsAtMs: now - 5 * HOUR },
    { trainerId: "recent", startsAtMs: now - HOUR },
  ], now), "recent");
  assert.equal(coachToAlert([], now), null);
});

test("an email opt-out is honored, and a coach notice has no contact details", () => {
  assert.equal(emailOptedOut(true), true);
  assert.equal(emailOptedOut(false), false);
  assert.equal(emailOptedOut(null), false);
  const note = staffNotice({
    kind: "package",
    threshold: 0,
    clientName: "Sam",
    planName: "20 One-on-One",
  });
  assert.equal(note.body, "Sam has used up 20 One-on-One.");
  assert.equal(JSON.stringify(note).includes("email"), false);
  assert.equal(JSON.stringify(note).includes("phone"), false);
});

test("the sentences a client or the owner reads", () => {
  assert.equal(
    packageUsedUpBody("20 One-on-One"),
    "Your 20 One-on-One is used up. Renew now to keep booking.",
  );
  assert.equal(
    membershipUsedUpBody("March 1, 2027"),
    "You've used all your sessions this cycle. They refill on March 1, 2027.",
  );
  assert.equal(packageEndNote("Fri, Dec 13, 3:45 PM"), "Used up, ends Fri, Dec 13, 3:45 PM");
  assert.equal(
    zeroSessionsWarning("20 One-on-One"),
    "This client has 0 sessions left on 20 One-on-One. Book anyway?",
  );
});

test("facing copy and the email templates do not say AI, generated, or automatic", () => {
  for (const line of facingCopy()) {
    assert.equal(mentionsAi(line), false, line);
    assert.equal(banned.test(line), false, line);
  }
  const sql = readFileSync(new URL("../../migrations/20261211120000_session_thresholds_and_package_end.sql", import.meta.url), "utf8");
  for (const row of Object.values(EMAIL_TEMPLATES)) {
    const asSql = row.body.replace(/'/g, "''").replace(/\n/g, "\\n");
    assert.ok(sql.includes(row.subject), row.subject);
    assert.ok(sql.includes(asSql), row.name);
    assert.equal(mentionsAi(row.subject + row.body + row.name + row.trigger), false, row.name);
    assert.equal(banned.test(row.subject + row.body + row.trigger), false, row.name);
  }
});

test("the migration revokes default privileges, keeps history, and does not touch billing", () => {
  const sql = readFileSync(new URL("../../migrations/20261211120000_session_thresholds_and_package_end.sql", import.meta.url), "utf8");
  for (const table of ["plan_session_adjustments", "package_runouts", "session_threshold_queue"]) {
    assert.match(sql, new RegExp(`revoke all on table public.${table} from public, anon, authenticated`));
  }
  assert.match(sql, /status', 'ended'/);
  assert.equal(sql.includes("stripe_subscription_id"), false);
  assert.equal(sql.includes("primary_trainer_id"), false);
  assert.match(sql, /interval '48 hours'/);
  assert.match(sql, /bankPaymentStatus/);
  assert.match(sql, /kind <> 'package'/);
  assert.match(sql, /'remaining sessions'/);
  assert.match(sql, /is_owner\(\)/);
  assert.match(sql, /session-threshold-alerts/);
  assert.match(sql, /America\/Los_Angeles/);
});
