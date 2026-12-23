// Owner/admin backfill of missing billingPeriodStart / End / InvoiceId
// from verified paid Stripe subscription invoices. Defaults to dry-run.
// Skips unpaid, past_due, voided, and frozen renewals. Does not grant a
// new session allowance beyond writing the verified period keys.
//
//   supabase functions deploy backfill-membership-billing-period
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  isOwnerOrAdmin,
  planBackfillForEnrollment,
} from "../_shared/membershipBillingBackfill.mjs";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const body = await req.json().catch(() => ({}));
    const dryRun = body.dryRun !== false && body.apply !== true;
    const onlyClientId = String(body.clientId ?? "").trim();

    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await authed.auth.getUser();
    if (!user) return json({ ok: false, error: "Not signed in.", code: "not_signed_in" }, 401);

    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    if (!isOwnerOrAdmin(me?.role)) {
      return json({ ok: false, error: "Only the owner or an admin can backfill billing periods.", code: "not_owner" }, 403);
    }

    const secret = Deno.env.get("STRIPE_SECRET_KEY");
    if (!secret) return json({ ok: false, error: "Card payments aren't set up yet.", code: "stripe_unconfigured" }, 400);
    const stripe = new Stripe(secret, { apiVersion: "2024-06-20", httpClient: Stripe.createFetchHttpClient() });

    let query = admin.from("clients").select(
      "profile_id, plans, stripe_customer_id, stripe_subscription_id, membership_paused, has_outstanding_balance",
    );
    if (onlyClientId) query = query.eq("profile_id", onlyClientId);
    const { data: clients, error } = await query;
    if (error) throw error;

    const results: Record<string, unknown>[] = [];
    let written = 0;
    for (const client of clients ?? []) {
      const plans = Array.isArray(client.plans) ? client.plans : [];
      if (plans.length === 0) continue;
      const frozen = client.membership_paused === true;
      let changed = false;
      const next = [];
      for (const entry of plans) {
        const subscriptionId = String(entry?.subscriptionId || client.stripe_subscription_id || "");
        if (!subscriptionId || entry?.status !== "active") {
          next.push(entry);
          continue;
        }
        let invoices: Stripe.Invoice[] = [];
        let subscriptionStatus: string | null = null;
        try {
          const listed = await stripe.invoices.list({ subscription: subscriptionId, limit: 12 });
          invoices = listed.data ?? [];
          const sub = await stripe.subscriptions.retrieve(subscriptionId);
          subscriptionStatus = sub.status ?? null;
        } catch (e) {
          results.push({
            clientId: client.profile_id,
            planId: entry?.planId ?? null,
            subscriptionId,
            changed: false,
            reason: e instanceof Error ? e.message : "stripe-read-failed",
          });
          next.push(entry);
          continue;
        }
        const planned = planBackfillForEnrollment(entry, invoices, { frozen, subscriptionStatus });
        results.push({
          clientId: client.profile_id,
          planId: entry?.planId ?? null,
          subscriptionId,
          dryRun,
          ...planned,
        });
        if (planned.changed) changed = true;
        next.push(planned.enrollment);
      }
      if (!dryRun && changed) {
        const { error: writeError } = await admin.from("clients").update({ plans: next }).eq("profile_id", client.profile_id);
        if (writeError) throw writeError;
        written += 1;
      }
    }

    return json({
      ok: true,
      dryRun,
      examined: results.length,
      written,
      results,
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("backfill-membership-billing-period failed:", message);
    return json({ ok: false, error: "The billing-period backfill could not be completed.", code: "backfill_failed" }, 400);
  }
});
