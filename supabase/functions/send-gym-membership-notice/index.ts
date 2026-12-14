// Sends the gym membership note the owner just reviewed.
//
// Proposed. Not deployed until you deploy this function.
// Apply 20261214203000_gym_membership_notices.sql first.
//
// The owner taps Send. Skip does not call this. A freeze that reaches its
// scheduled end date does not call this either. The To and CC addresses
// come from gym_membership_mail. The app cannot pick a different mailbox.
// The message is the client's full name and the dates. A phone number or
// an email address in the text is refused.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { businessName, renderEmail } from "../_shared/emailTemplates.ts";
import {
  PRIVATE_NOTICE_ERROR,
  isIsoDay,
  looksLikeEmail,
  noticeLeaksPrivate,
  unfreezeIsEarly,
} from "../_shared/gymMembershipNotice.mjs";
import {
  CORS_HEADERS,
  adminClient,
  callerRole,
  callerUser,
  clip,
  enforceRateLimit,
  json,
} from "../_shared/messagingGuard.ts";
import { sendEmailOrThrow } from "../_shared/sendEmail.ts";

function dayOf(value: unknown): string {
  const match = /^(\d{4}-\d{2}-\d{2})/.exec(String(value ?? "").trim());
  return match ? match[1] : "";
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  try {
    const body = await req.json();
    const clientId = String(body.clientId ?? "").trim();
    const pendingId = String(body.pendingId ?? "").trim();
    const kind = ["freeze", "resume", "pause", "cancel"].includes(body.kind) ? body.kind : "";
    const startOn = String(body.startOn ?? "").trim();
    const endOn = String(body.endOn ?? "").trim();
    const resumeOn = String(body.resumeOn ?? "").trim();
    const manual = body.manual === true;
    const subject = clip(body.subject, 200, "Subject");
    const text = clip(body.text, 4000, "Message");
    if (!clientId && !pendingId) throw new Error("clientId is required");
    if (!kind) throw new Error("This note has to be a freeze, a pause, a resume, or a cancel.");
    if (!isIsoDay(startOn) || !isIsoDay(endOn) || startOn > endOn) {
      throw new Error("Dates must be YYYY-MM-DD, and the end date has to be on or after the start.");
    }
    if (kind === "cancel" && startOn !== endOn) {
      throw new Error("A cancel note uses the date the membership ends.");
    }
    if (kind === "resume" && !manual) {
      if (!isIsoDay(resumeOn) || !unfreezeIsEarly(resumeOn, endOn)) {
        throw new Error("A freeze that ends on its scheduled date is not emailed. This note is only for ending one early.");
      }
    }
    if (kind === "resume" && manual && resumeOn !== endOn) {
      throw new Error("A resume note uses one date.");
    }
    if ((kind === "freeze" || kind === "pause") && resumeOn) {
      throw new Error("That note does not take a separate resume field.");
    }

    const user = await callerUser(req);
    const admin = adminClient();
    const role = await callerRole(admin, user.id);
    if (role !== "owner") throw new Error("Only the owner can email the gym about a membership.");

    const { data: mail } = await admin
      .from("gym_membership_mail")
      .select("gym_email, cc_email")
      .eq("id", "enrichfit")
      .maybeSingle();
    const gymEmail = String(mail?.gym_email ?? "").trim();
    const ccEmail = String(mail?.cc_email ?? "").trim();
    if (!looksLikeEmail(gymEmail)) {
      throw new Error("Add the gym email in Customize Platform before sending.");
    }
    const cc = looksLikeEmail(ccEmail) ? [ccEmail] : [];

    let pending: { id: string; client_id: string | null; client_name: string; ends_on: string } | null = null;
    if (pendingId) {
      const { data } = await admin
        .from("gym_membership_pending")
        .select("id, client_id, client_name, kind, ends_on")
        .eq("id", pendingId)
        .maybeSingle();
      if (!data || data.kind !== "cancel") throw new Error("That note is no longer waiting.");
      if (dayOf(data.ends_on) !== endOn) throw new Error("That note's date does not match.");
      pending = data;
    }

    const profileId = clientId || String(pending?.client_id ?? "");
    const { data: profile } = profileId
      ? await admin.from("profiles").select("role, name, email, phone").eq("id", profileId).maybeSingle()
      : { data: null };
    if (profile && profile.role !== "client") throw new Error("Couldn't find this client.");
    if (!profile && !pending) throw new Error("Couldn't find this client.");
    if (noticeLeaksPrivate(`${subject}\n${text}`, { email: profile?.email, phone: profile?.phone })) {
      throw new Error(PRIVATE_NOTICE_ERROR);
    }

    if (kind === "freeze" || (kind === "resume" && !manual)) {
      const { data: client } = await admin
        .from("clients")
        .select("membership_paused, membership_paused_at, membership_freeze_ends_at")
        .eq("profile_id", profileId)
        .maybeSingle();
      if (kind === "freeze") {
        if (dayOf(client?.membership_paused_at) !== startOn || dayOf(client?.membership_freeze_ends_at) !== endOn) {
          throw new Error("Those dates don't match the freeze on this membership.");
        }
      } else if (client?.membership_paused === true || dayOf(client?.membership_freeze_ends_at)) {
        throw new Error("End the freeze before asking the gym to resume it.");
      }
    }

    const rawName = String(pending?.client_name || profile?.name || "").replace(/\s+/g, " ").trim();
    const loggedName = !rawName || rawName.includes("@") ? "this client" : rawName.slice(0, 120);

    await enforceRateLimit(admin, user.id, "email");
    const business = await businessName(admin);
    const rendered = renderEmail({
      template: { key: "gym_membership_notice", enabled: true, subject, body: text },
      vars: {},
      business,
    });
    await sendEmailOrThrow(gymEmail, rendered.subject, text, rendered.html, { cc });

    const sentAt = new Date().toISOString();
    const { error: logError } = await admin.from("gym_membership_notices").insert({
      client_id: profileId || null,
      client_name: loggedName || null,
      kind,
      start_on: startOn,
      end_on: endOn,
      resume_on: kind === "resume" ? resumeOn : null,
      sent_at: sentAt,
    });
    if (pending) {
      await admin.from("gym_membership_pending").delete().eq("id", pending.id);
    }
    if (logError) {
      console.error("send-gym-membership-notice log failed:", logError.message);
      return json({
        ok: true,
        logged: false,
        sentAt,
        kind,
        error: "The email was sent, but it could not be recorded on the profile.",
      });
    }

    console.log(`send-gym-membership-notice: ${user.id} ${kind} ${clientId}`);
    return json({ ok: true, logged: true, sentAt, kind });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("send-gym-membership-notice failed:", message);
    const status = message.includes("Wait a few minutes") ? 429 : 400;
    return json({ error: message }, status);
  }
});
