import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (rel) => readFileSync(new URL(rel, import.meta.url), "utf8");
const strip = (s) => s.split("\n").filter((l) => !l.trim().startsWith("//")).join("\n");
const fee = strip(read("./sessionFee.ts"));

test("the fee row is claimed before a PaymentIntent is created", () => {
  const claim = fee.indexOf('admin.rpc("claim_session_fee"');
  const pi = fee.indexOf("stripe.paymentIntents.create(");
  assert.ok(claim > 0 && pi > claim);
  assert.ok(fee.indexOf("claim?.claimed !== true") < pi);
  assert.match(fee, /idempotencyKey: sessionFeeIdempotencyKey\(chargeId\)/);
  // The function no longer inserts a charges row after the card.
  assert.equal(fee.includes('from("charges").insert'), false);
  assert.equal(fee.includes('rpc(rpc,'), false);
});

test("the exempt client never reaches Stripe or the balance", () => {
  const exempt = fee.indexOf("isFeeExempt(clientId)");
  assert.ok(exempt > 0 && exempt < fee.indexOf("stripe.paymentIntents.create("));
  assert.ok(exempt < fee.indexOf('rpc("record_unpaid_fee"'));
  const ex = read("./feeExempt.ts");
  assert.match(ex, /FEE_EXEMPT_ID_PREFIX = "5ac0e6b7"/);
  for (const f of ["../charge-late-cancellation/index.ts", "../charge-attendance-fee/index.ts"]) {
    const src = strip(read(f));
    assert.ok(src.indexOf("isFeeExempt(") < src.indexOf("collectSessionFee(admin"), f);
  }
  const manual = strip(read("../charge-client/index.ts"));
  assert.ok(manual.indexOf("isFeeExempt(clientId)") < manual.indexOf("stripe.paymentIntents.create("));
  assert.ok(manual.indexOf("isFeeExempt(clientId)") < manual.indexOf("recordBalance(admin"));
});

test("a skipped fee is reported without a name", () => {
  assert.match(fee, /skipped: true, reason/);
  assert.equal(/profiles"\)\.select\("name"\)/.test(fee), false);
});

test("no coach-assignment field and no refund code", () => {
  for (const f of ["./sessionFee.ts", "./feeExempt.ts", "../charge-late-cancellation/index.ts", "../charge-attendance-fee/index.ts"]) {
    const src = read(f);
    assert.equal(src.includes("primary_trainer_id"), false, f);
    assert.equal(/refunds\.create/.test(src), false, f);
  }
});
