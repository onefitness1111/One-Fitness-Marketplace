// Charges a fee on a payment method Stripe already has for this client.
// A coach or the owner starts it from the client profile, after Review.
//
// The amount is the late fee or the short-notice fee saved in platform
// settings (defaults $15 and $25). Nothing here runs on its own.
//
// A saved card is charged off-session, as before. A saved US bank account
// is charged off-session with that bank's existing mandate. The debit stays
// "processing" for a few business days. That is pending, not a decline.
// The webhook records the fee when the bank accepts or declines it.
//
// The installed app (1.2.2) does not send a payment method id. It decides
// "No card on file" from preview.hasCard and prints card.brand and card.last4.
// When that request names no method, a saved card is still charged if one
// exists. A bank is used only when the client has no card. The answer sets
// charged true while the debit is processing so that app confirms the charge.
//
// Coaches receive a card's brand and last four digits, not a billing
// address, and not a bank's last four digits. The owner sees the last four
// of either method.
//
// Deploy with the login check left on, after the fee_bank_charges migration:
//   supabase functions deploy charge-client
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { notifyProfile } from "../_shared/requestNotify.ts";
import { requireCoachPermission } from "../_shared/coachPermissions.ts";
import {
  BANK_RECONNECT_MESSAGE,
  bankPaymentIntentFields,
  interpretBankIntentStatus,
  legacyChargeMethod,
  legacyPreviewFields,
  mandateUsableOffSession,
  normalizeSavedMethod,
  offSessionMandateIds,
  pickChargeMethod,
  presentChargeMethod,
  shouldCancelBankIntent,
  staffBankChargeBody,
  sortChargeMethods,
  STAFF_FEE_LABELS,
  staffFeeMetadata,
  staffFeeSpec,
} from "../_shared/feeBankCharge.mjs";
import { feeAmounts } from "../_shared/feeSettings.mjs";
import {
  feeBankTableReady,
  noteStaffBankFeePending,
  openProcessingFee,
  settleStaffBankFee,
} from "../_shared/staffFeeCharge.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const LABELS: Record<string, string> = STAFF_FEE_LABELS;
const FEE_KINDS = new Set(["late", "close", "noshow"]);

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const body = await req.json();
    const clientId = String(body.clientId ?? "");
    const action = String(body.action ?? "preview");
    const kind = String(body.kind ?? "late");
    if (!clientId) throw new Error("Choose a client.");
    if (!FEE_KINDS.has(kind)) throw new Error("Choose the late fee or the short-notice fee.");

    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await authed.auth.getUser();
    if (!user) throw new Error("Not signed in.");
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const fees = await loadFeeAmounts(admin);
    const amountCents = fees[kind] ?? 0;
    if (amountCents <= 0) throw new Error("Choose the late fee or the short-notice fee.");
    const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    const role = String(me?.role ?? "");
    const { data: clientRow } = await admin
      .from("clients")
      .select("stripe_customer_id")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (!clientRow) throw new Error("That client was not found.");
    const allowed = role === "owner" || role === "coach";
    if (!allowed) throw new Error("Only a coach or the owner can charge a client.");
    // Charging is the owner's switch per coach. Saving a card ("setup") is billing access.
    await requireCoachPermission(admin, user.id, role, action === "setup" ? "billing_access" : "charge_fees");

    const secret = Deno.env.get("STRIPE_SECRET_KEY");
    if (!secret) throw new Error("Card payments aren't set up yet.");
    const stripe = new Stripe(secret, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });
    const customerId = clientRow.stripe_customer_id as string | null;
    const revealBankLast4 = role === "owner";

    if (action === "setup") {
      const customer = await ensureCustomer(stripe, admin, clientId, customerId);
      const ephemeralKey = await stripe.ephemeralKeys.create({ customer }, { apiVersion: "2024-06-20" });
      const setupIntent = await stripe.setupIntents.create({
        customer,
        payment_method_types: ["card"],
        usage: "off_session",
        metadata: { profile_id: clientId },
      });
      return json({
        ok: true,
        setupIntentClientSecret: setupIntent.client_secret,
        ephemeralKey: ephemeralKey.secret,
        customerId: customer,
        publishableKey: Deno.env.get("STRIPE_PUBLISHABLE_KEY") ?? "",
      });
    }

    const methods = customerId ? await listChargeMethods(stripe, customerId) : [];
    const explicitId = String(body.paymentMethodId ?? "").trim();

    if (action === "preview") {
      const withMandates = [];
      for (const method of methods) {
        if (method.type !== "bank") {
          withMandates.push(method);
          continue;
        }
        const mandateId = await activeOffSessionMandate(stripe, customerId!, method.id);
        withMandates.push({ ...method, offSession: Boolean(mandateId) });
      }
      const sorted = sortChargeMethods(withMandates);
      const picked = pickChargeMethod(sorted);
      const presented = sorted.map((method) => presentChargeMethod(method, { revealBankLast4 }));
      // The installed app ignores `methods` and reads hasCard / card only.
      const legacy = legacyPreviewFields(legacyChargeMethod(sorted), { revealBankLast4 });
      return json({
        ok: true,
        lateCents: fees.late,
        closeCents: fees.close,
        methods: presented,
        selectedMethodId: picked?.id ?? null,
        hasPaymentMethod: presented.length > 0,
        revealBankLast4,
        card: legacy.card,
        needsAddress: legacy.needsAddress,
        hasCard: legacy.hasCard,
      });
    }

    const ledgerId = String(body.ledgerId ?? "");
    // The installed app does not send a payment method id. A card is charged
    // when one is saved. A bank is used only when the client has no card.
    const chosen = explicitId
      ? methods.find((method) => method.id === explicitId) ?? null
      : legacyChargeMethod(methods);

    if (explicitId && !chosen) throw new Error("That payment method isn't on this client's account.");

    if (!chosen) {
      return await recordBalance(admin, clientId, kind, amountCents, user.id, null, null, ledgerId);
    }

    if (chosen.type === "bank") {
      return await chargeBank(stripe, admin, {
        clientId,
        customerId: customerId!,
        kind,
        amountCents,
        ledgerId,
        createdBy: user.id,
        method: chosen,
        revealBankLast4,
      });
    }

    const card = chosen;
    if (!card.hasAddress && !body.address) {
      return await recordBalance(admin, clientId, kind, amountCents, user.id, null, null, ledgerId);
    }
    if (body.address) {
      await stripe.paymentMethods.update(card.id, { billing_details: billing(body.address) });
      await stripe.customers.update(customerId!, {
        name: String(body.address.name ?? "") || undefined,
        address: stripeAddress(body.address),
      });
    }

    let intent: Stripe.PaymentIntent;
    try {
      intent = await stripe.paymentIntents.create({
        amount: amountCents,
        currency: "usd",
        customer: customerId!,
        payment_method: card.id,
        off_session: true,
        confirm: true,
        description: LABELS[kind],
        metadata: { client_id: clientId, fee_kind: kind },
      });
    } catch (e) {
      const err = e as { code?: string; payment_intent?: { id?: string } };
      if (err.payment_intent?.id) {
        try {
          await stripe.paymentIntents.cancel(err.payment_intent.id);
        } catch (_) { /* already closed */ }
      }
      return await recordBalance(admin, clientId, kind, amountCents, user.id, err.payment_intent?.id ?? null, card.id, ledgerId, err.code ?? "card_declined");
    }
    if (intent.status !== "succeeded") {
      try {
        await stripe.paymentIntents.cancel(intent.id);
      } catch (_) { /* requires_action that cannot be finished off-session */ }
      return await recordBalance(admin, clientId, kind, amountCents, user.id, intent.id, card.id, ledgerId, intent.status);
    }

    if (ledgerId) {
      await admin.rpc("settle_ledger_paid", {
        p_id: ledgerId,
        p_payment_intent: intent.id,
        p_payment_method: card.id,
      });
    }

    const { data: profile } = await admin.from("profiles").select("name").eq("id", clientId).maybeSingle();
    await admin.from("charges").insert({
      client_id: clientId,
      client_name: profile?.name ?? "",
      type: kind === "late" ? "late" : "noshow",
      date: new Date().toISOString().slice(0, 10),
      at: new Date().toISOString(),
      amount: amountCents / 100,
      category: "fee",
      description: LABELS[kind],
      trainer_id: user.id,
      payment_method_id: card.id,
      stripe_payment_intent_id: intent.id,
    });
    const dollars = `$${(amountCents / 100).toFixed(2)}`;
    await notifyProfile(admin, clientId, "Fee charged", `A ${dollars} ${LABELS[kind].toLowerCase()} was charged to your card.`, false, {
      type: "fee-charged",
      client_id: clientId,
      kind,
    });
    return json({
      ok: true,
      charged: true,
      amountCents,
      card: presentChargeMethod(card, { revealBankLast4: true }),
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("charge-client failed");
    return json({ error: message }, 400);
  }
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

// deno-lint-ignore no-explicit-any
async function chargeBank(stripe: Stripe, admin: any, opts: {
  clientId: string;
  customerId: string;
  kind: string;
  amountCents: number;
  ledgerId: string;
  createdBy: string;
  revealBankLast4: boolean;
  method: { id: string; type: string; brand: string; last4: string; offSession?: boolean };
}) {
  const { clientId, customerId, kind, amountCents, ledgerId, createdBy, method, revealBankLast4 } = opts;
  if (!(await feeBankTableReady(admin))) {
    return json({
      ok: false,
      error: "Bank payments can't be recorded yet. Ask ONE Fitness to finish the update.",
    }, 400);
  }
  if (ledgerId) {
    const open = await openProcessingFee(admin, ledgerId);
    if (open) {
      return json(staffBankChargeBody({ interpretation: "pending", method, revealBankLast4 }));
    }
  }

  const mandateId = await activeOffSessionMandate(stripe, customerId, method.id);
  if (!mandateId) {
    return json({ ok: false, needsBankReconnect: true, error: BANK_RECONNECT_MESSAGE }, 400);
  }

  const metadata = staffFeeMetadata({
    clientId,
    kind,
    ledgerId: ledgerId || null,
    createdBy,
    paymentMethodId: method.id,
    amountCents,
  });
  const bankFields = bankPaymentIntentFields(mandateId);
  let intent: Stripe.PaymentIntent;
  try {
    intent = await stripe.paymentIntents.create({
      amount: amountCents,
      currency: "usd",
      customer: customerId,
      payment_method: method.id,
      description: LABELS[kind],
      metadata,
      payment_method_types: bankFields.payment_method_types,
      off_session: bankFields.off_session,
      confirm: bankFields.confirm,
      mandate: bankFields.mandate,
    });
  } catch (e) {
    const err = e as { code?: string; message?: string; payment_intent?: Stripe.PaymentIntent };
    const status = err.payment_intent?.status;
    const interpretation = interpretBankIntentStatus(status);
    if (interpretation === "pending" && err.payment_intent) {
      return await finishBankIntent(admin, err.payment_intent, "pending", method, revealBankLast4);
    }
    if (interpretation === "reconnect" || mandateError(err)) {
      if (err.payment_intent?.id) await voidAndCancel(stripe, err.payment_intent.id);
      return json({ ok: false, needsBankReconnect: true, status: status ?? "requires_action", error: BANK_RECONNECT_MESSAGE }, 400);
    }
    if (err.payment_intent && shouldCancelBankIntent(interpretation)) {
      try {
        await stripe.paymentIntents.cancel(err.payment_intent.id);
      } catch (_) { /* already closed */ }
      return await finishBankIntent(admin, err.payment_intent, "failed", method, revealBankLast4);
    }
    return await recordBalance(admin, clientId, kind, amountCents, createdBy, err.payment_intent?.id ?? null, method.id, ledgerId, err.code ?? "bank_declined");
  }

  const interpretation = interpretBankIntentStatus(intent.status);
  if (interpretation === "pending") return await finishBankIntent(admin, intent, "pending", method, revealBankLast4);
  if (interpretation === "paid") return await finishBankIntent(admin, intent, "paid", method, revealBankLast4);
  if (interpretation === "reconnect") {
    await voidAndCancel(stripe, intent.id);
    return json({ ok: false, needsBankReconnect: true, status: intent.status, error: BANK_RECONNECT_MESSAGE }, 400);
  }
  if (shouldCancelBankIntent(interpretation)) {
    try {
      await stripe.paymentIntents.cancel(intent.id);
    } catch (_) { /* a declined debit is already closed */ }
  }
  return await finishBankIntent(admin, intent, "failed", method, revealBankLast4);
}

async function finishBankIntent(
  admin: unknown,
  intent: Stripe.PaymentIntent,
  action: "pending" | "paid" | "failed",
  method: { type: string; brand?: string; last4?: string; hasAddress?: boolean; offSession?: boolean },
  revealBankLast4: boolean,
) {
  const spec = staffFeeSpec(intent);
  if (!spec || spec.error) throw new Error("The fee charge could not be recorded.");
  if (action === "pending") {
    await noteStaffBankFeePending(admin, spec);
    return json(staffBankChargeBody({ interpretation: "pending", method, revealBankLast4 }));
  }
  const settled = await settleStaffBankFee(admin, spec, action);
  return json(staffBankChargeBody({
    interpretation: action === "paid" ? "paid" : "failed",
    method,
    revealBankLast4,
    settled,
  }));
}

async function voidAndCancel(stripe: Stripe, paymentIntentId: string) {
  try {
    await stripe.paymentIntents.update(paymentIntentId, { metadata: { staff_fee: "void" } });
  } catch (_) { /* the cancel below still closes it */ }
  try {
    await stripe.paymentIntents.cancel(paymentIntentId);
  } catch (_) { /* already closed */ }
}

function mandateError(err: { code?: string; message?: string }) {
  const code = String(err.code || "");
  if (code.includes("mandate")) return true;
  return /mandate/i.test(String(err.message || ""));
}

async function activeOffSessionMandate(stripe: Stripe, customerId: string, paymentMethodId: string) {
  let setups: Stripe.SetupIntent[] = [];
  let payments: Stripe.PaymentIntent[] = [];
  try {
    const listed = await stripe.setupIntents.list({ customer: customerId, payment_method: paymentMethodId, limit: 20 });
    setups = listed.data;
  } catch (_) {
    console.error("charge-client: mandate lookup failed");
  }
  try {
    const listed = await stripe.paymentIntents.list({ customer: customerId, limit: 100 });
    payments = listed.data;
  } catch (_) {
    console.error("charge-client: mandate lookup failed");
  }
  const ids = offSessionMandateIds([...setups, ...payments], paymentMethodId);
  for (const id of ids) {
    try {
      const mandate = await stripe.mandates.retrieve(id);
      if (mandateUsableOffSession(mandate)) return id;
    } catch (_) {
      console.error("charge-client: mandate lookup failed");
    }
  }
  return null;
}

async function listChargeMethods(stripe: Stripe, customerId: string) {
  const customer = await stripe.customers.retrieve(customerId);
  if ("deleted" in customer && customer.deleted) return [];
  const fallback = (customer as Stripe.Customer).invoice_settings?.default_payment_method;
  const defaultId = typeof fallback === "string" ? fallback : fallback?.id ?? null;
  const [cards, banks] = await Promise.all([
    stripe.paymentMethods.list({ customer: customerId, type: "card", limit: 20 }),
    stripe.paymentMethods.list({ customer: customerId, type: "us_bank_account", limit: 20 }),
  ]);
  const methods = [];
  for (const pm of [...cards.data, ...banks.data]) {
    const normalized = normalizeSavedMethod(pm, defaultId);
    if (normalized) methods.push(normalized);
  }
  return methods;
}

// No card, a decline, or a bank check that was not finished. The fee is
// recorded either way. A second try for the same ledger row does not add it again.
// deno-lint-ignore no-explicit-any
async function recordBalance(
  admin: any,
  clientId: string,
  kind: string,
  amountCents: number,
  createdBy: string,
  paymentIntentId: string | null,
  paymentMethodId: string | null,
  ledgerId: string,
  code?: string,
) {
  if (ledgerId) {
    const { data: row } = await admin.from("clients").select("balance_cents").eq("profile_id", clientId).maybeSingle();
    return json({
      ok: false,
      balanceRecorded: true,
      alreadyRecorded: true,
      optionalCard: true,
      ledgerId,
      balanceCents: row?.balance_cents ?? null,
      amountCents,
      code: code ?? null,
    });
  }
  const feeType = kind === "close" ? "close" : kind === "noshow" ? "noshow" : "late";
  const { data: recorded, error } = await admin.rpc("record_unpaid_fee", {
    p_client: clientId,
    p_type: feeType,
    p_amount_cents: amountCents,
    p_booking: null,
    p_created_by: createdBy,
    p_stripe_payment_intent: paymentIntentId,
    p_stripe_payment_method: paymentMethodId,
  });
  if (error) throw new Error(error.message);
  const owed = Math.abs(Number(recorded?.balanceCents ?? amountCents));
  const dollars = `$${(owed / 100).toFixed(2)}`;
  await notifyProfile(
    admin,
    clientId,
    "Outstanding balance",
    `You have an outstanding balance of ${dollars}. Please pay your balance to book sessions.`,
    false,
    { type: "outstanding-balance", client_id: clientId, kind },
  );
  return json({
    ok: false,
    balanceRecorded: true,
    optionalCard: true,
    ledgerId: recorded?.ledgerId ?? null,
    balanceCents: recorded?.balanceCents ?? null,
    amountCents,
    code: code ?? null,
  });
}

// deno-lint-ignore no-explicit-any
async function loadFeeAmounts(admin: any) {
  const { data } = await admin.from("platform_settings").select("data").eq("id", "global").maybeSingle();
  return feeAmounts(data?.data?.scheduling) as Record<string, number>;
}

function billing(address: Record<string, string>) {
  return { name: address.name, address: stripeAddress(address) };
}

function stripeAddress(address: Record<string, string>) {
  return {
    line1: address.line1,
    line2: address.line2 || undefined,
    city: address.city,
    state: address.state,
    postal_code: address.postal_code,
    country: address.country || "US",
  };
}

// deno-lint-ignore no-explicit-any
async function ensureCustomer(stripe: Stripe, admin: any, clientId: string, existing: string | null) {
  if (existing) return existing;
  const { data: profile } = await admin.from("profiles").select("email, name").eq("id", clientId).maybeSingle();
  const customer = await stripe.customers.create({
    email: profile?.email ?? undefined,
    name: profile?.name ?? undefined,
    metadata: { profile_id: clientId },
  });
  await admin.from("clients").update({ stripe_customer_id: customer.id }).eq("profile_id", clientId);
  return customer.id;
}
