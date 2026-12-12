// A payment of money the client already owes. The balance moves when the
// payment succeeds. A bank debit that is still processing does not.
import { balanceCreditCents, balancePayerId, isBalancePayment } from "./balancePayment.mjs";
import { BALANCE_BANK_PENDING_MESSAGE } from "./sessionFeeCopy.mjs";

// deno-lint-ignore no-explicit-any
type Admin = any;
// deno-lint-ignore no-explicit-any
type Intent = any;

export function balancePendingBody() {
  return {
    ok: true,
    pending: true,
    processing: true,
    paid: false,
    message: BALANCE_BANK_PENDING_MESSAGE,
    // The installed app shows this field and ignores pending.
    error: BALANCE_BANK_PENDING_MESSAGE,
  };
}

export async function failBalanceCollection(admin: Admin, paymentIntentId: string | null | undefined) {
  if (!paymentIntentId) return;
  await admin.from("balance_collections").update({
    status: "failed",
    settled_at: new Date().toISOString(),
  }).eq("payment_intent_id", paymentIntentId).eq("status", "processing");
}

/// Credits the owed amount once and writes one receipt. A second call for
/// the same PaymentIntent does not add the money again.
export async function creditBalancePayment(admin: Admin, pi: Intent) {
  const meta = (pi?.metadata ?? {}) as Record<string, string>;
  if (!isBalancePayment(meta)) return null;
  const clientId = balancePayerId(meta);
  if (!clientId || !pi?.id) return null;
  const { data: row } = await admin.from("balance_collections")
    .select("amount_cents")
    .eq("payment_intent_id", pi.id)
    .maybeSingle();
  const cents = balanceCreditCents({
    metadata: meta,
    paidCents: pi.amount_received || pi.amount,
    intendedCents: row?.amount_cents,
  });
  if (cents <= 0) return null;
  const pm = typeof pi.payment_method === "string" ? pi.payment_method : pi.payment_method?.id ?? null;
  const { data: newBalance, error } = await admin.rpc("apply_balance_payment", {
    p_client: clientId,
    p_amount_cents: cents,
    p_payment_intent: pi.id,
    p_payment_method: pm,
  });
  if (error) throw new Error(error.message);
  await admin.from("balance_collections").update({
    status: "succeeded",
    settled_at: new Date().toISOString(),
  }).eq("payment_intent_id", pi.id).eq("status", "processing");
  const { data: existing } = await admin.from("charges").select("id")
    .eq("stripe_payment_intent_id", pi.id)
    .eq("category", "Balance payment")
    .maybeSingle();
  if (!existing) {
    const { data: payer } = await admin.from("profiles").select("name").eq("id", clientId).maybeSingle();
    const now = new Date();
    await admin.from("charges").insert({
      client_id: clientId,
      client_name: payer?.name ?? "",
      type: "purchase",
      date: now.toISOString().slice(0, 10),
      at: now.toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }),
      amount: cents / 100,
      category: "Balance payment",
      description: "Paid outstanding balance",
      stripe_payment_intent_id: pi.id,
      payment_method_id: pm,
    });
  }
  return { clientId, amountCents: cents, balanceCents: newBalance ?? null };
}

/// If a collect is already with the bank, leave it. If an earlier attempt
/// never started a debit, close it so a new one can begin.
export async function openBalanceAttempt(admin: Admin, stripe: Intent, clientId: string) {
  const { data: row } = await admin.from("balance_collections")
    .select("id, payment_intent_id, amount_cents, created_at, status")
    .eq("client_id", clientId)
    .eq("status", "processing")
    .maybeSingle();
  if (!row) return null;
  if (!row.payment_intent_id) {
    const age = Date.now() - new Date(row.created_at).getTime();
    if (age < 2 * 60 * 1000) return { pending: true, amountCents: row.amount_cents };
    await admin.from("balance_collections").update({
      status: "failed",
      settled_at: new Date().toISOString(),
    }).eq("id", row.id);
    return null;
  }
  const intent = await stripe.paymentIntents.retrieve(row.payment_intent_id);
  if (intent.status === "processing") return { pending: true, amountCents: row.amount_cents };
  if (intent.status === "succeeded") {
    const settled = await creditBalancePayment(admin, intent);
    return { paid: true, amountCents: settled?.amountCents ?? row.amount_cents, balanceCents: settled?.balanceCents ?? null };
  }
  await failBalanceCollection(admin, intent.id);
  return null;
}
