// Owner/admin retry of a failed Stripe invoice that is still open.
// Pays that exact invoice with Stripe invoices.pay, bound to the payment
// method the admin confirmed. Never creates a new charge, PaymentIntent,
// or invoice.
//
// Deploy after the invoice_payment_retry_audit migration, with the login
// check on. Do not deploy from this change until go-live:
//   supabase functions deploy retry-invoice-payment
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  classifyInvoicePay,
  confirmationIsStale,
  invoiceRetryBlock,
  isOwnerOrAdmin,
  paymentIntentIdOf,
  paymentMethodIsAttached,
  paymentMethodSummary,
  retryEligible,
  retryIdempotencyKey,
} from "../_shared/retryInvoicePayment.mjs";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const LOCK_STALE_MS = 2 * 60 * 1000;

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  let admin: ReturnType<typeof createClient> | null = null;
  let lockedInvoiceId: string | null = null;
  try {
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "details");
    const clientId = String(body.clientId ?? "");
    const requestedInvoiceId = String(body.invoiceId ?? "").trim();
    const confirmedInvoiceId = String(body.confirmedInvoiceId ?? "").trim();
    const confirmedPaymentMethodId = String(body.confirmedPaymentMethodId ?? "").trim();
    const confirmedAmountDueCents = body.confirmedAmountDueCents == null
      ? null
      : Number(body.confirmedAmountDueCents);
    if (!clientId) return json({ ok: false, error: "Choose a client.", code: "client_required" }, 400);

    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await authed.auth.getUser();
    if (!user) return json({ ok: false, error: "Not signed in.", code: "not_signed_in" }, 401);

    admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const { data: me } = await admin.from("profiles").select("role, name").eq("id", user.id).maybeSingle();
    if (!isOwnerOrAdmin(me?.role)) {
      return json({ ok: false, error: "Only the owner or an admin can retry a payment.", code: "not_owner" }, 403);
    }

    const { data: clientRow } = await admin.from("clients")
      .select("profile_id, stripe_customer_id, stripe_subscription_id, outstanding_invoice_id, outstanding_invoice_url, outstanding_balance_cents, has_outstanding_balance, membership_paused, membership_paused_at, membership_freeze_ends_at")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (!clientRow) return json({ ok: false, error: "That client was not found.", code: "client_not_found" }, 404);

    const { data: profile } = await admin.from("profiles").select("name").eq("id", clientId).maybeSingle();
    const clientName = String(profile?.name || "Client");

    const secret = Deno.env.get("STRIPE_SECRET_KEY");
    if (!secret) return json({ ok: false, error: "Card payments aren't set up yet.", code: "stripe_unconfigured" }, 400);
    const stripe = new Stripe(secret, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });

    const invoiceId = requestedInvoiceId || confirmedInvoiceId || String(clientRow.outstanding_invoice_id ?? "");
    if (!invoiceId) {
      return json({ ok: false, error: "This client has no failed invoice to retry.", code: "invoice_not_found" }, 404);
    }

    const invoice = await stripe.invoices.retrieve(invoiceId, { expand: ["payment_intent"] });
    const customerId = typeof invoice.customer === "string" ? invoice.customer : invoice.customer?.id ?? null;
    if (clientRow.stripe_customer_id && customerId && clientRow.stripe_customer_id !== customerId) {
      return json({ ok: false, error: "That invoice does not belong to this client.", code: "invoice_mismatch" }, 409);
    }

    const paymentIntent = await loadPaymentIntent(stripe, invoice);
    const method = await savedPaymentMethod(stripe, customerId, invoice);
    const details = detailsBody({
      clientId,
      clientName,
      invoice,
      clientRow,
      paymentIntent,
      method,
      customerId,
    });

    if (action === "details") return json({ ok: true, ...details });
    if (action !== "retry") return json({ ok: false, error: "Unknown action.", code: "unknown_action" }, 400);

    if (!confirmedInvoiceId || confirmedAmountDueCents == null || !Number.isFinite(confirmedAmountDueCents) || !confirmedPaymentMethodId) {
      return json({
        ok: false,
        error: "Confirm the invoice, amount due, and payment method before retrying.",
        code: "confirmation_required",
      }, 400);
    }

    const confirmedMethod = await loadConfirmedPaymentMethod(stripe, confirmedPaymentMethodId);
    if (confirmationIsStale({
      invoice,
      paymentMethod: confirmedMethod,
      confirmedInvoiceId,
      confirmedAmountDueCents,
      confirmedPaymentMethodId,
    }) || !paymentMethodIsAttached(confirmedMethod, customerId)) {
      return json({
        ok: false,
        error: "The invoice or payment method changed. Confirm the refreshed details before retrying.",
        code: "confirmation_stale",
        ...details,
      }, 409);
    }

    const block = invoiceRetryBlock({
      invoice,
      client: clientRow,
      paymentIntent,
      paymentMethod: confirmedMethod,
      customerId,
    });
    if (block) {
      await writeAudit(admin, {
        invoiceId,
        clientId,
        adminUserId: user.id,
        adminName: me?.name ?? null,
        outcome: block.outcome ?? "rejected",
        declineReason: block.code,
        hostedInvoiceUrl: invoice.hosted_invoice_url ?? null,
        paymentIntentId: paymentIntent?.id ?? paymentIntentIdOf(invoice),
        confirmedPaymentMethodId,
        confirmedAmountDueCents,
      });
      if (block.outcome === "processing" || block.outcome === "needs_customer_action") {
        return json({
          ok: true,
          outcome: block.outcome,
          message: block.outcome === "processing" ? "Processing" : "Needs customer action",
          detail: block.message,
          hostedInvoiceUrl: invoice.hosted_invoice_url ?? clientRow.outstanding_invoice_url ?? null,
          code: block.code,
        });
      }
      return json({ ok: false, error: block.message, code: block.code }, 409);
    }

    const claimed = await claimLock(admin, invoiceId, user.id);
    if (!claimed) {
      await writeAudit(admin, {
        invoiceId,
        clientId,
        adminUserId: user.id,
        adminName: me?.name ?? null,
        outcome: "processing",
        declineReason: "retry_in_flight",
        hostedInvoiceUrl: invoice.hosted_invoice_url ?? null,
        paymentIntentId: paymentIntent?.id ?? paymentIntentIdOf(invoice),
        confirmedPaymentMethodId,
        confirmedAmountDueCents,
      });
      return json({
        ok: true,
        outcome: "processing",
        message: "Processing",
        detail: "A retry for this invoice is already in progress.",
        hostedInvoiceUrl: invoice.hosted_invoice_url ?? null,
        code: "retry_in_flight",
      });
    }
    lockedInvoiceId = invoiceId;

    // Recheck Stripe after the lock so a webhook or Smart Retry cannot sneak in.
    const fresh = await stripe.invoices.retrieve(invoiceId, { expand: ["payment_intent"] });
    const freshIntent = await loadPaymentIntent(stripe, fresh);
    const freshMethod = await loadConfirmedPaymentMethod(stripe, confirmedPaymentMethodId);
    const freshDetails = detailsBody({
      clientId,
      clientName,
      invoice: fresh,
      clientRow,
      paymentIntent: freshIntent,
      method: freshMethod,
      customerId,
    });
    if (confirmationIsStale({
      invoice: fresh,
      paymentMethod: freshMethod,
      confirmedInvoiceId,
      confirmedAmountDueCents,
      confirmedPaymentMethodId,
    }) || !paymentMethodIsAttached(freshMethod, customerId)) {
      return json({
        ok: false,
        error: "The invoice or payment method changed. Confirm the refreshed details before retrying.",
        code: "confirmation_stale",
        ...freshDetails,
      }, 409);
    }
    const freshBlock = invoiceRetryBlock({
      invoice: fresh,
      client: clientRow,
      paymentIntent: freshIntent,
      paymentMethod: freshMethod,
      customerId,
    });
    if (freshBlock) {
      await writeAudit(admin, {
        invoiceId,
        clientId,
        adminUserId: user.id,
        adminName: me?.name ?? null,
        outcome: freshBlock.outcome ?? "rejected",
        declineReason: freshBlock.code,
        hostedInvoiceUrl: fresh.hosted_invoice_url ?? null,
        paymentIntentId: freshIntent?.id ?? paymentIntentIdOf(fresh),
        confirmedPaymentMethodId,
        confirmedAmountDueCents,
      });
      if (freshBlock.outcome === "processing" || freshBlock.outcome === "needs_customer_action") {
        return json({
          ok: true,
          outcome: freshBlock.outcome,
          message: freshBlock.outcome === "processing" ? "Processing" : "Needs customer action",
          detail: freshBlock.message,
          hostedInvoiceUrl: fresh.hosted_invoice_url ?? null,
          code: freshBlock.code,
        });
      }
      return json({ ok: false, error: freshBlock.message, code: freshBlock.code }, 409);
    }

    const idempotencyKey = retryIdempotencyKey(
      fresh.id,
      fresh.attempt_count,
      confirmedPaymentMethodId,
    );

    let paidInvoice = fresh;
    let payError: { code?: string; message?: string; decline_code?: string } | null = null;
    try {
      paidInvoice = await stripe.invoices.pay(
        fresh.id,
        { payment_method: confirmedPaymentMethodId, off_session: true },
        { idempotencyKey },
      );
    } catch (err) {
      payError = stripeError(err);
      try {
        paidInvoice = await stripe.invoices.retrieve(invoiceId, { expand: ["payment_intent"] });
      } catch (_) { /* keep the invoice we already had */ }
    }

    const paidIntent = await loadPaymentIntent(stripe, paidInvoice);
    const classified = classifyInvoicePay({ invoice: paidInvoice, paymentIntent: paidIntent, error: payError });

    if (classified.outcome === "succeeded") {
      await clearOutstandingIfMatch(admin, clientId, invoiceId);
    }

    await writeAudit(admin, {
      invoiceId,
      clientId,
      adminUserId: user.id,
      adminName: me?.name ?? null,
      outcome: classified.outcome,
      declineReason: classified.declineReason ?? null,
      hostedInvoiceUrl: classified.hostedInvoiceUrl ?? paidInvoice.hosted_invoice_url ?? null,
      paymentIntentId: paidIntent?.id ?? paymentIntentIdOf(paidInvoice),
      confirmedPaymentMethodId,
      confirmedAmountDueCents,
    });

    return json({
      ok: true,
      outcome: classified.outcome,
      message: classified.message,
      declineReason: classified.declineReason ?? null,
      hostedInvoiceUrl: classified.hostedInvoiceUrl ?? paidInvoice.hosted_invoice_url ?? null,
      amountCents: paidInvoice.amount_remaining ?? paidInvoice.amount_due ?? details.amountDueCents,
      invoiceId,
      clientName,
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("retry-invoice-payment failed:", message);
    return json({ ok: false, error: "The payment retry could not be completed.", code: "retry_failed" }, 400);
  } finally {
    if (admin && lockedInvoiceId) {
      try {
        await admin.from("invoice_retry_locks").delete().eq("invoice_id", lockedInvoiceId);
      } catch (_) { /* the stale-lock window still clears it */ }
    }
  }
});

function detailsBody({
  clientId,
  clientName,
  invoice,
  clientRow,
  paymentIntent,
  method,
  customerId,
}: {
  clientId: string;
  clientName: string;
  invoice: Stripe.Invoice;
  clientRow: Record<string, unknown>;
  paymentIntent: Stripe.PaymentIntent | null;
  method: Stripe.PaymentMethod | null;
  customerId: string | null;
}) {
  const summary = paymentMethodSummary(method);
  const block = invoiceRetryBlock({
    invoice,
    client: clientRow,
    paymentIntent,
    paymentMethod: method,
    customerId,
  });
  const amountDueCents = Number(invoice.amount_due ?? invoice.amount_remaining ?? 0);
  return {
    clientId,
    clientName,
    invoiceId: invoice.id,
    status: invoice.status,
    paid: invoice.paid === true || invoice.status === "paid",
    attempted: invoice.attempted === true,
    amountDueCents,
    hostedInvoiceUrl: invoice.hosted_invoice_url ?? clientRow.outstanding_invoice_url ?? null,
    paymentMethod: summary,
    paymentIntentStatus: paymentIntent?.status ?? null,
    retryEligible: retryEligible({
      invoice,
      client: clientRow,
      paymentIntent,
      paymentMethod: method,
      customerId,
    }),
    blockCode: block?.code ?? null,
    blockMessage: block?.message ?? null,
    membershipPaused: clientRow.membership_paused === true,
  };
}

async function loadPaymentIntent(stripe: Stripe, invoice: Stripe.Invoice) {
  const id = paymentIntentIdOf(invoice);
  if (!id) return null;
  try {
    return await stripe.paymentIntents.retrieve(id);
  } catch (_) {
    const raw = invoice.payment_intent;
    if (raw && typeof raw === "object") return raw as Stripe.PaymentIntent;
    return null;
  }
}

async function loadConfirmedPaymentMethod(stripe: Stripe, paymentMethodId: string) {
  if (!paymentMethodId) return null;
  try {
    return await stripe.paymentMethods.retrieve(paymentMethodId);
  } catch (_) {
    return null;
  }
}

async function savedPaymentMethod(
  stripe: Stripe,
  customerId: string | null,
  invoice: Stripe.Invoice,
) {
  const invoiceDefault = invoice.default_payment_method;
  const invoicePmId = typeof invoiceDefault === "string" ? invoiceDefault : invoiceDefault?.id ?? null;
  if (invoicePmId) {
    const method = await loadConfirmedPaymentMethod(stripe, invoicePmId);
    if (paymentMethodIsAttached(method, customerId)) return method;
  }
  if (!customerId) return null;
  try {
    const customer = await stripe.customers.retrieve(customerId);
    if (!("deleted" in customer && customer.deleted)) {
      const d = (customer as Stripe.Customer).invoice_settings?.default_payment_method;
      const id = typeof d === "string" ? d : d?.id ?? null;
      if (id) {
        const method = await loadConfirmedPaymentMethod(stripe, id);
        if (paymentMethodIsAttached(method, customerId)) return method;
      }
    }
  } catch (_) { /* no default */ }
  return null;
}

async function claimLock(admin: ReturnType<typeof createClient>, invoiceId: string, adminId: string) {
  const staleBefore = new Date(Date.now() - LOCK_STALE_MS).toISOString();
  await admin.from("invoice_retry_locks").delete().eq("invoice_id", invoiceId).lt("locked_at", staleBefore);
  const { error } = await admin.from("invoice_retry_locks").insert({
    invoice_id: invoiceId,
    locked_by: adminId,
    locked_at: new Date().toISOString(),
  });
  if (!error) return true;
  if ((error as { code?: string }).code === "23505") return false;
  throw new Error(error.message);
}

async function writeAudit(
  admin: ReturnType<typeof createClient>,
  row: {
    invoiceId: string;
    clientId: string;
    adminUserId: string;
    adminName: string | null;
    outcome: string;
    declineReason: string | null;
    hostedInvoiceUrl: string | null;
    paymentIntentId: string | null;
    confirmedPaymentMethodId?: string | null;
    confirmedAmountDueCents?: number | null;
  },
) {
  const { error } = await admin.from("invoice_payment_retry_audit").insert({
    invoice_id: row.invoiceId,
    client_id: row.clientId,
    admin_user_id: row.adminUserId,
    admin_name: row.adminName,
    outcome: row.outcome,
    decline_reason: row.declineReason,
    hosted_invoice_url: row.hostedInvoiceUrl,
    stripe_payment_intent_id: row.paymentIntentId,
    confirmed_payment_method_id: row.confirmedPaymentMethodId ?? null,
    confirmed_amount_cents: row.confirmedAmountDueCents ?? null,
    created_at: new Date().toISOString(),
  });
  if (error) console.error("retry-invoice-payment audit failed:", error.message);
}

async function clearOutstandingIfMatch(
  admin: ReturnType<typeof createClient>,
  clientId: string,
  invoiceId: string,
) {
  const { data } = await admin.from("clients")
    .select("outstanding_invoice_id")
    .eq("profile_id", clientId)
    .maybeSingle();
  if (data?.outstanding_invoice_id && data.outstanding_invoice_id !== invoiceId) return;
  await admin.from("clients").update({
    has_outstanding_balance: false,
    outstanding_balance_cents: null,
    outstanding_invoice_id: null,
    outstanding_invoice_url: null,
    outstanding_since: null,
  }).eq("profile_id", clientId);
}

function stripeError(err: unknown) {
  const e = err as { code?: string; message?: string; decline_code?: string; raw?: { code?: string; message?: string; decline_code?: string } };
  return {
    code: e.code ?? e.raw?.code,
    decline_code: e.decline_code ?? e.raw?.decline_code,
    message: e.message ?? e.raw?.message,
  };
}
