import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { mentionsAi } from "./aiWords.mjs";
import {
  GYM_EMAIL_SIGNOFF,
  PRIVATE_NOTICE_ERROR,
  cancelNoticeBody,
  cancelNoticeSubject,
  earlyUnfreezeNoticeBody,
  earlyUnfreezeNoticeSubject,
  freezeNoticeBody,
  freezeNoticeSubject,
  looksLikeEmail,
  membershipCancelChange,
  noticeLeaksPrivate,
  unfreezeIsEarly,
} from "./gymMembershipNotice.mjs";

const alex = {
  name: "Alex Morgan",
  startOn: "2026-12-15",
  endOn: "2027-01-12",
  resumeOn: "2026-12-20",
};

function assertSafe(text) {
  assert.equal(mentionsAi(text), false);
  assert.equal(/automatic/i.test(text), false);
  assert.equal(/generated/i.test(text), false);
  assert.equal(noticeLeaksPrivate(text, { phone: "8185550100", email: "alex@example.com" }), "");
  assert.equal(text.includes("818"), false);
  assert.equal(text.includes("@example.com"), false);
  assert.match(text, /Coach Chris/);
  assert.match(text, /One body, One life/);
  assert.match(text, /@onefitness\.workout/);
  assert.match(text, /onefitnessworkout\.com/);
}

test("a freeze note names the client, the $40 membership, and both dates", () => {
  const subject = freezeNoticeSubject(alex.name);
  const body = freezeNoticeBody(alex);
  assert.equal(subject, "Membership freeze: Alex Morgan");
  assert.match(body, /\$40 a month gym membership for Alex Morgan/);
  assert.match(body, /December 15, 2026/);
  assert.match(body, /January 12, 2027/);
  assert.equal(body.endsWith(GYM_EMAIL_SIGNOFF), true);
  assertSafe(`${subject}\n${body}`);
});

test("an early unfreeze asks the gym to resume before the original end date", () => {
  const subject = earlyUnfreezeNoticeSubject("  Alex   Morgan ");
  const body = earlyUnfreezeNoticeBody(alex);
  assert.equal(subject, "Membership unfrozen early: Alex Morgan");
  assert.match(body, /Alex Morgan's membership freeze was ended early/);
  assert.match(body, /from December 20, 2026, instead of the original end date of January 12, 2027/);
  assert.equal(body.includes("$"), false);
  assertSafe(`${subject}\n${body}`);
});

test("the scheduled end date is not a second email", () => {
  assert.equal(unfreezeIsEarly("2026-12-20", "2027-01-12"), true);
  assert.equal(unfreezeIsEarly("2027-01-12", "2027-01-12"), false);
  assert.equal(unfreezeIsEarly("2027-01-13", "2027-01-12"), false);
  assert.equal(unfreezeIsEarly("", "2027-01-12"), false);
  assert.equal(unfreezeIsEarly("2026-02-31", "2027-01-12"), false);
});

test("the sign-off is allowed and a pasted address or phone is not", () => {
  assert.equal(noticeLeaksPrivate(GYM_EMAIL_SIGNOFF), "");
  assert.equal(noticeLeaksPrivate("Please write alex@example.com"), "address");
  assert.equal(noticeLeaksPrivate("Call 818-555-0100 today", { phone: "(818) 555-0100" }), "phone");
  assert.equal(noticeLeaksPrivate("The freeze starts December 15, 2026.", { phone: "8185550100" }), "");
  assert.equal(looksLikeEmail("desk@gym.example"), true);
  assert.equal(looksLikeEmail(""), false);
  assert.equal(looksLikeEmail("not an email"), false);
  assert.match(PRIVATE_NOTICE_ERROR, /name and the dates/);
});

test("a cancel note names the client and the end date, and a package does not queue one", () => {
  const subject = cancelNoticeSubject("Alex Morgan");
  const body = cancelNoticeBody({ name: "Alex Morgan", endsOn: "2026-12-20" });
  assert.equal(subject, "Membership canceled: Alex Morgan");
  assert.match(body, /cancel the \$40 a month gym membership for Alex Morgan as of December 20, 2026/);
  assert.equal(body.includes("818"), false);
  assert.equal(/automatic/i.test(body), false);
  assert.deepEqual(membershipCancelChange({
    oldPlanKind: "package",
    newPlanKind: "",
    today: "2026-12-14",
  }), { action: "none" });
  assert.deepEqual(membershipCancelChange({
    oldPlanKind: "membership",
    newPlanKind: "membership",
    oldCancelsAt: "2027-01-12",
    newCancelsAt: "",
  }), { action: "clear" });
  assert.deepEqual(membershipCancelChange({ deleted: true, today: "2026-12-14" }), {
    action: "queue",
    endsOn: "2026-12-14",
  });
});

test("the sender is owner-only, reuses the shared mail helpers, and does not touch billing", () => {
  const fn = readFileSync(new URL("../send-gym-membership-notice/index.ts", import.meta.url), "utf8");
  const config = readFileSync(new URL("../../config.toml", import.meta.url), "utf8");
  const sql = readFileSync(
    new URL("../../migrations/20261214203000_gym_membership_notices.sql", import.meta.url),
    "utf8",
  );
  assert.match(fn, /sendEmailOrThrow/);
  assert.match(fn, /renderEmail/);
  assert.match(fn, /enforceRateLimit/);
  assert.match(fn, /role !== "owner"/);
  assert.equal(/stripe/i.test(fn), false);
  assert.equal(fn.includes("primary_trainer_id"), false);
  assert.match(config, /\[functions\.send-gym-membership-notice\]\s+verify_jwt = true/);
  assert.match(sql, /revoke maintain on table public\.gym_membership_mail/);
  assert.match(sql, /revoke maintain on table public\.gym_membership_notices/);
  assert.equal(/grant select on table public\.profiles/i.test(sql), false);
  assert.equal(sql.includes("primary_trainer_id"), false);
  assert.equal(/insert into public\.gym_membership_notices/i.test(sql), false);
  const pending = readFileSync(
    new URL("../../migrations/20261214220000_gym_membership_pending.sql", import.meta.url),
    "utf8",
  );
  assert.match(pending, /revoke maintain on table public\.gym_membership_pending/);
  assert.match(pending, /data->>'kind', ''\) = 'membership'/);
  assert.equal(/grant select on table public\.profiles/i.test(pending), false);
  assert.equal(pending.includes("primary_trainer_id"), false);
  assert.match(pending, /before delete on public\.profiles/);
});
