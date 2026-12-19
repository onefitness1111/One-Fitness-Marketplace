import assert from "node:assert/strict";
import test from "node:test";
import { isMonthlyPlan, isProgramKind, planPaymentType, planRenewalDay } from "./planPaymentType.mjs";

test("a monthly program is a subscription even when paymentType is missing", () => {
  const nutrition = { kind: "program", name: "Nutrition Program", priceCents: 3000, termMonths: 1 };
  const personalized = { kind: "program", name: "Personalized Program", priceCents: 7000 };
  assert.equal(planPaymentType(nutrition), "subscription");
  assert.equal(planPaymentType(personalized), "subscription");
  assert.equal(isMonthlyPlan(nutrition), true);
  assert.equal(isProgramKind("program"), true);
  assert.equal(isProgramKind("nutritionProgram"), true);
});

test("an explicit one-time program stays one-time", () => {
  assert.equal(planPaymentType({ kind: "program", paymentType: "one-time" }), "one-time");
  assert.equal(isMonthlyPlan({ kind: "nutritionProgram", paymentType: "one-time" }), false);
});

test("packages stay one-time and memberships stay subscriptions", () => {
  assert.equal(planPaymentType({ kind: "package" }), "one-time");
  assert.equal(planPaymentType({ kind: "membership" }), "subscription");
  assert.equal(planPaymentType({ kind: "package", paymentType: "subscription" }), "subscription");
});

test("renewal day is read only when it is a real calendar day", () => {
  assert.equal(planRenewalDay({ renewalDay: 21 }), 21);
  assert.equal(planRenewalDay({ renewalDay: 0 }), null);
  assert.equal(planRenewalDay({}), null);
});
