// Signed-in client only. verify_jwt stays on.
// { "action": "status" } reads the link. Anything else pulls recent WHOOP
// data and merges it. Apple Health and Health Connect numbers are kept.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { executeWhoopSync, requireClient, whoopStatus } from "../_shared/whoopSync.mjs";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const auth = await requireClient(req);
    if (auth.error) {
      return new Response(JSON.stringify({ error: auth.error }), {
        status: auth.status,
        headers: { ...CORS, "Content-Type": "application/json" },
      });
    }
    const body = await req.json().catch(() => ({}));
    if (body?.action === "status") {
      const status = await whoopStatus(auth.admin, auth.user.id);
      return new Response(JSON.stringify(status), {
        headers: { ...CORS, "Content-Type": "application/json" },
      });
    }
    const result = await executeWhoopSync(auth.admin, auth.user.id);
    const status = result.ok ? 200 : 409;
    return new Response(JSON.stringify(result), {
      status,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (error) {
    console.error("wearable-sync failed", error instanceof Error ? error.message : "failed");
    return new Response(JSON.stringify({ ok: false, reason: "sync" }), {
      status: 400,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  }
});
