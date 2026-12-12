// The owner collects the balance a client already owes, on the card or
// US bank account Stripe already has. It does not create a fee.
// A bank debit stays processing until the bank accepts it. A second
// collect is refused while one is processing.
//
// Deploy after the balance_collections migration, with the login check on:
//   supabase functions deploy collect-balance
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  bankPaymentIntentFields,
  interpretBankIntentStatus,
  legacyChargeMethod,
  mandateUsableOffSession,
  normalizeSavedMethod,
  offSessionMandateIds,
  shouldCancelBankIntent,
} from "../_shared/feeBankCharge.mjs";
import { BALANCE_BANK_PENDING_MESSAGE } from "../_shared/sessionFeeCopy.mjs";
import { creditBalancePayment, failBalanceCollection, openBalanceAttempt } from "../_shared/balanceCollection.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  let holdId: string | null = null;
  let admin: ReturnType<typeof createClient> | null = null;
  try {
    const body = await req.json().catch(() => ({}));
    const clientId = String(body.clientId ?? "");
    if (!clientId) throw new Error("Choose a client.");

    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await authed.auth.getUser();
    if (!user) throw new Error("Not signed in.");
    admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    if (me?.role !== "owner") throw new Error("Only the owner can collect a balance.");

    const { data: clientRow } = await admin.from("clients")
      .select("stripe_customer_id, balance_cents")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (!clientRow) throw new Error("That client was not found.");
    const owed = -Math.min(Number(clientRow.balance_cents ?? 0), 0);
    if (owed <= 0) throw new Error("This client doesn't owe a balance.");

    const secret = Deno.env.get("STRIPE_SECRET_KEY");
    if (!secret) throw new Error("Card payments aren't set up yet.");
    const stripe = new Stripe(secret, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });

    const open = await openBalanceAttempt(admin, stripe, clientId);
    if (open?.pending) return json({ ok: true, pending: true, processing: true, paid: false, message: BALANCE_BANK_PENDING_MESSAGE });
    if (open?.paid) return json({ ok: true, paid: true, amountCents: open.amountCents, balanceCents: open.balanceCents });

    const { data: started, error: holdErr } = await admin.rpc("start_balance_collection", {
      p_client: clientId,
      p_amount: owed,
      p_created_by: user.id,
    });
    if (holdErr) throw new Error(holdErr.message);
    if (!started) return json({ ok: true, pending: true, processing: true, paid: false, message: BALANCE_BANK_PENDING_MESSAGE });
    holdId = String(started);

    const customerId = clientRow.stripe_customer_id as string | null;
    if (!customerId) {
      await closeHold(admin, holdId);
      return json({ ok: false, error: "No card or bank on file." }, 400);
    }
    const chosen = await savedMethod(stripe, customerId);
    if (!chosen) {
      await closeHold(admin, holdId);
      return json({ ok: false, error: "No card or bank on file." }, 400);
    }

    const metadata = {
      purpose: "balance",
      kind: "balance_payment",
      profile_id: clientId,
      client_id: clientId,
      balance_cents: String(owed),
    };
    let intent: Stripe.PaymentIntent;
    try {
    if (chosen.type === "bank") {
      const bankFields = bankPaymentIntentFields(chosen.mandateId);
      intent = await stripe.paymentIntents.create({
        amount: owed,
        currency: "usd",
        customer: customerId,
        payment_method: chosen.id,
        description: "Outstanding balance",
        metadata,
        payment_method_types: bankFields.payment_method_types,
        off_session: bankFields.off_session,
        confirm: bankFields.confirm,
        mandate: bankFields.mandate,
      }, { idempotencyKey: `balance-collect-${holdId}` });
    } else {
      intent = await stripe.paymentIntents.create({
        amount: owed,
        currency: "usd",
        customer: customerId,
        payment_method: chosen.id,
        off_session: true,
        confirm: true,
        description: "Outstanding balance",
        metadata,
      }, { idempotencyKey: `balance-collect-${holdId}` });
    }
    } catch (createErr) {
      const err = createErr as { payment_intent?: Stripe.PaymentIntent };
      if (err.payment_intent?.id) {
        await admin.from("balance_collections").update({ payment_intent_id: err.payment_intent.id }).eq("id", holdId);
        if (err.payment_intent.status === "processing") {
          return json({ ok: true, pending: true, processing: true, paid: false, message: BALANCE_BANK_PENDING_MESSAGE });
        }
      }
      if (holdId) await closeHold(admin, holdId);
      holdId = null;
      throw createErr;
    }
    await admin.from("balance_collections").update({ payment_intent_id: intent.id }).eq("id", holdId);
    holdId = null;

    const interpreted = interpretBankIntentStatus(intent.status);
    if (interpreted === "pending") {
      return json({ ok: true, pending: true, processing: true, paid: false, message: BALANCE_BANK_PENDING_MESSAGE });
    }
    if (interpreted === "paid" || intent.status === "succeeded") {
      const settled = await creditBalancePayment(admin, intent);
      return json({
        ok: true,
        paid: true,
        processing: false,
        amountCents: settled?.amountCents ?? owed,
        balanceCents: settled?.balanceCents ?? null,
        message: chosen.type === "bank"
          ? `Charged $${(owed / 100).toFixed(2)} to the bank account on file.`
          : `Charged $${(owed / 100).toFixed(2)} to the card on file.`,
      });
    }
    if (shouldCancelBankIntent(interpreted)) {
      try { await stripe.paymentIntents.cancel(intent.id); } catch (_) { /* already closed */ }
    }
    await failBalanceCollection(admin, intent.id);
    return json({ ok: false, error: "The charge didn't go through. The balance is unchanged." }, 400);
  } catch (e) {
    if (admin && holdId) await closeHold(admin, holdId);
    const message = e instanceof Error ? e.message : String(e);
    return json({ ok: false, error: message }, 400);
  }
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

// deno-lint-ignore no-explicit-any
async function closeHold(admin: any, holdId: string) {
  await admin.from("balance_collections").update({
    status: "failed",
    settled_at: new Date().toISOString(),
  }).eq("id", holdId).eq("status", "processing");
}

async function savedMethod(stripe: Stripe, customerId: string) {
  const customer = await stripe.customers.retrieve(customerId);
  if ("deleted" in customer && customer.deleted) return null;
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
  const picked = legacyChargeMethod(methods);
  if (!picked) return null;
  if (picked.type !== "bank") return picked;
  const mandateId = await activeMandate(stripe, customerId, picked.id);
  if (!mandateId) return null;
  return { ...picked, mandateId };
}

async function activeMandate(stripe: Stripe, customerId: string, paymentMethodId: string) {
  let setups: Stripe.SetupIntent[] = [];
  let payments: Stripe.PaymentIntent[] = [];
  try {
    const listed = await stripe.setupIntents.list({ customer: customerId, payment_method: paymentMethodId, limit: 20 });
    setups = listed.data;
  } catch (_) { /* no mandate */ }
  try {
    const listed = await stripe.paymentIntents.list({ customer: customerId, limit: 100 });
    payments = listed.data;
  } catch (_) { /* no mandate */ }
  for (const id of offSessionMandateIds([...setups, ...payments], paymentMethodId)) {
    try {
      const mandate = await stripe.mandates.retrieve(id);
      if (mandateUsableOffSession(mandate)) return id;
    } catch (_) { /* skip */ }
  }
  return null;
}
