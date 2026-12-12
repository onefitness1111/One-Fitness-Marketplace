import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { mentionsAi } from "./aiWords.mjs";
import {
  CLIENT_FACING_TEXT,
  EMAIL_TEMPLATES,
  emailTemplateKey,
  lowSessionsSentence,
  membershipUsedUpSentence,
  membershipZeroLine,
  nextRefillLabel,
  packageEndsAt,
  packageUsedUpSentence,
  shouldSchedulePackageEnd,
  staffSessionAlert,
  thresholdFor,
  usedUpEndsLine,
  zeroSessionsStaffWarning,
} from "./sessionLow.mjs";

const BANNED = /\b(ai|generated|automatic|automatically)\b/i;

function assertPlain(text) {
  assert.equal(mentionsAi(text), false, text);
  assert.equal(BANNED.test(text), false, text);
}

test("client and owner wording never says AI, generated, or automatic", () => {
  for (const text of CLIENT_FACING_TEXT) assertPlain(text);
  const sql = readFileSync(new URL("../../migrations/20261211120000_session_low_and_package_end.sql", import.meta.url), "utf8");
  const dart = readFileSync(new URL("../../../lib/core/utils/session_low.dart", import.meta.url), "utf8");
  for (const fragment of [
    "is used up. Renew now to keep booking.",
    "used all your sessions this cycle. They refill on ",
    "Renew now to keep your sessions going.",
    "left on %s this cycle.",
  ]) {
    assert.ok(sql.includes(fragment), fragment);
    assertPlain(fragment);
  }
  for (const fragment of [
    "This client has 0 sessions left on ",
    "Book anyway?",
    "Used up, ends ",
    "0 left, refills ",
  ]) {
    assert.ok(dart.includes(fragment), fragment);
  }
  for (const line of dart.split("\n")) {
    if (line.trim().startsWith("//")) continue;
    assert.equal(BANNED.test(line), false, line);
    assert.equal(mentionsAi(line), false, line);
  }
});

test("thresholds are 2-left and used up, once each", () => {
  assert.equal(thresholdFor(null), null);
  assert.equal(thresholdFor(8), null);
  assert.equal(thresholdFor(3), null);
  assert.equal(thresholdFor(2), "2");
  assert.equal(thresholdFor(1), "2");
  assert.equal(thresholdFor(0), "0");
});

test("packages at 0 are scheduled to end and memberships never are", () => {
  assert.equal(shouldSchedulePackageEnd({ kind: "package", remaining: 0, status: "active" }), true);
  assert.equal(shouldSchedulePackageEnd({ kind: "membership", remaining: 0, status: "active" }), false);
  assert.equal(shouldSchedulePackageEnd({ kind: "package", remaining: 0, status: "active", bankProcessing: true }), false);
  assert.equal(shouldSchedulePackageEnd({ kind: "package", remaining: 2, status: "active" }), false);
  assert.equal(shouldSchedulePackageEnd({ kind: "package", remaining: null, status: "active" }), false);
  assert.equal(shouldSchedulePackageEnd({ kind: "package", remaining: 0, status: "ended" }), false);
});

test("a package ends 48 hours later, or 48 hours after the last future session", () => {
  const now = new Date("2026-12-11T20:00:00.000Z");
  const plain = packageEndsAt(now, []);
  assert.equal(plain.toISOString(), "2026-12-13T20:00:00.000Z");
  const later = packageEndsAt(now, ["2026-12-20T18:00:00.000Z"]);
  assert.equal(later.toISOString(), "2026-12-22T18:00:00.000Z");
  const alreadyStarted = packageEndsAt(now, ["2026-12-10T18:00:00.000Z"]);
  assert.equal(alreadyStarted.toISOString(), "2026-12-13T20:00:00.000Z");
});

test("the used-up sentences name the plan and the refill day", () => {
  assert.equal(
    packageUsedUpSentence("20 One-on-One"),
    "Your 20 One-on-One is used up. Renew now to keep booking.",
  );
  assert.equal(
    membershipUsedUpSentence("December 15, 2026"),
    "You've used all your sessions this cycle. They refill on December 15, 2026.",
  );
  assert.equal(usedUpEndsLine("December 13, 2026 at 3:45 PM"), "Used up, ends December 13, 2026 at 3:45 PM.");
  assert.equal(membershipZeroLine("December 15, 2026"), "0 left, refills December 15, 2026.");
  assert.equal(
    zeroSessionsStaffWarning("20 One-on-One"),
    "This client has 0 sessions left on 20 One-on-One. Book anyway?",
  );
});

test("staff alerts name the client and the plan and nothing else about them", () => {
  const owner = staffSessionAlert({
    clientFirstName: "Tina",
    planName: "20 One-on-One",
    threshold: "0",
    kind: "package",
  });
  assert.equal(owner, "Tina used up 20 One-on-One.");
  assert.equal(owner.includes("@"), false);
  assert.equal(/\d{3}/.test(owner), false);
  const coach = staffSessionAlert({
    clientFirstName: "Tina",
    planName: "8 Sessions",
    threshold: "2",
    kind: "membership",
    remaining: 2,
  });
  assert.equal(coach, "Tina has 2 sessions left on 8 Sessions.");
  const refill = staffSessionAlert({
    clientFirstName: "Tina",
    planName: "8 Sessions",
    threshold: "0",
    kind: "membership",
    renewalLabel: "December 15, 2026",
  });
  assert.match(refill, /refill on December 15, 2026/);
});

test("the refill day is the billing day, in Pacific", () => {
  const morning = new Date("2026-12-11T18:00:00.000Z");
  assert.equal(nextRefillLabel(morning, 15, null), "December 15, 2026");
  assert.equal(nextRefillLabel(morning, 11, null), "January 11, 2027");
  assert.equal(nextRefillLabel(morning, null, "2026-03-20"), "December 20, 2026");
  assert.equal(nextRefillLabel(morning, null, null), "January 1, 2027");
});

test("coaches are not texted and no saved trainer id is read", () => {
  const src = readFileSync(new URL("../session-low-alerts/index.ts", import.meta.url), "utf8");
  const code = src.split("\n").filter((line) => !line.trim().startsWith("//")).join("\n");
  assert.equal(code.includes("primary_trainer_id"), false);
  assert.equal(code.includes("smsClientIfOptedIn"), true);
  const coach = code.slice(code.indexOf("const { data: coachIds"));
  assert.equal(coach.includes("smsClientIfOptedIn"), false);
  assert.equal(coach.includes("sendSms"), false);
  const sql = readFileSync(new URL("../../migrations/20261211120000_session_low_and_package_end.sql", import.meta.url), "utf8");
  const sqlCode = sql.split("\n").filter((line) => !line.trim().startsWith("--")).join("\n");
  assert.equal(sqlCode.includes("primary_trainer_id"), false);
  assert.equal(sqlCode.includes("stripe"), false);
});

test("each notice has one branded email template", () => {
  assert.equal(emailTemplateKey("package", "2"), "sessions_low");
  assert.equal(emailTemplateKey("membership", "2"), "sessions_low_membership");
  assert.equal(emailTemplateKey("package", "0"), "package_used_up");
  assert.equal(emailTemplateKey("membership", "0"), "membership_used_up");
  const keys = new Set(EMAIL_TEMPLATES.map((t) => t.key));
  assert.equal(keys.size, 4);
  for (const t of EMAIL_TEMPLATES) {
    assert.match(t.body, /\{\{\s*message\s*\}\}/);
    assert.match(t.body, /\{\{\s*client_first_name\s*\}\}/);
    assertPlain(t.subject);
    assertPlain(t.body);
  }
});
