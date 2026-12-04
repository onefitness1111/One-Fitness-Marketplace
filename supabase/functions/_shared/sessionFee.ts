// Charges a cancel fee or a no-show fee and tells the client.
// The amount comes from cancel_fee_for / attendance_fee_for in the database,
// through claim_session_fee. No fee for a past session, during a freeze, or
// for the exempt client. A cancel never changes how many sessions the client
// has left.
import { notifyProfile } from "./requestNotify.ts";
import { isFeeExempt } from "./feeExempt.ts";
import Stripe from "https://esm.sh/stripe@17.4.0?target=deno";

// deno-lint-ignore no-explicit-any
type Admin = any;

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", {
  apiVersion: "2024-06-20",
  httpClient: Stripe.createFetchHttpClient(),
});

function dollars(cents: number): string {
  return `$${(cents / 100).toFixed(2)}`;
}

export async function collectSessionFee(
  admin: Admin,
  bookingId: string,
  mode: "cancel" | "attendance",
  skipNotice: boolean,
): Promise<Record<string, unknown>> {
  // The database works out the fee and writes the one charges row for this
  // booking under a lock (claim_session_fee) BEFORE any card is tried. Only
  // the caller that wrote the row goes on to charge, so a second tap, a
  // retry, or a cancel and an attendance mark racing each other can never
  // create a second payment. Past sessions, a freeze, and the exempt client
  // come back with no fee and no row.
  const { data: claim, error: claimErr } = await admin.rpc("claim_session_fee", {
    p_booking: bookingId,
    p_mode: mode,
  });
  if (claimErr) throw new Error(claimErr.message);
  const cents = Number(claim?.cents ?? 0);
  const kind = String(claim?.kind ?? "free");
  const reason = claim?.reason ? String(claim.reason) : null;
  const returnsSession = claim?.returnsSession !== false;
  if (!Number.isFinite(cents) || cents <= 0) {
    return {
      charged: false,
      feeCents: 0,
      kind,
      returnsSession,
      ...(reason ? { skipped: true, reason } : {}),
    };
  }
  if (claim?.claimed !== true) {
    return { charged: false, alreadyCharged: true, feeCents: cents, kind };
  }

  const chargeId = String(claim.chargeId ?? "");
  const clientId = String(claim.clientId ?? "");
  if (!chargeId || !clientId) throw new Error("That booking has no client.");
  // The database already refuses this client; checked again here so no card
  // is ever touched for them.
  if (isFeeExempt(clientId)) {
    return { charged: false, feeCents: 0, kind, skipped: true, reason: "exempt", returnsSession };
  }
  const trainerId = claim.trainerId ? String(claim.trainerId) : null;
  const description = String(claim.description ?? "Late cancellation fee");

  let charged = false;
  let paymentIntentId: string | null = null;
  let paymentMethodId: string | null = null;
  const { data: clientRow } = await admin
    .from("clients")
    .select("stripe_customer_id, balance_cents")
    .eq("profile_id", clientId)
    .maybeSingle();
  const customerId = clientRow?.stripe_customer_id as string | undefined;
  if (customerId && Deno.env.get("STRIPE_SECRET_KEY")) {
    try {
      const methods = await stripe.paymentMethods.list({ customer: customerId, type: "card", limit: 1 });
      const pm = methods.data[0]?.id;
      if (pm) {
        paymentMethodId = pm;
        const intent = await stripe.paymentIntents.create(
          {
            amount: cents,
            currency: "usd",
            customer: customerId,
            payment_method: pm,
            off_session: true,
            confirm: true,
            description,
            metadata: { booking_id: bookingId, fee_kind: kind, charge_id: chargeId },
          },
          // One payment per claimed charges row, even if this request is retried.
          { idempotencyKey: sessionFeeIdempotencyKey(chargeId) },
        );
        paymentIntentId = intent.id;
        charged = intent.status === "succeeded";
        if (!charged) await cancelOpenIntent(intent.id);
      }
    } catch (e) {
      const err = e as { payment_intent?: { id?: string }; message?: string };
      paymentIntentId = err.payment_intent?.id ?? paymentIntentId;
      if (paymentIntentId) await cancelOpenIntent(paymentIntentId);
      console.error("session fee card charge failed:", e instanceof Error ? e.message : String(e));
      charged = false;
    }
  }

  if (charged) {
    const { error: updErr } = await admin
      .from("charges")
      .update({ stripe_payment_intent_id: paymentIntentId, payment_method_id: paymentMethodId })
      .eq("id", chargeId);
    if (updErr) console.error("session fee: card charged but the charge row was not updated:", updErr.message);
  }

  let balanceRecorded = false;
  let balanceCents = Number(clientRow?.balance_cents ?? 0);
  if (!charged) {
    const ledgerType = kind === "close" ? "close" : kind === "noshow" ? "noshow" : "late";
    const { data: recorded, error: recordErr } = await admin.rpc("record_unpaid_fee", {
      p_client: clientId,
      p_type: ledgerType,
      p_amount_cents: cents,
      p_booking: bookingId,
      p_created_by: trainerId,
      p_stripe_payment_intent: paymentIntentId,
      p_stripe_payment_method: paymentMethodId,
    });
    if (recordErr) throw new Error(recordErr.message);
    if (recorded?.skipped === true) {
      return { charged: false, feeCents: 0, kind, skipped: true, reason: String(recorded.reason ?? ""), returnsSession };
    }
    balanceRecorded = recorded?.alreadyRecorded !== true;
    balanceCents = Number(recorded?.balanceCents ?? balanceCents - cents);
  }

  const amount = dollars(cents);
  const returns = returnsSession && kind !== "noshow";
  const owed = dollars(Math.abs(balanceCents));
  if (!charged && balanceRecorded) {
    const body = `You have an outstanding balance of ${owed}. Please pay your balance to book sessions.`;
    await notifyProfile(admin, clientId, "Outstanding balance", body, false, {
      type: "outstanding-balance",
      client_id: clientId,
      booking_id: bookingId,
      kind,
    });
  } else if (!skipNotice && charged) {
    const body = returns
      ? `A ${amount} fee was charged. Your session is back on your plan.`
      : `A ${amount} no-show fee was charged. This session was used.`;
    await notifyProfile(admin, clientId, "Fee charged", body, false, {
      type: "fee-charged",
      client_id: clientId,
      booking_id: bookingId,
      kind,
    });
  }

  return {
    charged,
    balanceRecorded: !charged,
    balanceCents,
    feeCents: cents,
    kind,
    returnsSession: returns,
    alreadyRecorded: !charged && !balanceRecorded,
  };
}

/// Stripe idempotency key for one claimed fee row.
export function sessionFeeIdempotencyKey(chargeId: string): string {
  return `session-fee-${chargeId}`;
}

async function cancelOpenIntent(id: string) {
  try {
    await stripe.paymentIntents.cancel(id);
  } catch (_) {
    // Already canceled or already finished. The fee still goes on the balance.
  }
}
