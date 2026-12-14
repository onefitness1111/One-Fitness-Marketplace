import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { OWNER_DISPLAY_NAME } from "./businessName.mjs";
import {
  ACCESS_START_FALLBACK,
  BILLING_ANCHOR_FALLBACK,
  MEMBERSHIP_START_FALLBACK,
  NO_EXPIRATION_DATE,
  planAgreementTokens,
} from "./waiverMerge.mjs";

// 10:30pm Pacific on December 13, 2026. The gym's calendar day, not UTC.
const SIGNING_AT = new Date("2026-12-14T06:30:00.000Z");

const eightSessions = {
  id: "pkg-8",
  name: "8-Session One-on-One",
  kind: "package",
  priceCents: 64000,
  maxSessions: 8,
  expiration: { enabled: true, days: 90 },
};

function tokens(overrides = {}) {
  return planAgreementTokens({ plan: eightSessions, now: SIGNING_AT, businessName: OWNER_DISPLAY_NAME, ...overrides });
}

test("an 8-session package fills price, rate, purchase date and expiration", () => {
  const v = tokens();
  assert.equal(v.business_name, "ONE Fitness Marketplace");
  assert.equal(v.package_price, "$640.00");
  assert.equal(v.billing_amount, "$640.00");
  assert.equal(v.session_rate, "$80.00");
  assert.equal(v.purchase_date, "December 13, 2026");
  assert.equal(v.package_expiration, "March 13, 2027");
});

test("the purchase date follows the Pacific calendar, not UTC", () => {
  const morning = planAgreementTokens({
    plan: eightSessions,
    now: new Date("2026-12-14T18:00:00.000Z"),
  });
  assert.equal(morning.purchase_date, "December 14, 2026");
});

test("a package with expiration turned off says there is no expiration date", () => {
  const v = tokens({
    plan: { ...eightSessions, expiration: { enabled: false, days: 90 } },
  });
  assert.equal(v.package_price, "$640.00");
  assert.equal(v.package_expiration, NO_EXPIRATION_DATE);
});

test("an owner-set custom price replaces the list price everywhere", () => {
  const v = tokens({
    enrollments: [
      { planId: "other", status: "active", priceCents: 100 },
      {
        planId: "pkg-8",
        status: "active",
        startDate: "2026-11-02",
        priceCents: 56000,
        isCustomPrice: true,
      },
    ],
  });
  assert.equal(v.package_price, "$560.00");
  assert.equal(v.access_price, "$560.00");
  assert.equal(v.program_price, "$560.00");
  assert.equal(v.billing_amount, "$560.00");
  assert.equal(v.session_rate, "$70.00");
  assert.equal(v.package_price.includes("640"), false);
});

test("a cancelled enrollment's old price is ignored", () => {
  const v = tokens({
    enrollments: [
      { planId: "pkg-8", status: "cancelled", priceCents: 100, isCustomPrice: true },
    ],
  });
  assert.equal(v.package_price, "$640.00");
});

test("a membership fills billing tokens, and does not invent a start date", () => {
  const v = planAgreementTokens({
    now: SIGNING_AT,
    businessName: "ONE Fitness Marketplace",
    billingAnchorDay: 14,
    plan: {
      id: "p1",
      name: "8 Sessions / Month",
      kind: "membership",
      priceCents: 48000,
      maxSessions: 8,
      renewalDay: 21,
      expiration: { enabled: false, days: null },
    },
  });
  assert.equal(v.plan_name, "8 Sessions / Month");
  assert.equal(v.billing_amount, "$480.00");
  assert.equal(v.sessions_per_month, "8");
  // The client already has a billing day. It wins over the plan's 21st.
  assert.equal(v.billing_anchor_date, "14th");
  assert.equal(v.membership_start_date, MEMBERSHIP_START_FALLBACK);
  assert.equal(v.purchase_date, "December 13, 2026");
});

test("the plan billing day is used when the client does not have one yet", () => {
  const v = planAgreementTokens({
    now: SIGNING_AT,
    plan: {
      id: "p1",
      name: "8 Sessions / Month",
      kind: "membership",
      priceCents: 48000,
      maxSessions: 8,
      renewalDay: 21,
    },
  });
  assert.equal(v.billing_anchor_date, "21st");
});

test("an enrolled membership uses that start date", () => {
  const v = planAgreementTokens({
    now: SIGNING_AT,
    plan: { id: "p1", name: "8 Sessions / Month", kind: "membership", priceCents: 48000, maxSessions: 8 },
    enrollments: [{ planId: "p1", status: "active", startDate: "2026-09-01" }],
  });
  assert.equal(v.membership_start_date, "September 1, 2026");
});

test("a 6-month access uses the term, and a stored end date when they already hold it", () => {
  const access = {
    id: "access-6",
    name: "6-Month Access",
    kind: "package",
    priceCents: 90000,
    maxSessions: 0,
    termMonths: 6,
    expiration: { enabled: false, days: null },
  };
  const buying = planAgreementTokens({ plan: access, now: SIGNING_AT });
  assert.equal(buying.access_price, "$900.00");
  assert.equal(buying.access_start_date, "December 13, 2026");
  assert.equal(buying.access_end_date, "June 13, 2027");
  assert.equal(buying.package_expiration, NO_EXPIRATION_DATE);
  assert.equal(buying.session_rate, "");

  const held = planAgreementTokens({
    plan: access,
    now: SIGNING_AT,
    enrollments: [{
      planId: "access-6",
      status: "active",
      startDate: "2026-07-01",
      endsAt: "2027-01-01",
      priceCents: 75000,
      isCustomPrice: true,
    }],
  });
  assert.equal(held.access_price, "$750.00");
  assert.equal(held.access_start_date, "July 1, 2026");
  assert.equal(held.access_end_date, "January 1, 2027");
});

test("a program price is the amount the client pays", () => {
  const program = {
    id: "prog",
    name: "Strength Program",
    kind: "program",
    priceCents: 29900,
    termMonths: 3,
    expiration: { enabled: false },
  };
  assert.equal(planAgreementTokens({ plan: program, now: SIGNING_AT }).program_price, "$299.00");
  const agreed = planAgreementTokens({
    plan: program,
    now: SIGNING_AT,
    enrollments: [{ planId: "prog", status: "active", startDate: "2026-10-01", priceCents: 25000, isCustomPrice: true }],
  });
  assert.equal(agreed.program_price, "$250.00");
});

test("a missing business name falls back to the marketplace name", () => {
  assert.equal(tokens({ businessName: "  " }).business_name, OWNER_DISPLAY_NAME);
  assert.equal(tokens({ businessName: "" }).business_name, OWNER_DISPLAY_NAME);
});

test("a document with no plan does not invent a price", () => {
  const v = planAgreementTokens({ plan: null, now: SIGNING_AT, businessName: "" });
  assert.equal(v.package_price, "");
  assert.equal(v.billing_amount, "");
  assert.equal(v.session_rate, "");
  assert.equal(v.plan_name, "");
  assert.equal(v.purchase_date, "December 13, 2026");
  assert.equal(v.package_expiration, NO_EXPIRATION_DATE);
  assert.equal(v.access_start_date, ACCESS_START_FALLBACK);
  assert.equal(v.billing_anchor_date, "");
  assert.equal(v.membership_start_date, "");
  assert.equal(v.business_name, OWNER_DISPLAY_NAME);
});

test("a plan with no billing day uses the fallback phrase", () => {
  const v = planAgreementTokens({
    now: SIGNING_AT,
    plan: { id: "p1", name: "Open", kind: "membership", priceCents: 1000, maxSessions: 4 },
  });
  assert.equal(v.billing_anchor_date, BILLING_ANCHOR_FALLBACK);
});

test("sign-waiver hashes the raw template before filling tokens, and does not trust a client price", () => {
  const src = readFileSync(new URL("../sign-waiver/index.ts", import.meta.url), "utf8");
  const hashAt = src.indexOf("const documentVersionHash = await sha256Text(rawBody)");
  const fillAt = src.indexOf(".replace(TOKEN_RE");
  assert.ok(hashAt > 0, "hash must still be sha256 of the raw body");
  assert.ok(fillAt > hashAt, "tokens are filled only after the hash");
  assert.equal(src.includes("sha256Text(workingText)"), false);
  assert.equal(src.includes("sha256Text(signedBodyText)"), false);
  assert.equal(src.includes("priceOverrideCents"), false);
  assert.equal(src.includes("planAgreementTokens"), true);
});
