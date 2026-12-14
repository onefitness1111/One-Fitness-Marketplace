// WHOOP posts here with no JWT. verify_jwt must be off.
// The X-WHOOP-Signature check is the gate: HMAC-SHA256 of the timestamp
// header plus the raw body, keyed with WHOOP_CLIENT_SECRET.
// The response is sent before the sync finishes.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { verifyWhoopWebhook } from "../_shared/whoop.mjs";
import { adminClient, clientIdForWhoopUser, executeWhoopSync, whoopEnv } from "../_shared/whoopSync.mjs";

serve(async (req) => {
  if (req.method !== "POST") return new Response("ok", { status: 200 });
  const raw = await req.text();
  const env = whoopEnv();
  const ok = await verifyWhoopWebhook({
    secret: env.clientSecret,
    timestamp: req.headers.get("x-whoop-signature-timestamp"),
    signature: req.headers.get("x-whoop-signature"),
    rawBody: raw,
  });
  if (!ok) return new Response("invalid signature", { status: 401 });

  let payload: { user_id?: number | string; type?: string };
  try {
    payload = JSON.parse(raw);
  } catch {
    return new Response("ok", { status: 200 });
  }

  const admin = adminClient();
  const clientId = await clientIdForWhoopUser(admin, payload.user_id);
  if (!clientId) return new Response("ok", { status: 200 });

  const sync = executeWhoopSync(admin, clientId).catch((error) => {
    console.error("whoop webhook sync failed", payload.type || "event", error instanceof Error ? error.message : "sync_failed");
  });
  const runtime = (globalThis as { EdgeRuntime?: { waitUntil: (promise: Promise<unknown>) => void } }).EdgeRuntime;
  if (runtime?.waitUntil) {
    runtime.waitUntil(sync);
    return new Response("ok", { status: 200 });
  }
  await sync;
  return new Response("ok", { status: 200 });
});
