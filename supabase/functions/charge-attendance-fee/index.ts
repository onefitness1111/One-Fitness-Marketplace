// Charges the fee after a coach or the owner marks late cancel or no-show.
// Early cancel is free. A saved late cancel is the late fee, and the
// session goes back. A coach cannot save Late Cancel in the short window
// before the start, or at all after the start. The database refuses those
// marks. A no-show is $25 inside 48 hours after the start, and nothing
// after that. The session is used (the attendance mark already did that;
// this function does not change the session count).
// The amount was saved with the status change. This function collects that
// quote. It does not read the booking status again. Never while the client
// is frozen. A mark from before go-live is not collected.
//
// Proposed. Not deployed until you deploy this function.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireCoachPermission } from "../_shared/coachPermissions.ts";
import { collectSessionFee } from "../_shared/sessionFee.ts";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  let bookingId = "";
  let noteAdmin: ReturnType<typeof createClient> | null = null;
  let collectStarted = false;
  try {
    const body = await req.json();
    bookingId = String(body.bookingId ?? "");
    if (!bookingId) throw new Error("bookingId is required");

    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user } } = await authed.auth.getUser();
    if (!user) throw new Error("Not signed in.");

    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    noteAdmin = admin;
    const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
    if (me?.role !== "owner" && me?.role !== "coach") {
      throw new Error("Only a coach or the owner can mark attendance.");
    }
    await requireCoachPermission(admin, user.id, String(me.role), "charge_fees");

    // savedStatus may be on the body. The quote already stored with the
    // status change is what gets collected.
    collectStarted = true;
    const result = await collectSessionFee(admin, bookingId, "attendance", body.skipNotice === true);
    return new Response(JSON.stringify(result), {
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    let coachNote: string | null = null;
    if (collectStarted && bookingId && noteAdmin) {
      try {
        const { data } = await noteAdmin.rpc("record_coach_fee_outcome", {
          p_booking: bookingId,
          p_outcome: "failed",
        });
        const text = String(data ?? "").trim();
        if (text && !text.includes("@")) coachNote = text;
      } catch (_) {
        // The mark already saved. A missing note must not hide the error.
      }
    }
    return new Response(JSON.stringify({ error: message, failed: true, ...(coachNote ? { coachNote } : {}) }), {
      status: 400,
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  }
});
