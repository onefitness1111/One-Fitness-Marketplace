import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  BANK_PROCESSING_OWNER_MESSAGE,
  BANK_RECONNECT_MESSAGE,
  bankPaymentIntentFields,
  canceledFeeShouldOwe,
  cardOnlyMethod,
  feeChargeOutcome,
  interpretBankIntentStatus,
  isStaffFeeMetadata,
  legacyChargeMethod,
  legacyPreviewCard,
  legacyPreviewFields,
  mandateUsableOffSession,
  normalizeSavedMethod,
  offSessionMandateIds,
  pickChargeMethod,
  presentChargeMethod,
  shouldCancelBankIntent,
  staffBankChargeBody,
  staffFeeEventAction,
  staffFeeMetadata,
  staffFeeProcessingClientBody,
  staffFeeSpec,
} from "./feeBankCharge.mjs";

const CLIENT = "11111111-1111-4111-8111-111111111111";
const OWNER = "22222222-2222-4222-8222-222222222222";

const visa = { id: "pm_card", type: "card", brand: "visa", last4: "4242", isDefault: false, hasAddress: true };
const bank = { id: "pm_bank", type: "bank", brand: "Bank account", last4: "1234", isDefault: false, hasAddress: true, offSession: true };

test("the default method wins, then a card, then a bank", () => {
  assert.equal(pickChargeMethod([]), null);
  assert.equal(pickChargeMethod([bank]).id, "pm_bank");
  assert.equal(pickChargeMethod([bank, visa]).id, "pm_card");
  assert.equal(pickChargeMethod([{ ...bank, isDefault: true }, visa]).id, "pm_bank");
  assert.equal(pickChargeMethod([visa, { ...bank, isDefault: true }]).id, "pm_bank");
  assert.equal(pickChargeMethod([{ ...visa, isDefault: true }, bank]).id, "pm_card");
});

test("the installed app charges a card when one exists, and a bank only when it does not", () => {
  assert.equal(legacyChargeMethod([visa, { ...bank, isDefault: true }]).id, "pm_card");
  assert.equal(legacyChargeMethod([{ ...visa, isDefault: true }, bank]).id, "pm_card");
  assert.equal(legacyChargeMethod([bank]).id, "pm_bank");
  assert.equal(legacyChargeMethod([{ ...bank, isDefault: true }]).id, "pm_bank");
  assert.equal(legacyChargeMethod([]), null);
  assert.equal(cardOnlyMethod([bank, visa]).id, "pm_card");
  assert.equal(cardOnlyMethod([bank]), null);
});

test("the installed Charge card panel can show a bank as the saved method", () => {
  const owner = legacyPreviewFields({ ...bank, offSession: true }, { revealBankLast4: true });
  assert.equal(owner.hasCard, true);
  assert.equal(`${owner.card.brand} •••• ${owner.card.last4}`, "Bank account •••• 1234");
  const coach = legacyPreviewFields(bank, { revealBankLast4: false });
  assert.equal(coach.hasCard, true);
  assert.equal(coach.card.last4, "");
  assert.equal(JSON.stringify(coach).includes("1234"), false);
  const blocked = legacyPreviewFields({ ...bank, offSession: false }, { revealBankLast4: true });
  assert.equal(blocked.hasCard, false);
  assert.equal(blocked.card, null);
  const card = legacyPreviewFields(visa, { revealBankLast4: false });
  assert.equal(card.hasCard, true);
  assert.equal(card.card.brand, "visa");
  assert.equal(`${card.card.brand} •••• ${card.card.last4}`, "visa •••• 4242");
});

test("a processing bank debit is pending, and the installed app still sees charged", () => {
  assert.equal(interpretBankIntentStatus("processing"), "pending");
  assert.equal(feeChargeOutcome("processing"), "pending");
  assert.notEqual(feeChargeOutcome("processing"), "failed");
  assert.equal(shouldCancelBankIntent("pending"), false);
  assert.equal(shouldCancelBankIntent("paid"), false);
  assert.equal(interpretBankIntentStatus("succeeded"), "paid");
  assert.equal(interpretBankIntentStatus("requires_action"), "reconnect");
  assert.equal(interpretBankIntentStatus("requires_payment_method"), "failed");
  assert.equal(staffFeeEventAction("payment_intent.processing"), "pending");
  assert.equal(staffFeeEventAction("payment_intent.succeeded"), "paid");
  assert.equal(staffFeeEventAction("payment_intent.payment_failed"), "failed");
  assert.equal(canceledFeeShouldOwe("processing"), true);
  assert.equal(canceledFeeShouldOwe(null), false);
  assert.equal(canceledFeeShouldOwe("succeeded"), false);

  const body = staffBankChargeBody({ interpretation: "pending", method: bank, revealBankLast4: true });
  assert.equal(body.processing, true);
  assert.equal(body.pending, true);
  assert.equal(body.charged, true);
  assert.equal(body.status, "processing");
  assert.equal(body.message, "Bank payment processing (usually 3 to 5 business days)");
  assert.equal(body.message, BANK_PROCESSING_OWNER_MESSAGE);
  assert.equal(body.card.last4, "1234");
  const hidden = staffBankChargeBody({ interpretation: "pending", method: bank, revealBankLast4: false });
  assert.equal(hidden.card.last4, "");
  assert.equal(JSON.stringify(hidden).includes("1234"), false);
});

test("an off-session bank charge names us_bank_account and an active multi-use mandate", () => {
  const fields = bankPaymentIntentFields("mandate_1");
  assert.deepEqual(fields.payment_method_types, ["us_bank_account"]);
  assert.equal(fields.payment_method_types.includes("us_bank_account"), true);
  assert.equal(fields.off_session, true);
  assert.equal(fields.confirm, true);
  assert.equal(fields.mandate, "mandate_1");
  assert.equal(mandateUsableOffSession({ status: "active", type: "multi_use" }), true);
  assert.equal(mandateUsableOffSession({ status: "active", type: "single_use" }), false);
  assert.equal(mandateUsableOffSession({ status: "inactive", type: "multi_use" }), false);
  assert.equal(mandateUsableOffSession({ status: "pending", type: "multi_use" }), false);
  assert.equal(mandateUsableOffSession(null), false);
  const ids = offSessionMandateIds([
    { status: "succeeded", payment_method: "pm_bank", mandate: "mandate_ok" },
    { status: "requires_payment_method", payment_method: "pm_bank", mandate: "mandate_no" },
    { status: "processing", payment_method: "pm_other", mandate: "mandate_other" },
    { status: "succeeded", payment_method: { id: "pm_bank" }, mandate: { id: "mandate_ok" } },
  ], "pm_bank");
  assert.deepEqual(ids, ["mandate_ok"]);
});

test("a bank method keeps last 4 for the owner only, never a routing number", () => {
  const normalized = normalizeSavedMethod({
    id: "pm_bank",
    type: "us_bank_account",
    us_bank_account: { last4: "1234", bank_name: "Chase", routing_number: "110000000" },
  }, "pm_bank");
  assert.deepEqual(Object.keys(normalized).sort(), ["brand", "hasAddress", "id", "isDefault", "last4", "type"]);
  assert.equal(JSON.stringify(normalized).includes("110000000"), false);
  assert.equal(JSON.stringify(normalized).includes("Chase"), false);
  const owner = presentChargeMethod({ ...normalized, offSession: true }, { revealBankLast4: true });
  assert.equal(owner.label, "Bank account •••• 1234");
  const coach = presentChargeMethod({ ...normalized, offSession: true }, { revealBankLast4: false });
  assert.equal(coach.label, "Bank account on file");
  assert.equal(coach.last4, "");
  assert.equal(JSON.stringify(coach).includes("1234"), false);
  const card = presentChargeMethod(normalizeSavedMethod({
    id: "pm_card",
    type: "card",
    card: { brand: "visa", last4: "4242" },
    billing_details: { address: { line1: "1 Main" } },
  }, null), { revealBankLast4: false });
  assert.equal(card.label, "Visa •••• 4242");
});

test("a staff fee is not a plan grant", () => {
  const meta = staffFeeMetadata({
    clientId: CLIENT,
    kind: "late",
    ledgerId: "",
    createdBy: OWNER,
    paymentMethodId: "pm_bank",
  });
  assert.equal(isStaffFeeMetadata(meta), true);
  assert.equal(meta.plan_id, undefined);
  assert.equal(meta.profile_id, undefined);
  assert.equal(JSON.stringify(meta).includes("1234"), false);
  assert.equal(isStaffFeeMetadata({ plan_id: "pkg", profile_id: CLIENT }), false);
  assert.equal(isStaffFeeMetadata({ ...meta, staff_fee: "void" }), false);
  const spec = staffFeeSpec({ id: "pi_1", amount: 1500, metadata: meta, payment_method: "pm_bank" });
  assert.equal(spec.paymentIntentId, "pi_1");
  assert.equal(spec.amountCents, 1500);
  assert.equal(staffFeeSpec({ id: "pi_1", amount: 50, metadata: meta }).error, "amount");
  const notice = staffFeeProcessingClientBody("late");
  assert.match(notice, /Bank payment processing \(usually 3 to 5 business days\)/);
  assert.equal(/payment received/i.test(notice), false);
  for (const text of [notice, BANK_PROCESSING_OWNER_MESSAGE, BANK_RECONNECT_MESSAGE, legacyPreviewCard(bank, { revealBankLast4: true }).brand]) {
    assert.equal(/\bAI\b|generated/i.test(text), false, text);
  }
});

test("fee charges are settled by the webhook and are not collected automatically", () => {
  const read = (rel) => readFileSync(new URL(rel, import.meta.url), "utf8");
  const charge = read("../charge-client/index.ts");
  const webhook = read("../stripe-webhook/index.ts");
  const migration = read("../../migrations/20261211150000_fee_bank_charges.sql");
  assert.match(charge, /legacyChargeMethod\(methods\)/);
  assert.match(charge, /bankFields\.payment_method_types/);
  assert.match(charge, /staffBankChargeBody/);
  assert.match(charge, /interpretBankIntentStatus/);
  assert.equal(charge.includes("collectSessionFee"), false);
  const succeeded = webhook.indexOf('event.type === "payment_intent.succeeded"');
  const staffOnSuccess = webhook.indexOf("onStaffFeeBankEvent(admin, event.type, staffPi)");
  const planGrant = webhook.indexOf("if (profileId && planId)");
  assert.ok(succeeded > 0 && staffOnSuccess > succeeded && planGrant > staffOnSuccess);
  const processing = webhook.indexOf('if (isStaffFeeMetadata(pi.metadata))');
  const applyGrant = webhook.indexOf("await applyPlanGrant");
  assert.ok(processing > 0 && processing < applyGrant);
  assert.match(webhook, /onStaffFeeBankEvent\(admin, event.type, pi\)/);
  const sessionFee = read("./sessionFee.ts");
  assert.match(sessionFee, /legacyChargeMethod/);
  assert.match(sessionFee, /bankPaymentIntentFields/);
  assert.match(sessionFee, /noteStaffBankFeePending/);
  const processingReturn = sessionFee.indexOf('disposition: "processing"');
  const unpaid = sessionFee.indexOf('rpc("record_unpaid_fee"');
  assert.ok(processingReturn > 0 && unpaid > processingReturn);
  for (const file of [
    "./sessionFee.ts",
    "../charge-late-cancellation/index.ts",
    "../charge-attendance-fee/index.ts",
    "../auto-noshow-48h/index.ts",
    "../collect-balance/index.ts",
  ]) {
    const src = read(file);
    assert.equal(src.includes("primary_trainer_id"), false, file);
  }
  assert.match(migration, /revoke all on table public\.fee_bank_charges from public, anon, authenticated/);
  assert.match(migration, /revoke maintain on table public\.fee_bank_charges from public, anon, authenticated/);
  assert.match(migration, /grant all on table public\.fee_bank_charges to service_role/);
  assert.match(migration, /revoke all on function public\.complete_staff_bank_fee\(text, text, uuid, text, integer, text, uuid, uuid\) from public, anon, authenticated/);
  assert.match(migration, /enable row level security/);
  assert.doesNotMatch(migration, /grant [^;]+ to (anon|authenticated|public)/);
  assert.doesNotMatch(migration, /create policy/i);
  assert.equal(migration.includes("routing_number"), false);
});
