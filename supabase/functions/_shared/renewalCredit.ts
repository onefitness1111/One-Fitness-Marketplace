// Applies a positive account balance to one subscription renewal invoice.
// The subscription price is not changed. A freeze, a paused collection,
// and a $0 invoice are left alone.
import { renewalCreditAllowed, renewalCreditCents } from "./accountCredit.mjs";
import { pacificToday } from "./membershipFreeze.mjs";
import { clientBySubscription } from "./planEnrollments.ts";
import { subscriptionIdFromInvoice } from "./stripeSubscriptionRef.mjs";

// deno-lint-ignore no-explicit-any
type Admin = any;
// deno-lint-ignore no-explicit-any
type Invoice = any;

function freezeCoversToday(endsAt: unknown): boolean {
  if (!endsAt) return false;
  const end = String(endsAt).slice(0, 10);
  return end >= pacificToday();
}

export async function applyRenewalCredit(admin: Admin, stripe: {
  subscriptions: { retrieve: (id: string) => Promise<{ pause_collection?: unknown }> };
  invoiceItems: { create: (body: Record<string, unknown>, opts: { idempotencyKey: string }) => Promise<unknown> };
}, invoice: Invoice): Promise<number> {
  const subscriptionId = subscriptionIdFromInvoice(invoice);
  if (!subscriptionId || !invoice?.id) return 0;
  if (invoice.billing_reason !== "subscription_cycle") return 0;
  if (invoice.status !== "draft") return 0;
  if (!(Number(invoice.amount_due) > 0)) return 0;

  const client = await clientBySubscription(
    admin,
    subscriptionId,
    "profile_id, balance_cents, membership_paused, membership_freeze_ends_at",
  );
  if (!client?.profile_id) return 0;
  const frozen = client.membership_paused === true || freezeCoversToday(client.membership_freeze_ends_at);
  if (!renewalCreditAllowed({
    billingReason: invoice.billing_reason,
    amountDue: invoice.amount_due,
    status: invoice.status,
    paused: false,
    frozen,
    balanceCents: client.balance_cents,
  })) return 0;

  let paused = false;
  try {
    const sub = await stripe.subscriptions.retrieve(subscriptionId);
    paused = Boolean(sub.pause_collection);
  } catch (err) {
    console.error("renewal credit: couldn't read the subscription:", err instanceof Error ? err.message : String(err));
    return 0;
  }
  if (paused) return 0;

  const max = renewalCreditCents(client.balance_cents, invoice.amount_due);
  if (max <= 0) return 0;
  const source = `invoice-credit:${invoice.id}`;
  const { data, error } = await admin.rpc("apply_account_credit", {
    p_client: client.profile_id,
    p_max_cents: max,
    p_source: source,
    p_note: "Account credit applied to renewal",
  });
  if (error) throw new Error(error.message);
  const result = (data ?? {}) as { cents?: number; already?: boolean };
  const cents = Number(result.cents ?? 0);
  if (cents <= 0 || result.already === true) return 0;

  const customer = typeof invoice.customer === "string" ? invoice.customer : invoice.customer?.id;
  if (!customer) {
    await admin.rpc("release_account_credit", { p_client: client.profile_id, p_source: source });
    return 0;
  }
  try {
    await stripe.invoiceItems.create({
      customer,
      invoice: invoice.id,
      amount: -cents,
      currency: invoice.currency || "usd",
      description: "Account credit",
    }, { idempotencyKey: `account-credit-${invoice.id}` });
  } catch (err) {
    await admin.rpc("release_account_credit", { p_client: client.profile_id, p_source: source });
    throw err;
  }
  return cents;
}

export async function releaseRenewalCredit(admin: Admin, invoice: Invoice) {
  const subscriptionId = subscriptionIdFromInvoice(invoice);
  if (!subscriptionId || !invoice?.id) return;
  const client = await clientBySubscription(admin, subscriptionId, "profile_id");
  if (!client?.profile_id) return;
  await admin.rpc("release_account_credit", {
    p_client: client.profile_id,
    p_source: `invoice-credit:${invoice.id}`,
  });
}
