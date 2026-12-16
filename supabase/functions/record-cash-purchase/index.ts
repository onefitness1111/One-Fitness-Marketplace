// Records cash taken at the desk for a membership, package, or program.
//
// Proposed replacement. Not deployed until you deploy this function.
// There is no Stripe charge. The client gets the plan the way a paid
// purchase would: same session count, start date, and, for a membership,
// the same next renewal date. A membership is not put on a card
// subscription. When that date arrives it is due, and staff record cash
// again or the client pays in the app.
//
// The owner may type the amount. A coach may record cash only at the
// plan's price after a coupon, and only when they can already sell a plan
// (edit plans). The same idempotency key cannot grant the plan twice.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireCoachPermission } from "../_shared/coachPermissions.ts";
import { assertPlanContractSigned } from "../_shared/planContract.ts";
import { assertPlanOnSale } from "../_shared/planSalesWindow.ts";
import { assertPlanPurchasable } from "../_shared/planVisibility.mjs";
import { slotCountsAsBankPaid } from "../_shared/bankPaymentGrant.mjs";
import { decideTakesSlot } from "../_shared/stripeSubscriptionRef.mjs";
import { syncMeritBadgePoints } from "../_shared/meritBadgePoints.ts";
import {
  agreedPriceFields,
  cashAmountRefusal,
  cashDefaultCents,
  cashReceiptAction,
  cashReceiptText,
  composeCashPlans,
  enrollmentPaidInCash,
  extendCashDueOn,
  nextCashDueOn,
  validIdempotencyKey,
} from "../_shared/cashPurchase.mjs";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", {
  apiVersion: "2024-06-20",
  httpClient: Stripe.createFetchHttpClient(),
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

function stamp(now: Date) {
  return {
    date: now.toISOString().slice(0, 10),
    at: now.toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }),
  };
}

// deno-lint-ignore no-explicit-any
async function cancelCardRenewal(subId: string) {
  try {
    const sub = await stripe.subscriptions.retrieve(subId);
    if (sub.status !== "canceled") await stripe.subscriptions.cancel(subId);
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    if (/No such subscription/i.test(message)) return;
    throw new Error("Couldn't stop the card renewal on this membership. The cash was not recorded.");
  }
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  let receiptKey = "";
  let receiptInserted = false;
  let receiptGranted = false;
  // deno-lint-ignore no-explicit-any
  let admin: any = null;

  try {
    const body = await req.json();
    const planId = String(body.planId || "");
    const clientId = String(body.clientId || "");
    const idempotencyKey = String(body.idempotencyKey || "");
    const couponCode = typeof body.couponCode === "string" ? body.couponCode.trim() : "";
    const accessExpiresAt = body.accessExpiresAt ? String(body.accessExpiresAt).slice(0, 10) : null;
    if (!planId) throw new Error("planId is required");
    if (!clientId) throw new Error("clientId is required");
    if (!validIdempotencyKey(idempotencyKey)) throw new Error("That cash payment could not be saved. Please try again.");
    receiptKey = idempotencyKey;

    const authedClient = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } },
    );
    const { data: { user }, error: userErr } = await authedClient.auth.getUser();
    if (userErr || !user) throw new Error("Not signed in.");

    admin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );

    const { data: caller } = await admin.from("profiles").select("role, name").eq("id", user.id).maybeSingle();
    const callerRole = caller?.role ?? "";
    if (callerRole !== "owner" && callerRole !== "coach") {
      throw new Error("Only a coach or the owner can record cash.");
    }
    await requireCoachPermission(admin, user.id, callerRole, "edit_plans");

    const { data: existingReceipt, error: receiptReadErr } = await admin
      .from("cash_purchase_receipts")
      .select("idempotency_key, recorded_by, granted, result, amount_cents")
      .eq("idempotency_key", idempotencyKey)
      .maybeSingle();
    if (receiptReadErr) throw new Error(receiptReadErr.message);
    const action = cashReceiptAction(existingReceipt);
    if (action === "replay") return json(existingReceipt.result);
    if (action === "busy") throw new Error("That cash payment is already being recorded.");

    const { data: planRow } = await admin.from("membership_plans").select("data").eq("id", planId).maybeSingle();
    const plan = planRow?.data;
    if (!plan) throw new Error("Plan not found.");
    assertPlanPurchasable(plan, { staffEnrollingClient: true });
    assertPlanOnSale(plan);
    await assertPlanContractSigned(admin, clientId, planId, { staffPurchasingForClient: true });

    const listCents = Math.round(Number(plan.priceCents) || 0);
    let baseCents = listCents;
    if (body.priceOverrideCents != null && body.priceOverrideCents !== "") {
      if (callerRole !== "owner") {
        throw new Error("Only the owner can change the price. Record the plan's set price, or apply a coupon.");
      }
      baseCents = Math.round(Number(body.priceOverrideCents));
      if (!Number.isFinite(baseCents) || baseCents < 0) throw new Error("That price isn't a valid amount.");
    }

    // deno-lint-ignore no-explicit-any
    let coupon: any = null;
    if (couponCode) {
      const { data: coupons } = await admin.from("coupons").select("data");
      coupon = (coupons ?? []).map((row: { data: unknown }) => row.data).find((item: { archived?: boolean; code?: string }) =>
        !item?.archived && String(item?.code ?? "").toUpperCase() === couponCode.toUpperCase()
      );
      if (!coupon) throw new Error("That coupon code isn't valid or is no longer active.");
    }
    const expectedCents = cashDefaultCents(baseCents, coupon);
    const refusal = cashAmountRefusal({
      role: callerRole,
      expectedCents,
      amountCents: body.amountCents,
    });
    if (refusal) throw new Error(refusal);
    const amountCents = Math.round(Number(body.amountCents));

    const { data: clientRow, error: clientErr } = await admin.from("clients")
      .select("plans, membership_plan_id, stripe_subscription_id, session_count_override, session_count_override_month, billing_anchor_day")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (clientErr) throw new Error(clientErr.message);
    if (!clientRow) throw new Error("That client account isn't fully set up yet.");

    const kind = plan.kind || "membership";
    const isMembership = kind === "membership";
    const isProgram = kind === "program" || kind === "nutritionProgram";
    const today = new Date().toISOString().slice(0, 10);
    const enrollments = Array.isArray(clientRow.plans) ? clientRow.plans : [];
    const slotPlanId: string | null = clientRow.membership_plan_id ?? null;
    // deno-lint-ignore no-explicit-any
    const slotEntry = enrollments.find((entry: any) => entry?.planId === slotPlanId && entry?.status === "active");
    let slotPaidInApp = slotCountsAsBankPaid(enrollments, slotPlanId) || enrollmentPaidInCash(slotEntry, today);
    if (!slotPaidInApp && isMembership && slotPlanId && slotPlanId !== planId && !clientRow.stripe_subscription_id) {
      if (slotEntry?.subscriptionId) {
        slotPaidInApp = true;
      } else {
        const { data: paidRows, error: paidErr } = await admin.from("charges").select("id")
          .eq("client_id", clientId)
          .eq("plan_id", slotPlanId)
          .eq("type", "purchase")
          .or("stripe_payment_intent_id.not.is.null,payment_method.eq.cash")
          .limit(1);
        if (paidErr) throw new Error(paidErr.message);
        slotPaidInApp = (paidRows ?? []).length > 0;
      }
    }
    const takesSlot = decideTakesSlot({
      planId,
      isProgram,
      isMembership,
      slotPlanId,
      slotSubscriptionId: clientRow.stripe_subscription_id ?? null,
      slotPaidInApp,
    });

    const { data: settingsRow } = await admin.from("platform_settings").select("data").eq("id", "global").maybeSingle();
    const paymentSettings = settingsRow?.data?.payments || {};
    const planRenewalDay = Number(plan.renewalDay) >= 1 && Number(plan.renewalDay) <= 28 ? Number(plan.renewalDay) : null;
    const anchorDay = clientRow.billing_anchor_day || planRenewalDay || paymentSettings.defaultBillingAnchorDay || null;

    // deno-lint-ignore no-explicit-any
    const current = enrollments.find((entry: any) => entry?.planId === planId && entry?.status === "active" && entry?.paymentMethod === "cash");
    const renewalDueOn = isMembership
      ? (current ? extendCashDueOn(current.renewalDueOn, new Date(), anchorDay) : nextCashDueOn(new Date(), anchorDay))
      : null;
    const priceFields = agreedPriceFields(listCents, callerRole === "owner" && body.priceOverrideCents != null ? baseCents : null);

    if (action === "start") {
      const { error: insertReceiptErr } = await admin.from("cash_purchase_receipts").insert({
        idempotency_key: idempotencyKey,
        client_id: clientId,
        plan_id: planId,
        amount_cents: amountCents,
        recorded_by: user.id,
      });
      if (insertReceiptErr) {
        if (insertReceiptErr.code === "23505") throw new Error("That cash payment is already being recorded.");
        throw new Error(insertReceiptErr.message);
      }
      receiptInserted = true;

      const composed = composeCashPlans({
        plans: enrollments,
        membershipPlanId: slotPlanId,
        sessionCountOverride: clientRow.session_count_override ?? null,
        sessionCountOverrideMonth: clientRow.session_count_override_month ?? null,
        planId,
        today,
        termMonths: plan.termMonths ?? null,
        staffEndsAt: accessExpiresAt,
        isMembership,
        renewalDueOn,
        priceFields,
        receiptKey: idempotencyKey,
        packageSessions: isMembership ? 0 : Math.max(0, Math.trunc(Number(plan.maxSessions) || 0)),
      });
      if (!composed.alreadyApplied) {
        // A bank payment that is still open keeps its enrollment. Cash is
        // added beside it and does not cancel that subscription.
        if (!composed.preserveExisting) {
          const subId = takesSlot && isMembership ? clientRow.stripe_subscription_id : null;
          if (subId) await cancelCardRenewal(String(subId));
        }
        // deno-lint-ignore no-explicit-any
        const patch: Record<string, any> = { plans: composed.plans };
        if (!composed.preserveExisting && composed.clearLegacy) {
          patch.session_count_override = null;
          patch.session_count_override_month = null;
        }
        if (!composed.preserveExisting && takesSlot) {
          patch.membership_plan_id = planId;
          if (isMembership) {
            patch.stripe_subscription_id = null;
            patch.membership_cancels_at = null;
            if (anchorDay) patch.billing_anchor_day = anchorDay;
          }
        }
        const { error: grantErr } = await admin.from("clients").update(patch).eq("profile_id", clientId);
        if (grantErr) throw new Error(grantErr.message);
        await syncMeritBadgePoints(admin, clientId);
      }
      const { error: grantedErr } = await admin.from("cash_purchase_receipts")
        .update({ granted: true })
        .eq("idempotency_key", idempotencyKey);
      if (grantedErr) throw new Error(grantedErr.message);
      receiptGranted = true;
    }

    const { data: priorCharge } = await admin.from("charges").select("*").eq("idempotency_key", idempotencyKey).maybeSingle();
    let charge = priorCharge;
    if (!charge) {
      const { data: buyer } = await admin.from("profiles").select("name").eq("id", clientId).maybeSingle();
      const when = stamp(new Date());
      const { data: inserted, error: chargeErr } = await admin.from("charges").insert({
        client_id: clientId,
        client_name: buyer?.name || "",
        type: "purchase",
        date: when.date,
        at: when.at,
        amount: amountCents / 100,
        category: plan.category || null,
        description: plan.name || "Plan",
        plan_id: planId,
        plan_name: plan.name || null,
        payment_method: "cash",
        recorded_by: user.id,
        idempotency_key: idempotencyKey,
      }).select("*").single();
      if (chargeErr) throw new Error(chargeErr.message);
      charge = inserted;
      const { error: linkErr } = await admin.from("cash_purchase_receipts")
        .update({ charge_id: charge.id })
        .eq("idempotency_key", idempotencyKey);
      if (linkErr) throw new Error(linkErr.message);
    }

    const { data: fresh } = await admin.from("clients")
      .select("plans, membership_plan_id")
      .eq("profile_id", clientId)
      .maybeSingle();
    const agreed = priceFields?.priceCents ?? null;
    const result = {
      ok: true,
      replayed: action === "finish",
      receiptText: cashReceiptText({
        amountCents,
        planName: plan.name,
        membership: isMembership,
        agreedCents: agreed,
      }),
      amountCents,
      plans: fresh?.plans ?? [],
      membershipPlanId: fresh?.membership_plan_id ?? null,
      charge,
    };
    await admin.from("cash_purchase_receipts").update({ result }).eq("idempotency_key", idempotencyKey);
    return json(result);
  } catch (e) {
    if (admin && receiptInserted && !receiptGranted && receiptKey) {
      await admin.from("cash_purchase_receipts").delete().eq("idempotency_key", receiptKey).eq("granted", false);
    }
    const message = e instanceof Error ? e.message : String(e);
    console.error("record-cash-purchase failed:", message);
    return json({ error: message }, 400);
  }
});
