// Records the outcome of a staff fee sent to a saved bank account.
// charge-client and stripe-webhook both call this. The database function
// complete_staff_bank_fee writes the fee once. A processing status is pending,
// not a decline and not a collected charge.
import { notifyProfile } from "./requestNotify.ts";
import {
  BANK_PROCESSING_OWNER_MESSAGE,
  canceledFeeShouldOwe,
  outstandingBalanceBody,
  staffFeeEventAction,
  staffFeePaidClientBody,
  staffFeeProcessingClientBody,
  staffFeeSpec,
} from "./feeBankCharge.mjs";

// deno-lint-ignore no-explicit-any
type Admin = any;

function relationMissing(error: { code?: string; message?: string } | null): boolean {
  if (!error) return false;
  const msg = `${error.code ?? ""} ${error.message ?? ""}`;
  return error.code === "42P01"
    || error.code === "PGRST202"
    || error.code === "PGRST205"
    || (/fee_bank_charges|complete_staff_bank_fee/i.test(msg) && /does not exist|schema cache|Could not find/i.test(msg));
}

export async function feeBankTableReady(admin: Admin): Promise<boolean> {
  const { error } = await admin.from("fee_bank_charges").select("payment_intent_id").limit(1);
  if (!error) return true;
  if (relationMissing(error)) return false;
  throw new Error(error.message);
}

export async function openProcessingFee(admin: Admin, ledgerId: string) {
  const { data, error } = await admin
    .from("fee_bank_charges")
    .select("payment_intent_id")
    .eq("ledger_id", ledgerId)
    .eq("status", "processing")
    .maybeSingle();
  if (error) {
    if (relationMissing(error)) return null;
    throw new Error(error.message);
  }
  return data;
}

// deno-lint-ignore no-explicit-any
async function readFeeStatus(admin: Admin, paymentIntentId: string): Promise<string | null> {
  const { data, error } = await admin
    .from("fee_bank_charges")
    .select("status")
    .eq("payment_intent_id", paymentIntentId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  return data?.status ?? null;
}

/// First writer inserts the pending row and tells the client. A retry does not.
export async function noteStaffBankFeePending(admin: Admin, spec: {
  paymentIntentId: string;
  clientId: string;
  kind: string;
  amountCents: number;
  paymentMethodId: string | null;
  ledgerId: string | null;
  createdBy: string | null;
}): Promise<boolean> {
  const { error } = await admin.from("fee_bank_charges").insert({
    payment_intent_id: spec.paymentIntentId,
    client_id: spec.clientId,
    fee_kind: spec.kind,
    amount_cents: spec.amountCents,
    payment_method_id: spec.paymentMethodId,
    ledger_id: spec.ledgerId,
    status: "processing",
    created_by: spec.createdBy,
  });
  if (error) {
    if (error.code === "23505") return false;
    throw new Error(error.message);
  }
  await notifyProfile(
    admin,
    spec.clientId,
    "Bank payment processing",
    staffFeeProcessingClientBody(spec.kind, spec.amountCents),
    false,
    { type: "fee-processing", client_id: spec.clientId, kind: spec.kind },
  );
  return true;
}

export async function settleStaffBankFee(admin: Admin, spec: {
  paymentIntentId: string;
  clientId: string;
  kind: string;
  amountCents: number;
  paymentMethodId: string | null;
  ledgerId: string | null;
  chargeId?: string | null;
  createdBy: string | null;
}, action: "paid" | "failed") {
  // A session fee already has its charges row. Put the PaymentIntent on
  // that row first so the bank settlement does not insert a second one.
  if (action === "paid" && spec.chargeId) {
    const { error: chargeErr } = await admin.from("charges").update({
      stripe_payment_intent_id: spec.paymentIntentId,
      payment_method_id: spec.paymentMethodId,
    }).eq("id", spec.chargeId);
    if (chargeErr) throw new Error(chargeErr.message);
  }
  const { data, error } = await admin.rpc("complete_staff_bank_fee", {
    p_intent: spec.paymentIntentId,
    p_status: action === "paid" ? "succeeded" : "failed",
    p_client: spec.clientId,
    p_kind: spec.kind,
    p_amount_cents: spec.amountCents,
    p_payment_method: spec.paymentMethodId,
    p_ledger: spec.ledgerId,
    p_created_by: spec.createdBy,
  });
  if (error) throw new Error(error.message);
  const result = (data ?? {}) as {
    outcome?: string;
    notify?: boolean;
    charged?: boolean;
    balanceRecorded?: boolean;
    alreadyRecorded?: boolean;
    ledgerId?: string | null;
    balanceCents?: number | null;
    amountCents?: number;
  };
  if (result.notify && result.outcome === "paid") {
    await notifyProfile(
      admin,
      spec.clientId,
      "Fee charged",
      staffFeePaidClientBody(spec.kind, spec.amountCents),
      false,
      { type: "fee-charged", client_id: spec.clientId, kind: spec.kind },
    );
  } else if (result.notify && result.outcome === "failed") {
    await notifyProfile(
      admin,
      spec.clientId,
      "Outstanding balance",
      outstandingBalanceBody(result.balanceCents),
      false,
      { type: "outstanding-balance", client_id: spec.clientId, kind: spec.kind },
    );
  }
  return {
    outcome: result.outcome ?? "ignored",
    charged: result.charged === true,
    balanceRecorded: result.balanceRecorded === true,
    alreadyRecorded: result.alreadyRecorded === true,
    ledgerId: result.ledgerId ?? null,
    balanceCents: result.balanceCents ?? null,
    amountCents: result.amountCents ?? spec.amountCents,
  };
}

/// Webhook entry. processing stays pending. succeeded and payment_failed
/// update the fee. A cancel owes the fee only when a debit was already pending.
export async function onStaffFeeBankEvent(admin: Admin, eventType: string, pi: {
  id?: string;
  amount?: number;
  status?: string;
  metadata?: Record<string, string>;
  payment_method?: unknown;
}) {
  const action = staffFeeEventAction(eventType);
  if (action === "ignore") return { outcome: "ignored" as const };
  const spec = staffFeeSpec(pi);
  if (!spec || spec.error) {
    if (String(pi?.metadata?.staff_fee || "") === "1") {
      throw new Error("The fee charge could not be recorded.");
    }
    return { outcome: "ignored" as const };
  }
  if (action === "pending") {
    if (pi.status !== "processing") return { outcome: "ignored" as const };
    await noteStaffBankFeePending(admin, spec);
    return { outcome: "pending" as const, message: BANK_PROCESSING_OWNER_MESSAGE };
  }
  if (action === "paid") return await settleStaffBankFee(admin, spec, "paid");
  if (action === "failed") return await settleStaffBankFee(admin, spec, "failed");
  if (action === "canceled") {
    const status = await readFeeStatus(admin, spec.paymentIntentId);
    if (!canceledFeeShouldOwe(status)) return { outcome: "ignored" as const };
    return await settleStaffBankFee(admin, spec, "failed");
  }
  return { outcome: "ignored" as const };
}
