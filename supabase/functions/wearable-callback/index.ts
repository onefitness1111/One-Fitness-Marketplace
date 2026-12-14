// WHOOP redirects the browser here with no JWT. verify_jwt must be off.
// The state row is the check. The code is exchanged here and the tokens
// are stored encrypted. The browser is sent back to onefitness://whoop.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { whoopReturnHtml } from "../_shared/whoop.mjs";
import { adminClient, completeWhoopConnect, executeWhoopSync, missingWhoopSecret } from "../_shared/whoopSync.mjs";

function page(result: string, reason?: string) {
  const html = whoopReturnHtml({ result, reason });
  return new Response(html, {
    status: 200,
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
  });
}

serve(async (req) => {
  const url = new URL(req.url);
  const state = url.searchParams.get("state") ?? "";
  const code = url.searchParams.get("code") ?? "";
  const oauthError = url.searchParams.get("error") ?? "";
  if (oauthError) return page("error", oauthError === "access_denied" ? "denied" : "denied");
  if (!code || !state) return page("error", "state");
  if (missingWhoopSecret()) {
    console.error("whoop callback is missing a secret");
    return page("error", "config");
  }
  const admin = adminClient();
  const done = await completeWhoopConnect(admin, { code, state });
  if (!done.ok || !done.clientId) return page("error", done.reason || "token");
  const sync = executeWhoopSync(admin, done.clientId).catch((error) => {
    console.error("whoop callback sync failed", error instanceof Error ? error.message : "sync_failed");
  });
  const runtime = (globalThis as { EdgeRuntime?: { waitUntil: (promise: Promise<unknown>) => void } }).EdgeRuntime;
  if (runtime?.waitUntil) runtime.waitUntil(sync);
  else await sync;
  return page("connected");
});
