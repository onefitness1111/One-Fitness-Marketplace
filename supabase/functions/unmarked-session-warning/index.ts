// Unmarked-session warning, 36 hours after a session starts.
//
// Runs every 15 minutes from pg_cron
// (20261201040100_unmarked_session_warning_cron.sql). That timer is not
// started by this file. A session still unmarked 36 hours after it started
// gets one warning, to the client and to that session's coach. The database
// decides who is due (unmarked_session_warning_due) and writes the notice
// once (unmarked_session_warning_claim). This function only delivers the
// words the database returned, as an app notification. It does not text,
// email, mark attendance, or charge.
//
// The in-app copy is the client_notices row written by the claim. The phone
// notification uses that same title and body. A later run finds the
// scheduled_notices row and does not send again.
//
// Deployed --no-verify-jwt (the timer carries no user session) and gated by
// the timer's x-cron-secret. Do not deploy until Coach Chris says so.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isCronRequest } from "../_shared/cronAuth.ts";
import { notifyProfile } from "../_shared/requestNotify.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

type Claim = {
  claimed?: boolean;
  clientId?: string | null;
  trainerId?: string | null;
  title?: string | null;
  clientBody?: string | null;
  coachBody?: string | null;
};

serve(async (req) => {
  if (!(await isCronRequest(admin, req))) {
    return new Response("Forbidden", { status: 403 });
  }

  try {
    const { data: due, error: dueErr } = await admin.rpc("unmarked_session_warning_due", { p_limit: 100 });
    if (dueErr) throw new Error(dueErr.message);

    let sent = 0;
    for (const row of (due ?? []) as { booking_id: string }[]) {
      const bookingId = String(row.booking_id ?? "");
      if (!bookingId) continue;
      try {
        const { data, error } = await admin.rpc("unmarked_session_warning_claim", { p_booking: bookingId });
        if (error) throw new Error(error.message);
        const claimed = (data ?? {}) as Claim;
        if (claimed.claimed !== true) continue;

        const title = String(claimed.title ?? "");
        const clientId = String(claimed.clientId ?? "");
        const trainerId = String(claimed.trainerId ?? "");
        const clientBody = String(claimed.clientBody ?? "");
        const coachBody = String(claimed.coachBody ?? "");
        if (clientId && clientBody) {
          await notifyProfile(admin, clientId, title, clientBody, false, {
            type: "unmarked-session",
            booking_id: bookingId,
            client_id: clientId,
          });
        }
        if (trainerId && trainerId !== clientId && coachBody) {
          await notifyProfile(admin, trainerId, title, coachBody, false, {
            type: "unmarked-session",
            booking_id: bookingId,
            client_id: clientId,
          });
        }
        sent++;
      } catch (e) {
        console.error(`unmarked-session-warning: booking ${bookingId} failed:`, e instanceof Error ? e.message : String(e));
      }
    }

    console.log(`unmarked-session-warning: ${due?.length ?? 0} due, ${sent} sent`);
    return new Response(JSON.stringify({ ok: true, due: due?.length ?? 0, sent }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("unmarked-session-warning failed:", message);
    return new Response(JSON.stringify({ error: message }), { status: 500, headers: { "Content-Type": "application/json" } });
  }
});
