// How a stored phone becomes the Twilio request, and the words a coach sees
// when that request is refused. No database and no network.
//
// sendSms.ts builds every outbound text from smsOutboundFields, including
// the staff sender (send-sms). A profile stores 10 digits; Twilio needs E.164.

import { textableNumber } from "./phoneRules.mjs";

/**
 * StatusCallback URL for one text.
 *
 * Off unless SMS_STATUS_CALLBACK_ENABLED is 1, true, yes, or on. When that
 * flag is on and SUPABASE_URL is https, Twilio is told to call
 * ${SUPABASE_URL}/functions/v1/twilio-status. Nothing in the Twilio console
 * has to change. Any other flag value leaves the older
 * TWILIO_STATUS_CALLBACK_URL secret in charge, and only if that secret is
 * itself an https URL (smsOutboundFields drops anything else).
 */
export function smsStatusCallbackUrl({ enabled, supabaseUrl, legacyUrl } = {}) {
  const flag = String(enabled ?? "").trim().toLowerCase();
  const on = flag === "1" || flag === "true" || flag === "yes" || flag === "on";
  if (on) {
    const base = String(supabaseUrl ?? "").trim().replace(/\/+$/, "");
    if (base.startsWith("https://")) return `${base}/functions/v1/twilio-status`;
  }
  return String(legacyUrl ?? "").trim();
}

/**
 * Twilio form fields for one text, or null when the number cannot be texted.
 * StatusCallback is attached only for an https URL.
 */
export function smsOutboundFields({ to, from, body, statusCallback } = {}) {
  const e164 = textableNumber(to);
  if (!e164) return null;
  const fields = { To: e164, From: String(from ?? ""), Body: String(body ?? "") };
  const callback = String(statusCallback ?? "").trim();
  if (callback.startsWith("https://")) fields.StatusCallback = callback;
  return fields;
}

/** Words the sender sees when the shared text path did not send. */
export function staffSmsError(skipped, errorCode) {
  const code = Number(errorCode);
  if (skipped === "invalid number" || code === 21211) {
    return "That phone number can't receive texts. Check that it's a real mobile number.";
  }
  if (skipped === "opted out") {
    return "That person has opted out of text messages. The app chat still works.";
  }
  if (skipped === "undeliverable") {
    return "That number can't get texts. The app chat still works.";
  }
  if (skipped === "not configured") {
    return "SMS isn't set up yet — the gym needs to add its Twilio details.";
  }
  return "The SMS couldn't be sent — check the number and try again.";
}
