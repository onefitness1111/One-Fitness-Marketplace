// Notices when a client has 2 sessions left, or has used them all.
//
// The database decides who is due (session_threshold_take) and claims each
// notice once per plan, per threshold, per cycle. This function only
// delivers it: a push and a home card, an email when the client has not
// opted out, and a text at 0 only when they already opted into texts.
// The owner gets a push and, when that email is switched on, an email.
// The coach of the next session (or the most recent one) gets a push.
// Coaches are never texted and never emailed.
//
// Deployed with the JWT check off (the timer carries no user session) and
// gated by the timer's x-cron-secret. Do not deploy until the owner says so.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isCronRequest } from "../_shared/cronAuth.ts";
import { businessName, loadTemplate, renderEmail, type Template } from "../_shared/emailTemplates.ts";
import { notifyProfile } from "../_shared/requestNotify.ts";
import { sendHtmlEmailOrThrow } from "../_shared/sendEmail.ts";
import { smsClientIfOptedIn } from "../_shared/notifySms.ts";
import {
  EMAIL_TEMPLATES,
  clientNotice,
  emailOptedOut,
  sessionsPhrase,
  staffNotice,
  templateKeyFor,
} from "../_shared/sessionThreshold.mjs";

const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

type StaffRow = { id?: string; role?: string };
type Delivery = {
  clientId?: string;
  planId?: string;
  planName?: string;
  kind?: string;
  threshold?: number;
  remaining?: number;
  enrollmentStart?: string;
  refillLabel?: string;
  clientName?: string;
  clientFirst?: string;
  notifyClient?: boolean;
  emailOptOut?: boolean;
  staff?: StaffRow[];
};

function builtinTemplate(key: string): Template {
  const row = EMAIL_TEMPLATES[key as keyof typeof EMAIL_TEMPLATES];
  return { key, enabled: true, subject: row.subject, body: row.body };
}

async function templateFor(key: string): Promise<Template | null> {
  const stored = await loadTemplate(admin, key);
  if (stored && stored.enabled === false) return null;
  if (stored) return stored;
  return builtinTemplate(key);
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok");
  if (!(await isCronRequest(admin, req))) {
    return new Response("Forbidden", { status: 403 });
  }

  try {
    const { data, error } = await admin.rpc("session_threshold_take", { p_limit: 50 });
    if (error) throw new Error(error.message);
    const payload = (data ?? {}) as { scanned?: number; deliveries?: Delivery[] };
    const deliveries = Array.isArray(payload.deliveries) ? payload.deliveries : [];
    const business = await businessName(admin);
    let sent = 0;

    for (const item of deliveries) {
      const clientId = String(item.clientId ?? "");
      const planId = String(item.planId ?? "");
      if (!clientId || !planId) continue;
      try {
        const clientCopy = clientNotice(item);
        const staffCopy = staffNotice(item);
        const threshold = Number(item.threshold);

        if (item.notifyClient) {
          await notifyProfile(admin, clientId, clientCopy.title, clientCopy.body, false, {
            type: clientCopy.pushType,
            client_id: clientId,
            plan_id: planId,
          });

          const noticeKind = threshold === 0
            ? (item.kind === "membership" ? "membership_used_up" : "package_used_up")
            : (item.kind === "membership" ? "membership_used_up" : "package_full");
          if (threshold === 0 || item.kind === "package") {
            const kind = threshold === 0 ? noticeKind : "package_full";
            const { error: noticeErr } = await admin.from("client_notices").insert({
              client_id: clientId,
              kind,
              plan_id: planId,
              enrollment_start: item.enrollmentStart || null,
              title: clientCopy.title,
              body: clientCopy.body,
              forfeited: false,
            });
            if (noticeErr && noticeErr.code !== "23505") {
              console.error("session threshold notice failed");
            }
          }

          if (!emailOptedOut(item.emailOptOut)) {
            const key = templateKeyFor(item);
            const template = await templateFor(key);
            const { data: profile } = await admin.from("profiles").select("email").eq("id", clientId).maybeSingle();
            const email = String(profile?.email ?? "").trim();
            if (template && email) {
              const { subject, html } = renderEmail({
                template,
                business,
                vars: {
                  client_first_name: String(item.clientFirst || "there"),
                  client_name: String(item.clientName || "there"),
                  plan_name: String(item.planName || "your plan"),
                  sessions_left: sessionsPhrase(item.remaining),
                  refill_date: String(item.refillLabel || ""),
                  notice: clientCopy.body,
                  business_name: business,
                },
              });
              try {
                await sendHtmlEmailOrThrow(email, subject, html);
              } catch (emailErr) {
                console.error("session threshold email failed:", emailErr instanceof Error ? emailErr.message : String(emailErr));
              }
            }
          }

          if (threshold === 0) {
            try {
              await smsClientIfOptedIn(admin, clientId, clientCopy.body, "sessions-used-up");
            } catch (smsErr) {
              console.error("session threshold text failed:", smsErr instanceof Error ? smsErr.message : String(smsErr));
            }
          }
        }

        const ownerTemplate = await templateFor("owner_session_alert");
        for (const person of item.staff || []) {
          const staffId = String(person.id ?? "");
          if (!staffId || staffId === clientId) continue;
          const role = person.role === "owner" ? "owner" : "coach";
          await notifyProfile(admin, staffId, staffCopy.title, staffCopy.body, false, {
            type: threshold === 0 ? "sessions-used-up" : "sessions-low",
            client_id: clientId,
            plan_id: planId,
          });
          if (role === "owner" && ownerTemplate) {
            const { data: owner } = await admin.from("profiles").select("email").eq("id", staffId).maybeSingle();
            const ownerEmail = String(owner?.email ?? "").trim();
            if (ownerEmail) {
              const { subject, html } = renderEmail({
                template: ownerTemplate,
                business,
                vars: {
                  client_name: String(item.clientName || "A client"),
                  plan_name: String(item.planName || "a plan"),
                  notice: staffCopy.body,
                  business_name: business,
                },
              });
              try {
                await sendHtmlEmailOrThrow(ownerEmail, subject, html);
              } catch (emailErr) {
                console.error("owner session email failed:", emailErr instanceof Error ? emailErr.message : String(emailErr));
              }
            }
          }
        }
        sent += 1;
      } catch (itemErr) {
        console.error("session threshold delivery failed:", itemErr instanceof Error ? itemErr.message : String(itemErr));
      }
    }

    return new Response(JSON.stringify({ ok: true, scanned: payload.scanned ?? 0, sent }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("session-threshold-alerts failed:", message);
    return new Response(JSON.stringify({ error: message }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }
});
