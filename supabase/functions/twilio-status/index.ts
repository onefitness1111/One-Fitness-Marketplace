// Twilio delivery reports (StatusCallback) for texts we send.
//
// Twilio calls this when a text was sent with StatusCallback set to
// https://<project>.supabase.co/functions/v1/twilio-status. sendSms does
// that only after SMS_STATUS_CALLBACK_ENABLED is turned on. Nothing in the
// Twilio console changes. An https TWILIO_STATUS_CALLBACK_URL still counts
// as a signature candidate when that older secret is set.
//
// Deploy WITHOUT jwt verification (Twilio sends no JWT):
//   supabase functions deploy twilio-status --no-verify-jwt
// Every request must carry a valid X-Twilio-Signature.
//
// What it records, by message SID in sms_log: queued/sent/delivered/
// undelivered/failed and the error code. The same status is copied onto
// chat_auto_reply_sms when that row has this sid (or this message id).
// Statuses only move forward. A late "sent" does not replace "delivered",
// and "read" is ignored. No phone number or text is stored.
// Error 21610 (STOP at Twilio) marks the number opted out. Unreachable /
// landline errors mark it undeliverable so we stop trying.

import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { phoneTail, TWILIO_OPTED_OUT, TWILIO_UNDELIVERABLE } from "../_shared/phoneRules.mjs";
import { markPhone } from "../_shared/sendSms.ts";
import { smsStatusMovesForward } from "../_shared/smsStatus.mjs";
import { twilioSignatureMatches, webhookCandidates } from "../_shared/twilioWebhookUrl.ts";

const KNOWN = new Set(["accepted", "queued", "sending", "sent", "delivered", "undelivered", "failed", "read", "canceled"]);

// deno-lint-ignore no-explicit-any
async function advanceSmsLog(admin: any, sid: string, status: string, code: number | null): Promise<string | null> {
  const now = new Date().toISOString();
  for (let attempt = 0; attempt < 2; attempt++) {
    const { data: row, error } = await admin.from("sms_log").select("status, message_id").eq("sid", sid).maybeSingle();
    if (error) {
      console.warn(`twilio-status: log read failed: ${error.message}`);
      return null;
    }
    if (!row) {
      if (!smsStatusMovesForward("", status)) return null;
      const inserted = await admin.from("sms_log").insert({
        sid,
        status,
        error_code: code,
        updated_at: now,
      });
      if (inserted.error && (inserted.error as { code?: string }).code !== "23505") {
        console.warn(`twilio-status: log insert failed: ${inserted.error.message}`);
      }
      if (!inserted.error) return null;
      continue;
    }
    const current = String(row.status ?? "");
    const messageId = typeof row.message_id === "string" ? row.message_id : null;
    if (!smsStatusMovesForward(current, status)) return messageId;
    const updated = await admin.from("sms_log").update({
      status,
      error_code: code,
      updated_at: now,
    }).eq("sid", sid).eq("status", current).select("sid");
    if (updated.error) {
      console.warn(`twilio-status: log update failed: ${updated.error.message}`);
      return messageId;
    }
    if (Array.isArray(updated.data) && updated.data.length > 0) return messageId;
  }
  return null;
}

// deno-lint-ignore no-explicit-any
async function advanceChatDelivery(admin: any, sid: string, status: string, messageId: string | null): Promise<void> {
  const now = new Date().toISOString();
  const { data: bySid, error: sidError } = await admin
    .from("chat_auto_reply_sms")
    .select("sms_status")
    .eq("sms_sid", sid)
    .maybeSingle();
  if (sidError) {
    console.warn(`twilio-status: chat read failed: ${sidError.message}`);
    return;
  }
  if (bySid) {
    const current = bySid.sms_status == null ? "" : String(bySid.sms_status);
    if (!smsStatusMovesForward(current, status)) return;
    let query = admin.from("chat_auto_reply_sms").update({
      sms_status: status,
      sms_status_at: now,
    }).eq("sms_sid", sid);
    query = current ? query.eq("sms_status", current) : query.is("sms_status", null);
    const { error } = await query;
    if (error) console.warn(`twilio-status: chat update failed: ${error.message}`);
    return;
  }
  if (!messageId) return;
  const { data: byMsg, error: msgError } = await admin
    .from("chat_auto_reply_sms")
    .select("sms_status, sms_sid")
    .eq("message_id", messageId)
    .maybeSingle();
  if (msgError) {
    console.warn(`twilio-status: chat read failed: ${msgError.message}`);
    return;
  }
  if (!byMsg) return;
  if (byMsg.sms_sid && byMsg.sms_sid !== sid) return;
  const current = byMsg.sms_status == null ? "" : String(byMsg.sms_status);
  const patch: Record<string, string> = {};
  if (!byMsg.sms_sid) patch.sms_sid = sid;
  if (smsStatusMovesForward(current, status)) {
    patch.sms_status = status;
    patch.sms_status_at = now;
  }
  if (Object.keys(patch).length === 0) return;
  let query = admin.from("chat_auto_reply_sms").update(patch).eq("message_id", messageId);
  if (!byMsg.sms_sid) query = query.is("sms_sid", null);
  if (patch.sms_status) query = current ? query.eq("sms_status", current) : query.is("sms_status", null);
  const { error } = await query;
  if (error) console.warn(`twilio-status: chat update failed: ${error.message}`);
}

serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  try {
    const raw = await req.text();
    const params: Record<string, string> = {};
    for (const [k, v] of new URLSearchParams(raw)) params[k] = v;

    const override = Deno.env.get("TWILIO_STATUS_CALLBACK_URL") ?? null;
    const candidates = webhookCandidates({
      requestUrl: req.url,
      forwardedHost: req.headers.get("x-forwarded-host"),
      host: req.headers.get("host"),
      override,
      supabaseUrl: Deno.env.get("SUPABASE_URL") ?? null,
    });
    const signature = req.headers.get("x-twilio-signature") ?? "";
    const token = Deno.env.get("TWILIO_AUTH_TOKEN") ?? "";
    let ok = false;
    for (const url of candidates) {
      if (await twilioSignatureMatches(token, url, params, signature)) {
        ok = true;
        break;
      }
    }
    if (!ok) {
      console.warn(`twilio-status: signature matched none of ${candidates.length} candidates`);
      return new Response("Forbidden", { status: 403 });
    }

    const sid = String(params["MessageSid"] ?? params["SmsSid"] ?? "").trim();
    const status = String(params["MessageStatus"] ?? params["SmsStatus"] ?? "").trim().toLowerCase();
    const code = Number(params["ErrorCode"] ?? "") || null;
    const to = String(params["To"] ?? "");
    if (!sid || !KNOWN.has(status)) return new Response(null, { status: 204 });
    // Delivery only. A read receipt is not stored and does not change a row.
    if (status === "read") return new Response(null, { status: 204 });

    const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const messageId = await advanceSmsLog(admin, sid, status, code);
    await advanceChatDelivery(admin, sid, status, messageId);

    if (code && to) {
      if (TWILIO_OPTED_OUT.has(code)) await markPhone(to, "stop");
      else if (TWILIO_UNDELIVERABLE.has(code)) await markPhone(to, "undeliverable");
    }
    console.log(`twilio-status: ${status}${code ? ` (${code})` : ""} for …${phoneTail(to)}`);
    return new Response(null, { status: 204 });
  } catch (e) {
    console.error("twilio-status failed:", e instanceof Error ? e.message : String(e));
    return new Response(null, { status: 204 });
  }
});
