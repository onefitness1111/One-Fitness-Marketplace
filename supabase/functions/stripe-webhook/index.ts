// Receives Stripe webhook events and is the ONLY place that actually
// grants a paid plan or clears one after cancellation/non-payment — the
// app itself never grants a paid membership_plan_id directly from the
// client (blocked by trg_prevent_membership_self_grant, see
// schema_phase5_stripe.sql). Deployed with --no-verify-jwt since Stripe
// calls this anonymously; the Stripe signature check below is what
// verifies a request is genuinely from Stripe instead of Supabase's normal
// JWT check. See supabase/STRIPE_SETUP.md for deploy + webhook setup steps.
//
// A bank account payment stays "processing" for days. payment_intent.processing
// grants the plan immediately. payment_intent.succeeded afterwards records
// the money and sends the receipt, and does not grant again or reset
// sessions. payment_intent.payment_failed and payment_intent.canceled remove
// only the plan that payment added.
//
// A staff fee charged to a saved bank account uses the same events. While
// the debit is processing the fee is pending, not collected and not a
// balance. payment_intent.succeeded records the fee. payment_intent.payment_failed
// puts it on the client's balance. It does not grant a plan.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";
import { fulfillSingleSessionPayment } from "../_shared/singleSession.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { replayLedger } from "../_shared/pointsLedger.ts";
import { syncMeritBadgePoints } from "../_shared/meritBadgePoints.ts";
import { sendEmail } from "../_shared/sendEmail.ts";
import { swapMembershipEnrollment, clientBySubscription, nextSlotHolder } from "../_shared/planEnrollments.ts";
import { endFreeze, loadFreezeClient } from "../_shared/freezeOps.ts";
import { pacificToday } from "../_shared/membershipFreeze.mjs";
import { sendAutoSms } from "../_shared/autoSms.ts";
import { sendPush } from "../_shared/sendPush.ts";
import {
  backfillSubscriptionLink,
  decideTakesSlot,
  resolveSubscriptionId,
  subscriptionIdFromInvoice,
  subscriptionMetadataFromInvoice,
} from "../_shared/stripeSubscriptionRef.mjs";
import { EMAIL_SIGNOFF } from "../_shared/businessName.mjs";
import { customPriceFields } from "../_shared/membershipPrice.mjs";
import { enrollmentPaidInCash } from "../_shared/cashPurchase.mjs";
import {
  bankFailedNotice,
  bankProcessingNotice,
  composePlanGrant,
  idOf,
  revokePlanGrant,
  slotCountsAsBankPaid,
  usBankAccountFromIntent,
} from "../_shared/bankPaymentGrant.mjs";
import { isStaffFeeMetadata } from "../_shared/feeBankCharge.mjs";
import { onStaffFeeBankEvent } from "../_shared/staffFeeCharge.ts";
import { isBalancePayment } from "../_shared/balancePayment.mjs";
import { creditBalancePayment, failBalanceCollection } from "../_shared/balanceCollection.ts";
import { applyRenewalCredit, releaseRenewalCredit } from "../_shared/renewalCredit.ts";
import {
  applyPaidPeriodToPlans,
  periodFromInvoice,
  resolveMembershipPeriod,
} from "../_shared/membershipBillingPeriod.mjs";
import { applyPeriodRollover } from "../_shared/membershipRollover.mjs";
import { monthTouchedByFreeze } from "../_shared/membershipFreeze.mjs";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", {
  apiVersion: "2024-06-20",
  httpClient: Stripe.createFetchHttpClient(),
});
// Deno's edge runtime doesn't support Node's synchronous crypto, so the
// signature check needs Stripe's async/SubtleCrypto-based verifier instead
// of the default constructEvent.
const cryptoProvider = Stripe.createSubtleCryptoProvider();
const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

const SIX_MONTHS_MS = 1000 * 60 * 60 * 24 * 30 * 6;
const THIRTY_DAYS_MS = 1000 * 60 * 60 * 24 * 30;

// Shared by every server-side trigger below — looks up every registered
// device for [profileId] and sends to all of them. Best-effort: sendPush
// itself already swallows its own errors, so this never throws.
async function pushToProfile(profileId: string, title: string, body: string, data?: Record<string, string>) {
  const { data: rows } = await admin.from("device_tokens").select("token").eq("profile_id", profileId);
  await sendPush((rows || []).map((r) => r.token as string), title, body, data);
}

// Best-effort notification only — referral credit happens here, unattended,
// server-side, with no logged-in frontend session to piggyback an email
// send off of (unlike a grant, which the coach/owner's own browser sends
// right after calling grant-points). Same SMTP secrets send-email/index.ts
// already reads; a failure here is logged and swallowed, never allowed to
// undo or block the points credit itself.
async function sendReferralEmail(toEmail: string, name: string) {
  await sendEmail(
    toEmail,
    "You just earned 3 rewards points!",
    `Hi ${name},\n\nSomeone you referred just completed their first purchase — you've been credited 3 rewards points. Check the Rewards tab in the app to see your balance.\n\n${EMAIL_SIGNOFF}`,
  );
}

// Voids whatever's left of a referral credit if the referred client's
// purchase that triggered it gets refunded or their membership cancelled
// within 30 days — called from both the subscription-cancellation branch
// below and refund-charge/index.ts (a refunded one-time purchase).
async function clawbackReferral(referredClientId: string, reasonSuffix: string) {
  const { data: referralRow } = await admin.from("points_ledger")
    .select("*").eq("source", "referral").eq("source_ref_id", referredClientId).eq("type", "earn").maybeSingle();
  if (!referralRow) return;
  if (Date.now() - new Date(referralRow.created_at).getTime() > THIRTY_DAYS_MS) return;

  const { data: existingVoid } = await admin.from("points_ledger").select("id").eq("voided_by_ledger_id", referralRow.id).maybeSingle();
  if (existingVoid) return;

  const { data: allRows } = await admin.from("points_ledger").select("*").eq("client_id", referralRow.client_id);
  const { lots } = replayLedger(allRows || []);
  const lot = lots.find((l) => l.id === referralRow.id);
  const remaining = lot?.remaining || 0;
  if (remaining <= 0) return;

  const { error } = await admin.from("points_ledger").insert({
    client_id: referralRow.client_id, amount: -remaining, type: "void", source: "referral_clawback",
    voided_by_ledger_id: referralRow.id, reason: `Referred client's purchase was ${reasonSuffix} within 30 days.`,
    created_at: new Date().toISOString(),
  });
  if (error) throw error;
  console.log(`stripe-webhook: referral clawback — voided ${remaining} pts from ${referralRow.client_id}`);
}

function dayBeforeIso(isoDay: string): string {
  const [y, m, d] = isoDay.split("-").map(Number);
  const prev = new Date(Date.UTC(y, m - 1, d - 1));
  return `${prev.getUTCFullYear()}-${String(prev.getUTCMonth() + 1).padStart(2, "0")}-${String(prev.getUTCDate()).padStart(2, "0")}`;
}

/// Open the paid billing period for this subscription and carry unused
/// sessions from the period that just closed. The same invoice is a no-op.
// deno-lint-ignore no-explicit-any
async function applyPaidRenewal(admin: any, clientRow: any, subscriptionId: string, invoice: Stripe.Invoice): Promise<void> {
  const period = periodFromInvoice(invoice);
  if (!period) {
    console.error(`stripe-webhook: invoice ${invoice.id} has no billing period`);
    return;
  }
  const before = Array.isArray(clientRow.plans) ? clientRow.plans : [];
  const prior = before.find((e: any) => e?.subscriptionId === subscriptionId && e?.status === "active")
    ?? before.find((e: any) => e?.planId === clientRow.membership_plan_id && e?.status === "active");
  const closed = prior
    ? resolveMembershipPeriod({
      today: dayBeforeIso(period.start),
      enrollment: prior,
      anchorDay: clientRow.billing_anchor_day ?? null,
    })
    : null;

  const applied = applyPaidPeriodToPlans(before, {
    subscriptionId,
    slotPlanId: clientRow.membership_plan_id,
    periodStart: period.start,
    periodEnd: period.end,
    invoiceId: invoice.id,
    frozen: clientRow.membership_paused === true,
    paid: invoice.status === "paid" || invoice.paid === true,
    voided: invoice.status === "void",
    invoiceStatus: invoice.status,
  });
  let plans = applied.plans;
  if (applied.reason === "renewal-not-eligible") {
    console.log(`stripe-webhook: not opening a period for ${invoice.id} (${applied.reason})`);
    return;
  }
  if (applied.changed) {
    const { error } = await admin.from("clients").update({ plans }).eq("profile_id", clientRow.profile_id);
    if (error) throw error;
    console.log(`stripe-webhook: opened billing period ${period.start}–${period.end} for ${clientRow.profile_id} (${subscriptionId})`);
  }

  try {
    if (!prior?.planId || !closed) return;
    const { data: planRow } = await admin.from("membership_plans").select("data").eq("id", prior.planId).maybeSingle();
    const plan = planRow?.data ? { id: prior.planId, ...planRow.data } : null;
    if (!plan || plan.kind !== "membership") return;
    const { data: used } = await admin.from("bookings")
      .select("id, plan_id, attendance_status, is_physical_assessment, date, cancelled_at")
      .eq("client_id", clientRow.profile_id)
      .gte("date", closed.start)
      .lt("date", period.start);
    const frozenPeriod = monthTouchedByFreeze(closed.start.slice(0, 7), prior, clientRow)
      || monthTouchedByFreeze(dayBeforeIso(period.start).slice(0, 7), prior, clientRow);
    const current = (plans as any[]).find((e) => e?.subscriptionId === subscriptionId && e?.status === "active")
      ?? (plans as any[]).find((e) => e?.planId === prior.planId && e?.status === "active");
    if (!current) return;
    const rolled = applyPeriodRollover(
      plan,
      current,
      used ?? [],
      { start: period.start, end: period.end, key: period.start, openEnded: false, source: "stripe" },
      clientRow.membership_plan_id === prior.planId
        ? {
          applies: clientRow.session_count_override != null,
          value: clientRow.session_count_override,
          month: clientRow.session_count_override_month,
        }
        : null,
      frozenPeriod,
      clientRow.billing_anchor_day ?? null,
      closed,
    );
    if (!rolled.changed) return;
    const next = (plans as any[]).map((e) => e === current
      ? {
        ...rolled.enrollment,
        billingPeriodStart: period.start,
        billingPeriodEnd: period.end,
        ...(invoice.id ? { billingPeriodInvoiceId: invoice.id } : {}),
      }
      : e);
    const { error } = await admin.from("clients").update({ plans: next }).eq("profile_id", clientRow.profile_id);
    if (error) throw error;
    console.log(`stripe-webhook: rolled over ${rolled.enrollment.rolloverSessions} session(s) on ${prior.planId} for ${clientRow.profile_id}`);
  } catch (e) {
    console.error("stripe-webhook: rollover failed:", e instanceof Error ? e.message : String(e));
  }
}

// deno-lint-ignore no-explicit-any
function customerIdOf(customer: any): string | null {
  if (typeof customer === "string") return customer;
  return customer?.id ?? null;
}

/// Backfills a subscription id onto the plan entry it pays for, and onto the
/// primary slot when the slot holds that plan and has none. The client and
/// plan come from the subscription's own metadata (profile_id, plan_id),
/// which create-payment-intent writes. Never overwrites an entry that is
/// already linked to another subscription. Best-effort: a failure is logged
/// and never fails the event it rides on.
async function linkSubscription(subscriptionId: string, meta: Record<string, string>, customerId: string | null): Promise<void> {
  const profileId = meta?.profile_id;
  const planId = meta?.plan_id;
  if (!subscriptionId || !profileId || !planId) return;
  try {
    const { data: row, error } = await admin.from("clients")
      .select("profile_id, plans, membership_plan_id, stripe_subscription_id, stripe_customer_id")
      .eq("profile_id", profileId).maybeSingle();
    if (error) throw error;
    if (!row) return;
    if (customerId && row.stripe_customer_id && row.stripe_customer_id !== customerId) {
      console.error(`stripe-webhook: not linking ${subscriptionId}: customer does not match ${profileId}`);
      return;
    }
    // deno-lint-ignore no-explicit-any
    const update: Record<string, any> | null = backfillSubscriptionLink(row, planId, subscriptionId);
    if (!update) return;
    const { error: upErr } = await admin.from("clients").update(update).eq("profile_id", profileId);
    if (upErr) throw upErr;
    console.log(`stripe-webhook: linked subscription ${subscriptionId} to plan ${planId} for ${profileId}${update.stripe_subscription_id ? " (primary slot)" : ""}`);
  } catch (e) {
    console.error("stripe-webhook: subscription link failed:", e instanceof Error ? e.message : String(e));
  }
}

function relationMissing(error: { code?: string; message?: string } | null): boolean {
  if (!error) return false;
  const msg = `${error.code ?? ""} ${error.message ?? ""}`;
  return error.code === "42P01"
    || error.code === "PGRST205"
    || (/plan_payment_grants/i.test(msg) && /does not exist|schema cache|Could not find/i.test(msg));
}

async function rememberGrant(row: Record<string, unknown>): Promise<void> {
  const { error } = await admin.from("plan_payment_grants").insert(row);
  if (!error || error.code === "23505") return;
  if (relationMissing(error)) {
    console.error("stripe-webhook: plan_payment_grants is missing. Apply the bank payment migration or a failed bank payment cannot be undone.");
    return;
  }
  throw error;
}

async function intentIsUsBank(pi: Stripe.PaymentIntent): Promise<boolean> {
  if (usBankAccountFromIntent(pi)) return true;
  const chargeId = typeof pi.latest_charge === "string" ? pi.latest_charge : null;
  if (chargeId) {
    try {
      const charge = await stripe.charges.retrieve(chargeId);
      const type = charge.payment_method_details?.type;
      if (type) return type === "us_bank_account";
    } catch (e) {
      console.error("stripe-webhook: couldn't read the charge for", pi.id, e instanceof Error ? e.message : String(e));
    }
  }
  const methodId = typeof pi.payment_method === "string" ? pi.payment_method : pi.payment_method?.id ?? null;
  if (methodId) {
    try {
      const method = await stripe.paymentMethods.retrieve(methodId);
      return method.type === "us_bank_account";
    } catch (e) {
      console.error("stripe-webhook: couldn't read the payment method for", pi.id, e instanceof Error ? e.message : String(e));
    }
  }
  return false;
}

// deno-lint-ignore no-explicit-any
async function applyPlanGrant(opts: {
  profileId: string;
  planId: string;
  paymentIntentId: string | null;
  customerId: string | null;
  subscriptionId: string | null;
  meta: Record<string, string>;
  bankProcessing: boolean;
}): Promise<{ plan: any; profile: any; alreadyGranted: boolean }> {
  const { profileId, planId, paymentIntentId, customerId, subscriptionId, meta, bankProcessing } = opts;
  const { data: planRow } = await admin.from("membership_plans").select("data").eq("id", planId).maybeSingle();
  const plan = planRow?.data;
  const { data: profile } = await admin.from("profiles").select("name, email").eq("id", profileId).maybeSingle();

  let billingAnchorDay: number | null = null;
  if (subscriptionId) {
    try {
      const sub = await stripe.subscriptions.retrieve(subscriptionId);
      billingAnchorDay = new Date(sub.billing_cycle_anchor * 1000).getUTCDate();
    } catch (subErr) {
      console.error("stripe-webhook: couldn't read back billing_cycle_anchor:", subErr instanceof Error ? subErr.message : String(subErr));
    }
  }

  const isProgram = plan?.kind === "program" || plan?.kind === "nutritionProgram";
  const { data: existing } = await admin.from("clients")
    .select("plans, membership_plan_id, stripe_subscription_id, membership_cancels_at, billing_anchor_day")
    .eq("profile_id", profileId).maybeSingle();
  const enrollments = Array.isArray(existing?.plans) ? existing!.plans : [];
  const today = new Date().toISOString().slice(0, 10);
  const isMembership = plan?.kind === "membership";
  const slotPlanId: string | null = existing?.membership_plan_id ?? null;
  // deno-lint-ignore no-explicit-any
  const slotEntryForCash = enrollments.find((e: any) => e?.planId === slotPlanId && e?.status === "active");
  let slotPaidInApp = slotCountsAsBankPaid(enrollments, slotPlanId) || enrollmentPaidInCash(slotEntryForCash, today);
  if (!slotPaidInApp && !isProgram && isMembership && slotPlanId && slotPlanId !== planId && !existing?.stripe_subscription_id) {
    // deno-lint-ignore no-explicit-any
    const slotEntry = enrollments.find((e: any) => e?.planId === slotPlanId && e?.status === "active");
    if (slotEntry?.subscriptionId) {
      slotPaidInApp = true;
    } else {
      let paidQuery = admin.from("charges").select("id")
        .eq("client_id", profileId).eq("plan_id", slotPlanId).eq("type", "purchase")
        .not("stripe_payment_intent_id", "is", null);
      if (slotEntry?.startDate) paidQuery = paidQuery.gte("date", slotEntry.startDate);
      const { data: paidRows, error: paidErr } = await paidQuery.limit(1);
      if (paidErr) throw paidErr;
      slotPaidInApp = (paidRows ?? []).length > 0;
    }
  }
  const takesSlot = decideTakesSlot({
    planId, isProgram, isMembership, slotPlanId,
    slotSubscriptionId: existing?.stripe_subscription_id ?? null,
    slotPaidInApp,
  });
  let existingGrantStatus: string | null = null;
  if (paymentIntentId) {
    const { data: prior, error: priorErr } = await admin.from("plan_payment_grants")
      .select("status").eq("payment_intent_id", paymentIntentId).maybeSingle();
    if (priorErr && !relationMissing(priorErr)) throw priorErr;
    existingGrantStatus = prior?.status ?? null;
  }
  const packageSessions = plan?.kind === "package" ? Math.max(0, Math.trunc(Number(plan?.maxSessions) || 0)) : 0;
  const composed = composePlanGrant(existing ?? {}, {
    planId,
    today,
    termMonths: plan?.termMonths ?? null,
    subscriptionId,
    priceFields: customPriceFields(meta),
    endsAt: meta.access_expires_at || null,
    paymentIntentId,
    bankProcessing,
    takesSlot,
    isMembership,
    customerId,
    billingAnchorDay,
    existingGrantStatus,
    // Sessions on the membership this payment creates. A second purchase
    // does not add them onto a membership the client already holds.
    sessionCount: packageSessions,
  });

  if (!composed.alreadyGranted && paymentIntentId) {
    await rememberGrant({
      payment_intent_id: paymentIntentId,
      profile_id: profileId,
      plan_id: planId,
      status: bankProcessing ? "processing" : "succeeded",
      snapshot: composed.snapshot ?? {},
      granted_at: new Date().toISOString(),
      ...(bankProcessing ? {} : { settled_at: new Date().toISOString() }),
    });
  }
  if (composed.patch) {
    const { error: grantErr } = await admin.from("clients").update(composed.patch).eq("profile_id", profileId);
    if (grantErr) throw grantErr;
  }
  if (!composed.alreadyGranted) {
    await syncMeritBadgePoints(admin, profileId);
    console.log(`stripe-webhook: granted plan ${planId} to ${profileId}${bankProcessing ? " (bank payment processing)" : ""}`);
  } else if (!bankProcessing) {
    console.log(`stripe-webhook: plan ${planId} already granted for ${paymentIntentId}; leaving sessions as they are`);
  }
  if (!bankProcessing && paymentIntentId) {
    const { error: settleErr } = await admin.from("plan_payment_grants")
      .update({ status: "succeeded", settled_at: new Date().toISOString() })
      .eq("payment_intent_id", paymentIntentId)
      .eq("status", "processing");
    if (settleErr && !relationMissing(settleErr)) throw settleErr;
  }
  if (bankProcessing && !composed.alreadyGranted) {
    const notice = bankProcessingNotice({ clientName: profile?.name, planName: plan?.name, kind: plan?.kind });
    if (profile?.email) {
      try {
        await sendEmail(profile.email, notice.subject, notice.text);
      } catch (emailErr) {
        console.error("stripe-webhook: bank processing email failed:", emailErr instanceof Error ? emailErr.message : String(emailErr));
      }
    }
    try {
      await pushToProfile(profileId, notice.title, notice.body, {
        type: "bank-payment-processing",
        ...(planId ? { plan_id: String(planId) } : {}),
      });
    } catch (pushErr) {
      console.error("stripe-webhook: bank processing push failed:", pushErr instanceof Error ? pushErr.message : String(pushErr));
    }
  }
  return { plan, profile, alreadyGranted: composed.alreadyGranted };
}

async function revokeProcessingGrant(paymentIntentId: string): Promise<void> {
  if (!paymentIntentId) return;
  const { data: row, error } = await admin.from("plan_payment_grants").select("*").eq("payment_intent_id", paymentIntentId).maybeSingle();
  if (error) {
    if (relationMissing(error)) return;
    throw error;
  }
  if (!row || row.status !== "processing") return;
  const { data: client, error: clientErr } = await admin.from("clients")
    .select("profile_id, plans, membership_plan_id, stripe_subscription_id, membership_cancels_at, billing_anchor_day")
    .eq("profile_id", row.profile_id).maybeSingle();
  if (clientErr) throw clientErr;
  const decision = revokePlanGrant(client, row);
  if (!decision.noop && decision.patch) {
    const { error: upErr } = await admin.from("clients").update(decision.patch).eq("profile_id", row.profile_id);
    if (upErr) throw upErr;
    await syncMeritBadgePoints(admin, row.profile_id);
    try {
      const { data: profile } = await admin.from("profiles").select("name, email").eq("id", row.profile_id).maybeSingle();
      const { data: planRow } = await admin.from("membership_plans").select("data").eq("id", row.plan_id).maybeSingle();
      const notice = bankFailedNotice({ clientName: profile?.name, planName: planRow?.data?.name });
      if (profile?.email) await sendEmail(profile.email, notice.subject, notice.text);
      await pushToProfile(row.profile_id, notice.title, notice.body, {
        type: "bank-payment-failed",
        plan_id: String(row.plan_id),
      });
    } catch (noticeErr) {
      console.error("stripe-webhook: bank failure notice failed:", noticeErr instanceof Error ? noticeErr.message : String(noticeErr));
    }
  }
  const { error: markErr } = await admin.from("plan_payment_grants")
    .update({ status: "revoked", settled_at: new Date().toISOString() })
    .eq("payment_intent_id", paymentIntentId)
    .eq("status", "processing");
  if (markErr && !relationMissing(markErr)) throw markErr;
  console.log(`stripe-webhook: bank payment ${paymentIntentId} ${decision.noop ? `left in place (${decision.reason})` : "grant removed"}`);
}

async function handleBankLifecycleEvent(event: Stripe.Event): Promise<void> {
  if (event.type === "payment_intent.payment_failed" || event.type === "payment_intent.canceled") {
    const pi = event.data.object as Stripe.PaymentIntent;
    if (isBalancePayment(pi.metadata)) {
      await failBalanceCollection(admin, pi.id);
      return;
    }
    if (isStaffFeeMetadata(pi.metadata)) {
      await onStaffFeeBankEvent(admin, event.type, pi);
      return;
    }
    await revokeProcessingGrant(pi.id);
    return;
  }
  if (event.type === "checkout.session.async_payment_failed") {
    const session = event.data.object as Stripe.Checkout.Session;
    const piId = idOf(session.payment_intent);
    if (piId) await revokeProcessingGrant(piId);
    return;
  }
  if (event.type !== "payment_intent.processing") return;
  const pi = event.data.object as Stripe.PaymentIntent;
  if (isBalancePayment(pi.metadata)) return;
  if (isStaffFeeMetadata(pi.metadata)) {
    // Pending fee. Do not grant a plan and do not treat this as a decline.
    await onStaffFeeBankEvent(admin, event.type, pi);
    return;
  }
  if (pi.status !== "processing") {
    console.log(`stripe-webhook: ${pi.id} is ${pi.status}, not granting from processing`);
    return;
  }
  const meta = (pi.metadata ?? {}) as Record<string, string>;
  if (meta.kind || meta.product_id) return;
  if (!meta.plan_id || !meta.profile_id) return;
  if (!(await intentIsUsBank(pi))) return;
  const resolved = await resolveSubscriptionId(pi, {
    retrievePaymentIntent: (id: string) => stripe.paymentIntents.retrieve(id),
    retrieveInvoice: (id: string) => stripe.invoices.retrieve(id),
    log: (m: string) => console.error(`stripe-webhook: ${m}`),
  });
  const customerId = typeof pi.customer === "string" ? pi.customer : pi.customer?.id ?? null;
  await applyPlanGrant({
    profileId: meta.profile_id,
    planId: meta.plan_id,
    paymentIntentId: pi.id,
    customerId,
    subscriptionId: resolved.subscriptionId,
    meta,
    bankProcessing: true,
  });
}

serve(async (req) => {
  const signature = req.headers.get("stripe-signature");
  const body = await req.text();

  let event;
  try {
    event = await stripe.webhooks.constructEventAsync(
      body, signature ?? "", Deno.env.get("STRIPE_WEBHOOK_SECRET") ?? "", undefined, cryptoProvider
    );
  } catch (e) {
    console.error("stripe-webhook: signature verification failed:", e instanceof Error ? e.message : String(e));
    return new Response("Invalid signature", { status: 400 });
  }

  // Idempotency — Stripe retries a webhook delivery on any non-2xx
  // response or timeout, so the same event can arrive more than once.
  // Record the event id before doing any work; if it's already there, this
  // delivery is a retry of one already fully processed, so no-op it.
  const { error: dupeErr } = await admin.from("stripe_processed_events").insert({ id: event.id });
  if (dupeErr) {
    console.log(`stripe-webhook: ${event.id} already processed, skipping.`);
    return new Response(JSON.stringify({ ok: true, duplicate: true }), { headers: { "Content-Type": "application/json" } });
  }

  try {
    if (
      event.type === "payment_intent.processing" ||
      event.type === "payment_intent.payment_failed" ||
      event.type === "payment_intent.canceled" ||
      event.type === "checkout.session.async_payment_failed"
    ) {
      await handleBankLifecycleEvent(event);
      return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
    }

    if (event.type === "checkout.session.completed" || event.type === "payment_intent.succeeded") {
      if (event.type === "payment_intent.succeeded") {
        const staffPi = event.data.object as Stripe.PaymentIntent;
        if (isStaffFeeMetadata(staffPi.metadata)) {
          await onStaffFeeBankEvent(admin, event.type, staffPi);
          return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
        }
      }
      // Two shapes end in the same grant: the legacy hosted-Checkout session,
      // and the PaymentIntent the in-app Payment Sheet confirms. Normalizing
      // here keeps one grant path rather than two that can drift apart.
      let meta: Record<string, string> = {};
      let customerId: string | null = null;
      let subscriptionId: string | null = null;
      let paymentIntentId: string | null = null;
      let amountTotal = 0;
      let sourceRefId = "";
      let sessionMode: string | null = null;
      let checkoutUnpaid = false;

      if (event.type === "checkout.session.completed") {
        const session = event.data.object as Stripe.Checkout.Session;
        meta = (session.metadata ?? {}) as Record<string, string>;
        customerId = typeof session.customer === "string" ? session.customer : session.customer?.id ?? null;
        subscriptionId = typeof session.subscription === "string" ? session.subscription : null;
        paymentIntentId = idOf(session.payment_intent);
        amountTotal = session.amount_total ?? 0;
        sourceRefId = session.id;
        sessionMode = session.mode ?? null;
        checkoutUnpaid = session.payment_status === "unpaid";
      } else {
        const pi = event.data.object as Stripe.PaymentIntent;
        meta = (pi.metadata ?? {}) as Record<string, string>;
        customerId = typeof pi.customer === "string" ? pi.customer : pi.customer?.id ?? null;
        paymentIntentId = pi.id;
        amountTotal = pi.amount;
        sourceRefId = pi.id;
        // Only the intent that create-payment-intent built carries plan_id.
        // Renewal invoices produce their own intents without it, so those
        // fall through to the invoice.paid handler instead of re-granting.
        //
        // Which subscription this intent paid for. The event payload uses
        // the webhook endpoint's API version, and on 2025-03-31 or later a
        // PaymentIntent no longer has `invoice`, so reading it straight off
        // the event left every new membership without its subscription id.
        // create-payment-intent now writes metadata.subscription_id; older
        // intents fall back to re-reading the intent through this SDK, which
        // is pinned to 2024-06-20 and still returns `invoice`.
        // Only membership purchases need this. Balance payments, single
        // sessions and products return before the id is used.
        if (meta.plan_id && meta.profile_id) {
          const resolved = await resolveSubscriptionId(pi, {
            retrievePaymentIntent: (id: string) => stripe.paymentIntents.retrieve(id),
            retrieveInvoice: (id: string) => stripe.invoices.retrieve(id),
            log: (m: string) => console.error(`stripe-webhook: ${m}`),
          });
          subscriptionId = resolved.subscriptionId;
          if (subscriptionId) console.log(`stripe-webhook: intent ${pi.id} is for subscription ${subscriptionId} (from ${resolved.source})`);
        }
        sessionMode = subscriptionId ? "subscription" : "payment";
      }

      // A client paying off what they owe (late-cancel / no-show fees that
      // couldn't be collected): credit the balance by what was paid, record it,
      // and stop. The booking block lifts once the balance is no longer negative.
      if (isBalancePayment(meta) && event.type === "payment_intent.succeeded") {
        const pi = event.data.object as Stripe.PaymentIntent;
        const settled = await creditBalancePayment(admin, pi);
        console.log(`stripe-webhook: balance payment ${settled?.amountCents ?? 0}c from ${settled?.clientId ?? ""}, balance now ${settled?.balanceCents}`);
        return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
      }

      // A single-session purchase: credit it and book the seat (atomically,
      // refunding if the session filled). The app's confirm call may have
      // already done this - fulfilment is idempotent, so either order is fine.
      // "single_session_staff" was settled synchronously by the staff function.
      if (meta.kind === "single_session_staff") {
        return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
      }
      if (meta.kind === "single_session" && paymentIntentId) {
        const pi = await stripe.paymentIntents.retrieve(paymentIntentId);
        const res = await fulfillSingleSessionPayment({ admin, stripe, pi });
        console.log(`stripe-webhook: single session ${paymentIntentId} -> ${res.status}`);
        return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
      }

      // Merchandise, not a plan: decrement the size that was bought and
      // record the sale, then stop — there's no access to grant. Stock moves
      // here rather than at checkout time so an abandoned payment can't eat
      // inventory nobody paid for.
      if (meta.product_id) {
        const productId = meta.product_id;
        const boughtSize = meta.size ?? "";
        const qty = parseInt(meta.quantity || "1", 10) || 1;
        const { data: prodRow } = await admin.from("products").select("data").eq("id", productId).maybeSingle();
        const product = prodRow?.data;
        if (product) {
          const sizes: Array<{ label: string; inventory: number }> = Array.isArray(product.sizes) ? product.sizes : [];
          const nextSizes = sizes.map((s) =>
            s.label === boughtSize
              // Clamped at zero: two people checking out the last item
              // simultaneously would otherwise drive stock negative.
              ? { ...s, inventory: Math.max(0, (s.inventory || 0) - qty) }
              : s
          );
          await admin.from("products").update({ data: { ...product, sizes: nextSizes } }).eq("id", productId);
        }

        const { data: buyer } = await admin.from("profiles").select("name").eq("id", meta.profile_id).maybeSingle();
        const now = new Date();
        await admin.from("charges").insert({
          client_id: meta.profile_id,
          client_name: buyer?.name || "",
          type: "purchase",
          date: now.toISOString().slice(0, 10),
          at: now.toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" }),
          amount: amountTotal / 100,
          category: product?.category || "Products",
          description: `${meta.product_name || "Product"}${boughtSize ? ` (${boughtSize})` : ""} x${qty}`,
          stripe_payment_intent_id: paymentIntentId,
        });
        // The event was already recorded in stripe_processed_events before
        // this handler ran (and is removed again if we throw), so returning
        // here is all that's needed to stop it falling through to the
        // plan-granting path below.
        // The order is what staff fulfil and the buyer tracks; the charge
        // row above is the money ledger. Both are written because they
        // answer different questions and have different lifecycles — an
        // order gets prepared and collected long after the payment settled.
        const { error: orderErr } = await admin.from("orders").insert({
          client_id: meta.profile_id,
          client_name: buyer?.name || "",
          product_id: productId,
          product_name: meta.product_name || "",
          size: boughtSize || null,
          quantity: qty,
          amount_cents: amountTotal,
          status: "paid",
          stripe_payment_intent_id: paymentIntentId,
        });
        if (orderErr) throw orderErr;

        console.log(`stripe-webhook: product ${productId} (${boughtSize}) x${qty} sold to ${meta.profile_id}`);
        return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
      }

      const profileId = meta.profile_id;
      const planId = meta.plan_id;
      if (profileId && planId) {
        // Hosted Checkout completes while a bank debit is still unpaid.
        // Grant it the same way as payment_intent.processing, and save the
        // "Payment received" email for when the money actually clears.
        let bankProcessing = false;
        if (checkoutUnpaid && paymentIntentId) {
          try {
            const fullPi = await stripe.paymentIntents.retrieve(paymentIntentId, { expand: ["latest_charge"] });
            bankProcessing = await intentIsUsBank(fullPi);
          } catch (bankErr) {
            console.error("stripe-webhook: couldn't tell whether an unpaid checkout was a bank payment:", bankErr instanceof Error ? bankErr.message : String(bankErr));
          }
        }
        const granted = await applyPlanGrant({
          profileId, planId, paymentIntentId, customerId, subscriptionId, meta, bankProcessing,
        });
        const plan = granted.plan;
        const profile = granted.profile;
        if (bankProcessing) {
          return new Response(JSON.stringify({ ok: true, bankProcessing: true }), { headers: { "Content-Type": "application/json" } });
        }

        // subtotal/fee come from the session's own metadata — captured at
        // checkout-creation time by create-checkout-session, not
        // recomputed here, so a settings change between session creation
        // and webhook delivery can never retroactively change what a
        // client was actually charged. Only present for mode:"payment";
        // session.payment_intent is null for subscriptions (the charge
        // lives on the subscription's invoice instead) — refunds are
        // scoped to one-time purchases only for now, so that's left null
        // there rather than fetched.
        const subtotalCents = parseInt(meta.subtotal_cents || "0", 10) || amountTotal;
        const feeCents = parseInt(meta.fee_cents || "0", 10) || 0;
        const date = new Date().toISOString().slice(0, 10);
        const at = new Date().toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });

        // deno-lint-ignore no-explicit-any
        let tender = bankProcessing ? "bank" : "card";
        if (!bankProcessing && event.type === "payment_intent.succeeded") {
          if (await intentIsUsBank(event.data.object as Stripe.PaymentIntent)) tender = "bank";
        }
        const chargeRows: Record<string, any>[] = [{
          client_id: profileId,
          client_name: profile?.name || "",
          type: "purchase",
          date, at,
          amount: subtotalCents / 100,
          category: plan?.category || null,
          plan_id: planId,
          plan_name: plan?.name || null,
          stripe_payment_intent_id: paymentIntentId,
          payment_method: tender,
        }];
        if (feeCents > 0) {
          chargeRows.push({
            client_id: profileId,
            client_name: profile?.name || "",
            type: "processing_fee",
            date, at,
            amount: feeCents / 100,
            category: "Processing Fee",
            plan_id: planId,
            plan_name: plan?.name || null,
            stripe_payment_intent_id: paymentIntentId,
          });
        }
        // Coach Code referral commission — surcharge_cents/referring_trainer_id
        // come from session metadata (captured, not recomputed, at checkout
        // creation time by create-checkout-session — same "trust the
        // metadata over live state" reasoning as subtotal/fee above). One
        // charge row per completed checkout, credited to the referring
        // coach; Payroll sums these by trainer_id/category for that coach's
        // referral income (see report_utils.dart referralCommissionInRange).
        const referringTrainerId = meta.referring_trainer_id;
        const surchargeCents = parseInt(meta.surcharge_cents || "0", 10) || 0;
        if (referringTrainerId && surchargeCents > 0) {
          const { data: referringTrainerProfile } = await admin.from("profiles").select("name").eq("id", referringTrainerId).maybeSingle();
          chargeRows.push({
            client_id: profileId,
            client_name: profile?.name || "",
            type: "manual",
            date, at,
            amount: surchargeCents / 100,
            category: "referral_commission",
            description: "Coach Code Commission",
            plan_id: planId,
            plan_name: plan?.name || null,
            trainer_id: referringTrainerId,
            trainer_name: referringTrainerProfile?.name || null,
            stripe_payment_intent_id: paymentIntentId,
          });
        }
        const { error: chargeErr } = await admin.from("charges").insert(chargeRows);
        if (chargeErr) throw chargeErr;

        const purchaseCredit = parseInt(meta.credit_cents || "0", 10) || 0;
        if (sessionMode !== "subscription" && purchaseCredit > 0 && paymentIntentId) {
          const { error: creditErr } = await admin.rpc("apply_account_credit", {
            p_client: profileId,
            p_max_cents: purchaseCredit,
            p_source: `purchase:${paymentIntentId}`,
            p_note: "Account credit applied to purchase",
          });
          if (creditErr) throw new Error(creditErr.message);
        }

        console.log(granted.alreadyGranted
          ? `stripe-webhook: recorded payment ${paymentIntentId} for plan ${planId} without changing sessions`
          : `stripe-webhook: granted plan ${planId} to ${profileId}`);

        // Notifications spec — "Successful payment (receipt)" / "Package
        // purchased": both fire off this one event (mode:"subscription" for
        // a recurring membership, mode:"payment" for a one-time package) —
        // best-effort, never allowed to affect the actual grant above.
        if (profile?.email) {
          const isSubscription = sessionMode === "subscription";
          const agreed = customPriceFields(meta);
          const agreedLine = agreed.priceCents != null
            ? ` Your price is $${(agreed.priceCents / 100).toFixed(2)}${isSubscription ? " each month" : ""}.`
            : "";
          try {
            await sendEmail(
              profile.email,
              isSubscription ? "Payment received" : "Package purchased",
              `Hi ${profile.name || "there"},\n\n` +
                `Your payment of $${(subtotalCents / 100).toFixed(2)} for ${plan?.name || "your plan"} was successful.` +
                agreedLine +
                `${isSubscription ? " Your membership is now active." : " Your package has been added to your account."}` +
                `\n\n${EMAIL_SIGNOFF}`,
            );
          } catch (emailErr) {
            console.error("stripe-webhook: payment receipt email failed:", emailErr instanceof Error ? emailErr.message : String(emailErr));
          }
          try {
            await pushToProfile(profileId, isSubscription ? "Payment received" : "Package purchased", `$${(subtotalCents / 100).toFixed(2)} for ${plan?.name || "your plan"}.`, {
              type: isSubscription ? "payment-received" : "package-purchased",
              ...(planId ? { plan_id: String(planId) } : {}),
            });
          } catch (pushErr) {
            console.error("stripe-webhook: payment receipt push failed:", pushErr instanceof Error ? pushErr.message : String(pushErr));
          }
        }

        // Points redemption — only written now that payment is actually
        // confirmed, matching this app's "nothing real for an abandoned
        // checkout" doctrine. The discount itself was already applied at
        // checkout time via a one-time Stripe coupon (create-checkout-session);
        // this just records the ledger row and clears the flag.
        const redeemedPoints = parseInt(meta.redeemed_points || "0", 10) || 0;
        if (redeemedPoints > 0) {
          const { error: redeemErr } = await admin.from("points_ledger").insert({
            client_id: profileId, amount: -redeemedPoints, type: "redeem", source: "redemption_checkout",
            source_ref_id: sourceRefId, created_at: new Date().toISOString(),
          });
          if (redeemErr) throw redeemErr;
          await admin.from("clients").update({ redeem_points_next_renewal: false }).eq("profile_id", profileId);
          console.log(`stripe-webhook: redeemed ${redeemedPoints} pts for ${profileId} on ${sourceRefId}`);
        }

        // Referral credit — only present in metadata on a client's
        // genuinely first-ever purchase (MembershipsHub only shows the
        // field then); still re-validated here rather than trusted.
        const referralEmail = meta.referral_email;
        if (referralEmail) {
          const { data: referrer } = await admin.from("profiles").select("id, name, email").eq("role", "client").ilike("email", referralEmail).maybeSingle();
          const { data: referrerClientRow } = referrer
            ? await admin.from("clients").select("membership_plan_id").eq("profile_id", referrer.id).maybeSingle()
            : { data: null };
          if (referrer && referrer.id !== profileId && referrerClientRow?.membership_plan_id) {
            const nowIso = new Date().toISOString();
            const { error: referralErr } = await admin.from("points_ledger").insert({
              client_id: referrer.id, amount: 3, type: "earn", source: "referral", source_ref_id: profileId,
              earned_at: nowIso, expires_at: new Date(Date.now() + SIX_MONTHS_MS).toISOString(), created_at: nowIso,
            });
            if (referralErr) throw referralErr;
            console.log(`stripe-webhook: referral credit — ${referrer.id} earned 3 points for referring ${profileId}`);
            if (referrer.email) {
              try {
                await sendReferralEmail(referrer.email, referrer.name || "there");
              } catch (emailErr) {
                console.error("stripe-webhook: referral email failed (points still credited):", emailErr instanceof Error ? emailErr.message : String(emailErr));
              }
            }

            // Merit Badge — Community Builder. This is the one trusted
            // place a referral is ever confirmed, so it's granted directly
            // here rather than via a client-triggered award-merit-badge
            // scan (there's nothing for a generic caller to re-verify).
            // Active for 6 months, reset by every new referral — award-
            // merit-badge's opportunistic recheck is what actually expires
            // a stale one (no cron), so a fresh referral just needs to
            // reset earned_at on the existing active row rather than
            // insert a second one (which the partial unique index would
            // reject anyway while one's still active).
            const { data: existingBadge } = await admin.from("merit_badges")
              .select("id").eq("client_id", referrer.id).eq("badge_key", "community_builder").is("revoked_at", null).maybeSingle();
            const badgeErr = existingBadge
              ? (await admin.from("merit_badges").update({ earned_at: nowIso, source_ref_id: profileId }).eq("id", existingBadge.id)).error
              : (await admin.from("merit_badges").insert({
                  client_id: referrer.id, badge_key: "community_builder", earned_method: "automatic", source_ref_id: profileId, earned_at: nowIso,
                })).error;
            if (badgeErr && badgeErr.code !== "23505") {
              console.error("stripe-webhook: community_builder badge upsert failed:", badgeErr.message);
            }
            await syncMeritBadgePoints(admin, referrer.id);
          } else {
            console.log(`stripe-webhook: referral email ${referralEmail} matched no active, distinct client — no credit given.`);
          }
        }
      }
    } else if (event.type === "customer.subscription.deleted") {
      const subscription = event.data.object as Stripe.Subscription;
      const endingClient = await clientBySubscription(admin, subscription.id, "profile_id, membership_plan_id, stripe_subscription_id, plans");
      if (endingClient?.profile_id) {
        // The ended membership's enrollment is marked cancelled rather than
        // removed: `plans` is also what says which plans a client holds, so
        // leaving it "active" would keep the dead membership bookable. Every
        // other plan in the list is untouched.
        const isSlot = endingClient.stripe_subscription_id === subscription.id;
        const enrollments: any[] = Array.isArray(endingClient.plans) ? endingClient.plans : [];
        const endedPlanId = isSlot
          ? endingClient.membership_plan_id
          : enrollments.find((e) => e?.subscriptionId === subscription.id)?.planId ?? null;
        const nextEnrollments = enrollments.map((e) =>
          e?.status === "active" && (e?.subscriptionId === subscription.id || e?.planId === endedPlanId)
            ? { ...e, status: "cancelled" }
            : e,
        );
        let update: Record<string, unknown> = { plans: nextEnrollments };
        if (isSlot) {
          // The primary slot is free again — hand it to the next plan the
          // client still holds (another membership first), so their other
          // plans keep working as before. membership_cancels_at follows
          // that plan: it's the "ends on <date>" countdown, and the one for
          // the plan that just ended is spent.
          const next = await nextSlotHolder(admin, nextEnrollments);
          update = {
            ...update,
            membership_plan_id: next?.planId ?? null,
            stripe_subscription_id: next?.subscriptionId ?? null,
            membership_cancels_at: next?.cancelsAt ?? null,
          };
        }
        const { error } = await admin.from("clients").update(update).eq("profile_id", endingClient.profile_id);
        if (error) throw error;
        console.log(`stripe-webhook: subscription ${subscription.id} ended, plan ${endedPlanId} cancelled`);
        // If that was their last plan, the trigger has just revoked the ONE
        // Fitness badge; re-run the points calculation so a bonus they no
        // longer qualify for is withdrawn rather than left standing. A
        // no-op when they still hold another plan.
        await syncMeritBadgePoints(admin, endingClient.profile_id);
        await clawbackReferral(endingClient.profile_id, "cancelled");
      }
    } else if (event.type === "customer.subscription.updated") {
      const subscription = event.data.object as Stripe.Subscription;

      // Case 0 — the first invoice was paid (incomplete -> trialing/active).
      // Link the subscription to its plan entry if the grant missed it.
      // Never for incomplete or failed subscriptions.
      if (["trialing", "active", "past_due"].includes(subscription.status)) {
        await linkSubscription(subscription.id, (subscription.metadata ?? {}) as Record<string, string>, customerIdOf(subscription.customer));
      }

      // Case 1 — a scheduled end-of-cycle plan change (change-membership-plan,
      // timing:"end_of_cycle") just transitioned: the subscription's price
      // now matches the ephemeral Price we created for phase 2. Stripe
      // doesn't send one clean "your scheduled change applied" event, so
      // this match against pending_plan_price_id is how it's detected.
      const currentPriceId = subscription.items.data[0]?.price?.id;
      if (currentPriceId) {
        const { data: scheduled } = await admin.from("clients")
          .select("profile_id, pending_plan_id, membership_plan_id, plans")
          .eq("stripe_subscription_id", subscription.id)
          .eq("pending_plan_price_id", currentPriceId)
          .maybeSingle();
        if (scheduled?.pending_plan_id) {
          const { data: incomingRow } = await admin.from("membership_plans")
            .select("data").eq("id", scheduled.pending_plan_id).maybeSingle();
          const { error } = await admin.from("clients").update({
            membership_plan_id: scheduled.pending_plan_id,
            // Same swap as an immediate change — the outgoing membership
            // stops being "held", the incoming one starts, packages stay.
            plans: swapMembershipEnrollment(scheduled.plans, scheduled.membership_plan_id, scheduled.pending_plan_id, incomingRow?.data?.termMonths ?? null),
            pending_plan_id: null, pending_plan_effective_at: null, pending_plan_price_id: null, stripe_schedule_id: null,
          }).eq("profile_id", scheduled.profile_id);
          if (error) throw error;
          console.log(`stripe-webhook: scheduled plan change applied for ${scheduled.profile_id} -> ${scheduled.pending_plan_id}`);
        }
      }

      // Case 2 — a freeze's pause_collection.resumes_at just passed and
      // Stripe auto-resumed billing on its own. Only when this event is the
      // pause ending (pause_collection was set before), so an unrelated
      // update to a never-paused subscription cannot end a freeze. The
      // subscription may be the primary one or any other membership's (C2).
      // endFreeze resumes the client's other subscriptions too, moves the
      // held sessions to start on the end day, and banks the frozen days.
      const previous = (event.data as { previous_attributes?: Record<string, unknown> }).previous_attributes ?? {};
      const pauseJustEnded = !subscription.pause_collection && previous.pause_collection != null;
      if (pauseJustEnded) {
        const owner = await clientBySubscription(admin, subscription.id, "profile_id");
        const stillFrozen = owner?.profile_id ? await loadFreezeClient(admin, String(owner.profile_id)) : null;
        if (stillFrozen?.membership_paused) {
          const today = pacificToday();
          const endsAt = stillFrozen.membership_freeze_ends_at ? String(stillFrozen.membership_freeze_ends_at) : today;
          // Stripe resumes an hour before the end day starts, so the freeze
          // ends on its end day, not today.
          const endDay = endsAt > today ? endsAt : today;
          await endFreeze(admin, stripe, stillFrozen, endDay, { resumeStripe: true });
          console.log(`stripe-webhook: freeze auto-resumed by Stripe for ${stillFrozen.profile_id}`);
        }
      }
    } else if (event.type === "invoice.payment_failed") {
      // NO AUTO-RETRY: this fires once per attempt and we act on the FIRST
      // failure as final — we never wait for Stripe's own retries to
      // exhaust. Smart Retries must also be turned off in the Stripe
      // Dashboard (see supabase/STRIPE_SETUP.md) so Stripe itself doesn't
      // silently retry the charge in the background behind this app's back.
      const invoice = event.data.object as Stripe.Invoice;
      // Either API shape: invoice.subscription or invoice.parent.subscription_details.
      const subscriptionId = subscriptionIdFromInvoice(invoice);
      if (subscriptionId && invoice.billing_reason === "subscription_cycle") {
        // A renewal of a subscription that was paid for once. Link it first
        // if it was granted without its id, so the failure is attributed.
        await linkSubscription(subscriptionId, subscriptionMetadataFromInvoice(invoice), customerIdOf(invoice.customer));
      }
      if (subscriptionId) {
        const clientRow = await clientBySubscription(admin, subscriptionId, "profile_id, membership_plan_id, stripe_subscription_id, sms_opt_in, plans");
        if (clientRow?.profile_id) {
          // Name the plan this subscription is actually for — the primary
          // slot's, or an additional membership's own.
          const failedPlanId = clientRow.stripe_subscription_id === subscriptionId
            ? clientRow.membership_plan_id
            : (clientRow.plans ?? []).find((e: any) => e?.subscriptionId === subscriptionId)?.planId ?? clientRow.membership_plan_id;
          clientRow.membership_plan_id = failedPlanId;
          const amountDue = invoice.amount_due ?? 0;
          const { error: flagErr } = await admin.from("clients").update({
            has_outstanding_balance: true,
            outstanding_balance_cents: amountDue,
            outstanding_invoice_id: invoice.id,
            outstanding_invoice_url: invoice.hosted_invoice_url ?? null,
            outstanding_since: new Date().toISOString(),
          }).eq("profile_id", clientRow.profile_id);
          if (flagErr) throw flagErr;

          const { data: profile } = await admin.from("profiles").select("name, phone").eq("id", clientRow.profile_id).maybeSingle();
          const { data: planRow } = clientRow.membership_plan_id
            ? await admin.from("membership_plans").select("data").eq("id", clientRow.membership_plan_id).maybeSingle()
            : { data: null };
          const plan = planRow?.data;
          const date = new Date().toISOString().slice(0, 10);
          const at = new Date().toLocaleString("en-US", { month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
          // Flag-only entry (amount left null, like the existing
          // late-cancel/no-show rows) — a permanent record it happened
          // without counting as real revenue anywhere in Reports.
          const { error: chargeErr } = await admin.from("charges").insert({
            client_id: clientRow.profile_id,
            client_name: profile?.name || "",
            type: "payment_failed",
            date, at,
            category: plan?.name || null,
            description: `Payment of $${(amountDue / 100).toFixed(2)} failed`,
            plan_id: clientRow.membership_plan_id || null,
            plan_name: plan?.name || null,
          });
          if (chargeErr) throw chargeErr;

          console.log(`stripe-webhook: payment failed for ${clientRow.profile_id}, invoice ${invoice.id}`);

          // Notifications spec — "Failed payment" (SMS). Same consent rules as
          // every automatic text (autoSms.ts): opted in, no STOP, texts not
          // turned off in the app. Quiet hours (9pm-8am Pacific): it waits
          // for 8:00am. One text per invoice.
          if (clientRow.sms_opt_in && profile?.phone) {
            try {
              await sendAutoSms(admin, {
                profileId: clientRow.profile_id as string,
                text: `Your payment of $${(amountDue / 100).toFixed(2)} for ${plan?.name || "your membership"} failed. Please update your payment method in the app to avoid a lapse.`,
                kind: "payment-failed",
                ref: String(invoice.id),
              });
            } catch (smsErr) {
              console.error("stripe-webhook: failed-payment SMS failed:", smsErr instanceof Error ? smsErr.message : String(smsErr));
            }
          }
        }
      }
    } else if (event.type === "invoice.voided") {
      const invoice = event.data.object as Stripe.Invoice;
      try {
        await releaseRenewalCredit(admin, invoice);
      } catch (creditErr) {
        console.error("stripe-webhook: couldn't return renewal credit:", creditErr instanceof Error ? creditErr.message : String(creditErr));
      }
    } else if (event.type === "invoice.created") {
      // Notifications spec — "Invoice generated". Requires "invoice.created"
      // to actually be added to this webhook's subscribed events in the
      // Stripe Dashboard (see supabase/STRIPE_SETUP.md) — Stripe only
      // delivers event types a webhook endpoint is explicitly subscribed
      // to, so this branch is inert (never invoked) until that's done.
      const invoice = event.data.object as Stripe.Invoice;
      let renewalCreditApplied = 0;
      try {
        renewalCreditApplied = await applyRenewalCredit(admin, stripe, invoice);
      } catch (creditErr) {
        console.error("stripe-webhook: renewal credit failed:", creditErr instanceof Error ? creditErr.message : String(creditErr));
        throw creditErr;
      }
      // Either API shape: invoice.subscription or invoice.parent.subscription_details.
      const subscriptionId = subscriptionIdFromInvoice(invoice);
      const agreedOnInvoice = customPriceFields(subscriptionMetadataFromInvoice(invoice));
      if (agreedOnInvoice.priceCents != null && invoice.id && !invoice.metadata?.custom_price_cents) {
        const copied = subscriptionMetadataFromInvoice(invoice);
        try {
          await stripe.invoices.update(invoice.id, {
            metadata: {
              custom_price_cents: String(agreedOnInvoice.priceCents),
              list_price_cents: String(copied.list_price_cents || ""),
            },
          });
        } catch (metaErr) {
          console.error("stripe-webhook: invoice price metadata failed:", metaErr instanceof Error ? metaErr.message : String(metaErr));
        }
      }
      if (subscriptionId) {
        const clientRow = await clientBySubscription(admin, subscriptionId, "profile_id");
        if (clientRow?.profile_id) {
          const { data: profile } = await admin.from("profiles").select("name, email").eq("id", clientRow.profile_id).maybeSingle();
          if (profile?.email) {
            const dueDate = invoice.due_date ? new Date(invoice.due_date * 1000).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" }) : null;
            const invoiceCents = Math.max(0, (invoice.amount_due ?? 0) - renewalCreditApplied);
            try {
              await sendEmail(
                profile.email,
                "A new invoice is ready",
                `Hi ${profile.name || "there"},\n\n` +
                  `A new invoice for $${(invoiceCents / 100).toFixed(2)} has been generated${dueDate ? `, due ${dueDate}` : ""}.` +
                  `${invoice.hosted_invoice_url ? `\n\nView it here: ${invoice.hosted_invoice_url}` : ""}` +
                  `\n\n${EMAIL_SIGNOFF}`,
              );
            } catch (emailErr) {
              console.error("stripe-webhook: invoice-generated email failed:", emailErr instanceof Error ? emailErr.message : String(emailErr));
            }
          }
        }
      }
    } else if (event.type === "invoice.paid") {
      const invoice = event.data.object as Stripe.Invoice;
      // Either API shape: invoice.subscription or invoice.parent.subscription_details.
      const subscriptionId = subscriptionIdFromInvoice(invoice);
      if (subscriptionId) {
        // Paid, so the subscription is real. Link it to its plan entry if it
        // was granted without its id (the lookups below depend on it).
        await linkSubscription(subscriptionId, subscriptionMetadataFromInvoice(invoice), customerIdOf(invoice.customer));

        // Clears an outstanding balance once it's actually settled — either
        // the client paid the same failed invoice via its hosted link, or a
        // later renewal succeeded. Only acts if the flag was actually set;
        // a normal renewal on an account with no outstanding balance is a
        // complete no-op here.
        const clientRow = await clientBySubscription(admin, subscriptionId, "profile_id, has_outstanding_balance");
        if (clientRow?.profile_id && clientRow.has_outstanding_balance) {
          const { error } = await admin.from("clients").update({
            has_outstanding_balance: false, outstanding_balance_cents: null,
            outstanding_invoice_id: null, outstanding_invoice_url: null, outstanding_since: null,
          }).eq("profile_id", clientRow.profile_id);
          if (error) throw error;
          console.log(`stripe-webhook: outstanding balance cleared for ${clientRow.profile_id}`);
        }

        // Notifications spec — "Membership renewal reminder". Interpreted
        // here as a renewal CONFIRMATION, fired the moment Stripe actually
        // renews the subscription — `billing_reason: "subscription_cycle"`
        // is Stripe's own marker that this invoice came from the normal
        // recurring cycle, not the first-ever payment (that's
        // "subscription_create", handled separately by checkout.session.
        // completed) or a plan-change proration. Independent of the
        // outstanding-balance branch above — fires on every normal renewal.
        if (invoice.billing_reason === "subscription_cycle" || invoice.billing_reason === "subscription_create") {
          const renewingClient = await clientBySubscription(
            admin,
            subscriptionId,
            "profile_id, membership_plan_id, plans, billing_anchor_day, membership_paused, membership_paused_at, membership_freeze_ends_at, session_count_override, session_count_override_month",
          );
          if (renewingClient?.profile_id) {
            await applyPaidRenewal(admin, renewingClient, subscriptionId, invoice);
          }
        }
        if (invoice.billing_reason === "subscription_cycle") {
          const renewingClient = await clientBySubscription(admin, subscriptionId, "profile_id, membership_plan_id, plans");
          if (renewingClient?.profile_id) {
            let renewalCents = customPriceFields(subscriptionMetadataFromInvoice(invoice)).priceCents ?? null;
            if (renewalCents == null) {
              try {
                const sub = await stripe.subscriptions.retrieve(subscriptionId);
                const unit = sub.items?.data?.[0]?.price?.unit_amount;
                if (typeof unit === "number") renewalCents = unit;
              } catch (priceErr) {
                console.error("stripe-webhook: renewal price read failed:", priceErr instanceof Error ? priceErr.message : String(priceErr));
              }
            }
            const renewed = renewalCents != null
              ? `Your membership just renewed — $${(renewalCents / 100).toFixed(2)}.`
              : `Your membership just renewed — $${((invoice.amount_paid ?? 0) / 100).toFixed(2)} charged.`;
            try {
              await pushToProfile(renewingClient.profile_id, "Membership renewed", renewed, {
                type: "membership-renewed",
                ...(renewingClient.membership_plan_id ? { plan_id: String(renewingClient.membership_plan_id) } : {}),
              });
            } catch (pushErr) {
              console.error("stripe-webhook: renewal push failed:", pushErr instanceof Error ? pushErr.message : String(pushErr));
            }
          }
        }
      }
    }
    return new Response(JSON.stringify({ ok: true }), { headers: { "Content-Type": "application/json" } });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("stripe-webhook: processing failed:", message);
    // A real failure, not a duplicate — remove the event id we recorded
    // above so Stripe's automatic retry gets processed for real instead of
    // being swallowed as "already handled".
    await admin.from("stripe_processed_events").delete().eq("id", event.id);
    return new Response(JSON.stringify({ error: message }), { status: 500, headers: { "Content-Type": "application/json" } });
  }
});
