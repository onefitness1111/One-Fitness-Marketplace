// Signed-in client only. Creates a one-time state and returns the WHOOP
// authorize URL. verify_jwt stays on. Secrets are read from the environment.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { missingWhoopSecret, requireClient, startWhoopConnect } from "../_shared/whoopSync.mjs";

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
    if (missingWhoopSecret()) {
      console.error("whoop connect is missing a secret");
      return new Response(JSON.stringify({ error: "WHOOP sign-in is not set up yet." }), {
        status: 503,
        headers: { ...CORS, "Content-Type": "application/json" },
      });
    }
    const started = await startWhoopConnect(auth.admin, auth.user.id);
    return new Response(JSON.stringify({ url: started.url }), {
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (error) {
    console.error("wearable-connect-start failed", error instanceof Error ? error.message : "failed");
    return new Response(JSON.stringify({ error: "WHOOP didn't connect. Try again." }), {
      status: 400,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  }
});
