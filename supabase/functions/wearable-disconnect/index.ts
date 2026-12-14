// Signed-in client only. verify_jwt stays on.
// Revokes the WHOOP grant when the token still works, deletes the stored
// tokens, and clears values that WHOOP filled.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { disconnectWhoop, requireClient } from "../_shared/whoopSync.mjs";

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
    const result = await disconnectWhoop(auth.admin, auth.user.id);
    return new Response(JSON.stringify(result), {
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (error) {
    console.error("wearable-disconnect failed", error instanceof Error ? error.message : "failed");
    return new Response(JSON.stringify({ error: "Couldn't disconnect WHOOP. Try again." }), {
      status: 400,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  }
});
