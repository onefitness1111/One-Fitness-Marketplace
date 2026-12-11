// One confirmation email per booking action.
//
//   { bookingIds: string[] }  -> the sessions the client just booked in ONE
//                                checkout/submit. Sent as ONE email listing all
//                                of them. Two separate submits = two emails.
//
// Never a duplicate: each booking is "claimed" by stamping
// bookings.confirmation_emailed_at only where it is still null, and only the
// bookings that claim succeeded for are listed. A booking already confirmed is
// silently left out, and if none remain nothing is sent. If the send itself
// fails the claim is released so a retry can still deliver it.
//
// Sent from the ONE Fitness mailbox (info@onefitnessworkout.com, via the shared
// Microsoft Graph sender) using the template below.
// The send itself lives in _shared/bookingConfirmation.ts so a text booking
// can use the same template and the same claim. This file still decides who
// is allowed to ask for the email.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { deliverBookingConfirmation } from "../_shared/bookingConfirmation.ts";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  const admin = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
  try {
    const { bookingIds } = await req.json();
    if (!Array.isArray(bookingIds) || bookingIds.length === 0) throw new Error("bookingIds is required");
    const ids = [...new Set(bookingIds.map(String))].slice(0, 100);

    const authed = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    });
    const { data: { user }, error: userErr } = await authed.auth.getUser();
    if (userErr || !user) throw new Error("Not signed in.");

    const { data: rows, error: loadErr } = await admin.from("bookings")
      .select("id, client_id")
      .in("id", ids);
    if (loadErr) throw loadErr;
    if (!rows || rows.length === 0) return json({ sent: false, reason: "no bookings" });

    // The recipient is the booking's client. Only that client (or staff) may
    // trigger it, and every booking in one call must belong to one client.
    const clientId = rows[0].client_id as string;
    if (rows.some((r) => r.client_id !== clientId)) throw new Error("Bookings must all belong to one client.");
    if (user.id !== clientId) {
      const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
      if (me?.role !== "owner" && me?.role !== "coach") throw new Error("Not allowed.");
    }

    const result = await deliverBookingConfirmation(admin, ids);
    return json(result);
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("send-booking-confirmation failed:", message);
    return json({ error: message }, 400);
  }
});
