import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (rel) => readFileSync(new URL(rel, import.meta.url), "utf8");
const strip = (s) => s.split("\n").filter((l) => !l.trim().startsWith("//")).join("\n");
const fee = strip(read("./sessionFee.ts"));
const feeFiles = [
  "./sessionFee.ts",
  "../charge-late-cancellation/index.ts",
  "../charge-attendance-fee/index.ts",
  "../charge-client/index.ts",
  "../auto-noshow-48h/index.ts",
];

test("the fee row is claimed before a PaymentIntent is created", () => {
  const claim = fee.indexOf('admin.rpc("claim_session_fee"');
  const pi = fee.indexOf("stripe.paymentIntents.create(");
  assert.ok(claim > 0 && pi > claim);
  assert.ok(fee.indexOf("claim?.claimed !== true") < pi);
  assert.ok(fee.indexOf('rpc("attendance_fee_still_due"') < pi);
  assert.match(fee, /idempotencyKey: sessionFeeIdempotencyKey\(chargeId\)/);
  assert.equal(fee.includes('from("charges").insert'), false);
  assert.equal(fee.includes('rpc(rpc,'), false);
});

test("no hardcoded client is skipped before the card or the balance", () => {
  for (const f of feeFiles) {
    const src = read(f);
    assert.equal(src.includes("isFeeExempt"), false, f);
    assert.equal(src.includes("feeExempt"), false, f);
    assert.equal(src.includes("FEE_EXEMPT_ID_PREFIX"), false, f);
    assert.equal(src.includes("5ac0e6b7"), false, f);
  }
  const attendance = strip(read("../charge-attendance-fee/index.ts"));
  assert.equal(attendance.includes('from("bookings")'), false);
  assert.match(attendance, /collectSessionFee\(admin, bookingId, "attendance"/);
  const manual = strip(read("../charge-client/index.ts"));
  assert.equal(manual.includes("This client is never charged."), false);
});

test("a skipped fee is reported without a name", () => {
  assert.match(fee, /skipped: true, reason/);
  assert.equal(/profiles"\)\.select\("name"\)/.test(fee), false);
  assert.match(fee, /safeCoachNote/);
  assert.match(fee, /text\.includes\("@"\)/);
});

test("attendance collection re-checks the saved quote before the card", () => {
  const due = fee.indexOf('rpc("attendance_fee_still_due"');
  const pi = fee.indexOf("stripe.paymentIntents.create(");
  assert.ok(due > 0 && due < pi);
  assert.match(fee, /mode === "attendance"/);
  assert.match(fee, /reason: "waived"/);
});

test("push data fields stay on the fee notices", () => {
  assert.match(fee, /type: "outstanding-balance"/);
  assert.match(fee, /type: "fee-charged"/);
  assert.match(fee, /client_id: clientId/);
  assert.match(fee, /booking_id: bookingId/);
  assert.match(fee, /kind,/);
});

test("no coach-assignment field and no refund code", () => {
  for (const f of feeFiles) {
    const src = read(f);
    assert.equal(src.includes("primary_trainer_id"), false, f);
    assert.equal(/refunds\.create/.test(src), false, f);
  }
});
