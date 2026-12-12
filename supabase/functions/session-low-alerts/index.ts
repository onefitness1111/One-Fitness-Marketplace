// Session alerts at 2 left and at 0.
//
// Proposed. Not deployed until you deploy this function.
// A timer calls it every hour with the header x-cron-secret set to the
// Vault secret apply_requests_cron. The password is not stored in this file.
//
// The database decides who is due and writes it once. This function sends
// that queue. Running it again does not send a second time.
//
// Clients get a push and, unless they opted out of email, a branded email.
// At 0 they also get a text when they have opted in. The owner gets a push.
// The coach of the client's next session (or their most recent) gets a push.
// Coaches are never texted. This does not read a saved trainer assignment,
// and the coach message has no phone, email, or bank details.
//
// A client with no push token still gets the email. Nothing here calls
// Stripe or charges a fee.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { businessName, loadTemplate, renderEmail } from "../_shared/emailTemplates.ts";
import { notifyProfile } from "../_shared/requestNotify.ts";
import { sendHtmlEmailOrThrow } from "../_shared/sendEmail.ts";
import { smsClientIfOptedIn } from "../_shared/notifySms.ts";
import {
  emailTemplateKey,
  firstName,
  staffSessionAlert,
} from "../_shared/sessionLow.mjs";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
};

type Job = {
  client_id: string;
  plan_id: string;
  enrollment_start: string;
  cycle_key: string;
  threshold: string;
  plan_kind: string;
  plan_name: string;
  remaining: number;
  renewal_label: string | null;
  title: string;
  body: string;
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const admin = createClient(url, serviceKey);

  try {
    const cron = req.headers.get("x-cron-secret");
    const { data: secretRow, error: secretErr } = await admin.rpc("cron_vault_secret");
    if (secretErr) console.error("cron vault read failed");
    const expected = typeof secretRow === "string" ? secretRow : "";
    if (!(expected.length > 0 && cron === expected)) {
      return new Response(JSON.stringify({ error: "Not allowed." }), {
        status: 401,
        headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
      });
    }

    const { error: scanErr } = await admin.rpc("scan_session_alerts");
    if (scanErr) throw new Error("Couldn't check session counts.");

    const { data: claimed, error: claimErr } = await admin
      .from("session_alert_outbox")
      .update({ processed_at: new Date().toISOString() })
      .is("processed_at", null)
      .select("client_id, plan_id, enrollment_start, cycle_key, threshold, plan_kind, plan_name, remaining, renewal_label, title, body");
    if (claimErr) throw new Error("Couldn't claim session alerts.");

    const jobs = (claimed || []) as Job[];
    const business = await businessName(admin);
    let sent = 0;

    for (const job of jobs) {
      try {
        await deliver(admin, job, business);
        sent += 1;
      } catch (e) {
        console.error("session alert send failed:", e instanceof Error ? e.message : String(e));
      }
    }

    return new Response(JSON.stringify({ ok: true, sent }), {
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : "Could not send session alerts.";
    console.error("session-low-alerts failed");
    return new Response(JSON.stringify({ error: message }), {
      status: 400,
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  }
});

function coachIdOf(row: unknown): string {
  if (typeof row === "string") return row;
  if (row && typeof row === "object") {
    for (const value of Object.values(row as Record<string, unknown>)) {
      if (typeof value === "string" && value.length > 0) return value;
    }
  }
  return "";
}

// deno-lint-ignore no-explicit-any
async function claimChannel(admin: any, job: Job, recipientId: string, channel: string): Promise<boolean> {
  const { error } = await admin.from("client_event_alerts").insert({
    kind: job.threshold === "0" ? "sessions-0" : "sessions-2",
    ref: `${job.plan_id}|${job.cycle_key}|${channel}`,
    recipient_id: recipientId,
    caller_id: job.client_id,
  });
  if (!error) return true;
  if ((error as { code?: string }).code === "23505") return false;
  console.error("session alert dedupe failed");
  return true;
}

// deno-lint-ignore no-explicit-any
async function deliver(admin: any, job: Job, business: string): Promise<void> {
  const { data: profile } = await admin.from("profiles").select("name, email").eq("id", job.client_id).maybeSingle();
  const { data: client } = await admin.from("clients").select("marketing_opt_out").eq("profile_id", job.client_id).maybeSingle();
  const name = String(profile?.name || "");
  const who = firstName(name);
  const email = String(profile?.email || "").trim();
  const optedOut = client?.marketing_opt_out === true;
  const data = {
    type: "sessions-low",
    client_id: job.client_id,
    plan_id: job.plan_id,
    threshold: job.threshold,
  };

  // Packages at 2 already get a push and a home card from package-renewal-alerts.
  const pushClient = !(job.plan_kind === "package" && job.threshold === "2");
  if (pushClient && await claimChannel(admin, job, job.client_id, "push")) {
    await notifyProfile(admin, job.client_id, job.title, job.body, false, data);
  }

  if (!optedOut && email && await claimChannel(admin, job, job.client_id, "email")) {
    const key = emailTemplateKey(job.plan_kind, job.threshold);
    const stored = await loadTemplate(admin, key);
    const template = stored && stored.enabled
      ? stored
      : stored && stored.enabled === false
        ? null
        : {
          key,
          enabled: true,
          subject: job.threshold === "0"
            ? (job.plan_kind === "membership" ? "Your sessions refill on {{renewal_date}}" : "Your {{plan_name}} is used up")
            : "{{sessions_left}} sessions left on {{plan_name}}",
          body: "Hi {{client_first_name}},\n\n{{message}}\n",
        };
    if (template) {
      const sessionsLeft = `${job.remaining} session${Number(job.remaining) === 1 ? "" : "s"}`;
      const { subject, html } = renderEmail({
        template,
        business,
        vars: {
          client_first_name: who === "A client" ? "there" : who,
          business_name: business,
          plan_name: job.plan_name,
          sessions_left: sessionsLeft,
          renewal_date: job.renewal_label || "your next renewal",
          message: job.body,
        },
      });
      try {
        await sendHtmlEmailOrThrow(email, subject, html);
      } catch (e) {
        console.error("session alert email failed:", e instanceof Error ? e.message : String(e));
      }
    }
  }

  if (job.threshold === "0" && await claimChannel(admin, job, job.client_id, "sms")) {
    try {
      await smsClientIfOptedIn(admin, job.client_id, `${job.title}. ${job.body}`, "sessions-low");
    } catch (e) {
      console.error("session alert text failed:", e instanceof Error ? e.message : String(e));
    }
  }

  const staffBody = staffSessionAlert({
    clientFirstName: who,
    planName: job.plan_name,
    threshold: job.threshold,
    kind: job.plan_kind,
    remaining: job.remaining,
    renewalLabel: job.renewal_label,
  });
  const staffTitle = job.threshold === "0" ? "Sessions used up" : "Sessions running low";

  const { data: owners } = await admin.from("profiles").select("id").eq("role", "owner");
  for (const owner of owners || []) {
    const id = String(owner.id || "");
    if (!id || !await claimChannel(admin, job, id, "owner")) continue;
    await notifyProfile(admin, id, staffTitle, staffBody, false, data);
  }

  const { data: coachIds, error: coachErr } = await admin.rpc("session_alert_coach_ids", { p_client: job.client_id });
  if (coachErr) console.error("session alert coaches failed");
  const coaches = Array.isArray(coachIds) ? coachIds : [];
  for (const row of coaches) {
    const id = coachIdOf(row);
    if (!id || !await claimChannel(admin, job, id, "coach")) continue;
    // Push only. Never a text.
    await notifyProfile(admin, id, staffTitle, staffBody, false, data);
  }
}
