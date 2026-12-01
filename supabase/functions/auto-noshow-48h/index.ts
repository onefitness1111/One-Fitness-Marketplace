// Automatic no-show, 48 hours after a session starts.
//
// Runs every 15 minutes from pg_cron (20261201014100_auto_noshow_cron.sql).
// A session still unmarked 48 hours after it started is marked no-show and
// charged $25 (noShowFeeCents), and the session is used. Only for sessions
// that started at or after the go-live time saved by that migration, so an
// older unmarked session is never charged. Never for a frozen client, never
// for the exempt client, never for a cancelled, staff or physical-assessment
// booking, and never a second fee on the same booking.
//
// The database decides what is due (auto_noshow_due), marks it
// (auto_noshow_mark, which never changes an existing mark), and locks in the
// one fee (claim_session_fee) before any card is tried. collectSessionFee is
// the same code a coach's mark uses: card first, then the unpaid balance.
//
// Deployed --no-verify-jwt (cron carries no user session) and gated by the
// timer's x-cron-secret (Vault secret via cron_vault_secret()).
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isCronRequest } from "../_shared/cronAuth.ts";
import { collectSessionFee } from "../_shared/sessionFee.ts";
import { isFeeExempt } from "../_shared/feeExempt.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

serve(async (req) => {
  if (!(await isCronRequest(admin, req))) {
    return new Response("Forbidden", { status: 403 });
  }

  try {
    const { data: due, error: dueErr } = await admin.rpc("auto_noshow_due", { p_limit: 100 });
    if (dueErr) throw new Error(dueErr.message);

    let marked = 0;
    let charged = 0;
    let onBalance = 0;
    for (const row of (due ?? []) as { booking_id: string }[]) {
      const bookingId = String(row.booking_id ?? "");
      if (!bookingId) continue;
      try {
        const { data: mark, error: markErr } = await admin.rpc("auto_noshow_mark", { p_booking: bookingId });
        if (markErr) throw new Error(markErr.message);
        if (mark?.due !== true) continue;
        if (mark?.marked === true) marked++;

        const { data: booking } = await admin.from("bookings").select("client_id").eq("id", bookingId).maybeSingle();
        if (!booking?.client_id || isFeeExempt(booking.client_id)) continue;

        const result = await collectSessionFee(admin, bookingId, "attendance", false);
        if (result.charged === true) charged++;
        else if (result.balanceRecorded === true) onBalance++;
      } catch (e) {
        console.error(`auto-noshow-48h: booking ${bookingId} failed:`, e instanceof Error ? e.message : String(e));
      }
    }

    console.log(`auto-noshow-48h: ${due?.length ?? 0} due, ${marked} marked, ${charged} charged, ${onBalance} on balance`);
    return new Response(JSON.stringify({ ok: true, due: due?.length ?? 0, marked, charged, onBalance }), {
      headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("auto-noshow-48h failed:", message);
    return new Response(JSON.stringify({ error: message }), { status: 500, headers: { "Content-Type": "application/json" } });
  }
});
