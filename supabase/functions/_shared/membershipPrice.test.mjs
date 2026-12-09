import assert from "node:assert/strict";
import test from "node:test";
import {
  applyCustomPriceToPlans,
  customPriceFields,
  customPriceMetadata,
  enrollmentChargeCents,
} from "./membershipPrice.mjs";

test("metadata records a typed price and the list price it replaced", () => {
  assert.deepEqual(customPriceMetadata(43200, 42310), {
    custom_price_cents: "42310",
    list_price_cents: "43200",
  });
});

test("metadata is omitted when the typed price is the list price", () => {
  assert.equal(customPriceMetadata(43200, 43200), null);
  assert.equal(customPriceMetadata(43200, null), null);
  assert.equal(customPriceMetadata(43200, ""), null);
});

test("a subscription's metadata becomes the stored plan price", () => {
  assert.deepEqual(customPriceFields({ custom_price_cents: "42310", list_price_cents: "43200" }), {
    priceCents: 42310,
    isCustomPrice: true,
  });
  assert.deepEqual(customPriceFields({}), {});
  assert.deepEqual(customPriceFields({ custom_price_cents: "" }), {});
  assert.deepEqual(customPriceFields(null), {});
});

test("a stored price is what a renewal uses; otherwise the list price", () => {
  assert.equal(enrollmentChargeCents({ priceCents: 42310 }, 43200), 42310);
  assert.equal(enrollmentChargeCents({}, 43200), 43200);
  assert.equal(enrollmentChargeCents(null, 43200), 43200);
});

test("stamping a plan entry keeps the custom price and leaves other entries", () => {
  const before = [
    { planId: "other", status: "active", priceCents: 1000 },
    { planId: "gold", status: "active", subscriptionId: "sub_1", heldSessions: 3 },
  ];
  const { plans, updated } = applyCustomPriceToPlans(before, {
    planId: "gold",
    subscriptionId: "sub_1",
    priceCents: 42310,
    listPriceCents: 43200,
  });
  assert.equal(updated, true);
  assert.equal(plans[1].priceCents, 42310);
  assert.equal(plans[1].isCustomPrice, true);
  assert.equal(plans[1].heldSessions, 3);
  assert.equal(plans[0].priceCents, 1000);
  assert.equal(before[1].priceCents, undefined);
});

test("stamping the list price clears an earlier override", () => {
  const { plans } = applyCustomPriceToPlans(
    [{ planId: "gold", status: "active", priceCents: 42310, isCustomPrice: true }],
    { planId: "gold", priceCents: 43200, listPriceCents: 43200 },
  );
  assert.equal(plans[0].priceCents, undefined);
  assert.equal(plans[0].isCustomPrice, undefined);
});
