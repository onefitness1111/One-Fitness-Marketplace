// Sends one SMS on behalf of the owner or a coach.
//
// Proposed replacement. Not deployed until you deploy this function.
// The previous version let any signed-in person text any number.
//
// The number is looked up from the member's profile and sent through the
// shared sender, so a stored 10-digit number goes out as +1 E.164. A client
// cannot call this. Replies still land in app chat through the existing
// Twilio webhook.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { hasSmsConsent } from "../_shared/chatRouting.mjs";
import { requireCoachPermission } from "../_shared/coachPermissions.ts";
import {
  CORS_HEADERS,
  assertStaffMayMessage,
  clip,
  enforceRateLimit,
  json,
  memberById,
  requireStaff,
} from "../_shared/messagingGuard.ts";
import { sendSmsDetailed } from "../_shared/sendSms.ts";
import { staffSmsError } from "../_shared/smsOutbound.mjs";

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  try {
    const body = await req.json();
    const text = clip(body.text, 1000, "Message");
    const profileId = String(body.profileId ?? "").trim();
    if (!profileId) throw new Error("Choose a member to text.");

    const { admin, userId, role } = await requireStaff(req);
    const member = await memberById(admin, profileId);
    if (!member) throw new Error("That recipient isn't a member of ONE Fitness.");
    assertStaffMayMessage(role, member);
    // Texting a client is the owner's per-coach switch. Texts between staff are not covered.
    if (member.role === "client") await requireCoachPermission(admin, userId, role, "send_texts");
    if (!member.phone) throw new Error("That member has no phone number on file.");

    const { data: gate } = await admin
      .from("profiles")
      .select("sms_opted_out, sms_consent_at")
      .eq("id", member.id)
      .maybeSingle();
    const { data: clientRow } = await admin
      .from("clients")
      .select("sms_opt_in, sms_declined_at")
      .eq("profile_id", member.id)
      .maybeSingle();
    const optedOut = gate?.sms_opted_out === true || clientRow?.sms_declined_at != null;
    // This function never sends the consent invite. No consent, a decline,
    // or an opt-out is an error, not a text. Invites are sent only by
    // chat-auto-reply-sms, and only when sms_invite_enabled is on, the
    // client has never been invited, sms_declined_at is null, and they
    // have not opted out.
    // Clients still need a consent record. A coach or the owner is textable
    // with a phone number unless they opted out.
    const consented = hasSmsConsent({
      role: member.role,
      smsConsentAt: gate?.sms_consent_at,
      smsOptIn: clientRow?.sms_opt_in === true,
    });
    if (optedOut) throw new Error(staffSmsError("opted out"));
    if (!consented) throw new Error("That person hasn't agreed to text messages yet. The app chat still works.");

    const supplied = String(body.to ?? "").replace(/\D/g, "");
    const stored = member.phone.replace(/\D/g, "");
    if (supplied && !stored.endsWith(supplied.slice(-10)) && !supplied.endsWith(stored.slice(-10))) {
      throw new Error("That phone number doesn't match the member.");
    }

    const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
    const token = Deno.env.get("TWILIO_AUTH_TOKEN");
    const from = Deno.env.get("TWILIO_FROM_NUMBER");
    if (!sid || !token || !from) throw new Error(staffSmsError("not configured"));

    await enforceRateLimit(admin, userId, "sms");

    // Same sender as every other text: 10 digits on file become +1 E.164.
    // StatusCallback is set when SMS_STATUS_CALLBACK_ENABLED is on (the
    // twilio-status function URL), or when TWILIO_STATUS_CALLBACK_URL is
    // https. The result is written to sms_log. Consent was already checked above.
    // sms_phone_status still runs inside the sender and is not changed here.
    const result = await sendSmsDetailed(member.phone, text, { kind: "staff" });
    if (!result.ok) {
      console.error(
        `send-sms: refused for ${member.id} (${result.skipped ?? "unknown"}${result.errorCode ? ` ${result.errorCode}` : ""})`,
      );
      throw new Error(staffSmsError(result.skipped, result.errorCode));
    }

    console.log(`send-sms: ${userId} (${role}) -> ${member.id}`);
    return json({ ok: true });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("send-sms failed:", message);
    const status = message.includes("Wait a few minutes") ? 429 : 400;
    return json({ error: message }, status);
  }
});
