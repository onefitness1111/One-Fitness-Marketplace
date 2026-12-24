// A one-time phone alert that the app has been updated.
//
// Only the owner can call this, and only by tapping Send. Nothing here
// runs on a timer. The latest notice is saved on app_config so a client
// who opens the app still sees it, even if they missed the push.
// Deploy with the login check left on:
//   supabase functions deploy announce-app-update
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { sendPush } from "../_shared/sendPush.ts";
import { CORS_HEADERS, clip, json, requireStaff } from "../_shared/messagingGuard.ts";

const FALLBACK_STORE_URL = "https://apps.apple.com/app/one-fitness-marketplace/id6811959585";
const FALLBACK_MESSAGE =
  "The ONE Fitness app has been updated with lots of new features. Update now.";

function httpUrl(value: unknown): string | null {
  const text = String(value ?? "").trim();
  if (!text) return null;
  if (!/^https?:\/\//i.test(text)) {
    throw new Error("The update link must start with http:// or https://.");
  }
  if (text.length > 500) throw new Error("Update link is too long.");
  return text;
}

function storeFallback(value: unknown): string {
  const text = String(value ?? "").trim();
  if (/^https?:\/\//i.test(text)) return text;
  return FALLBACK_STORE_URL;
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  try {
    const { admin, role } = await requireStaff(req);
    if (role !== "owner") throw new Error("Only the owner can announce an update.");
    const body = await req.json();
    const title = clip(body.title ?? "ONE Fitness", 120, "Title");
    const text = clip(body.text ?? FALLBACK_MESSAGE, 500, "Message");

    const { data: config, error: configError } = await admin
      .from("app_config")
      .select("app_store_url")
      .eq("id", "mobile")
      .maybeSingle();
    if (configError) throw new Error("Couldn't load the update link.");

    const url = httpUrl(body.url) ?? storeFallback(config?.app_store_url);
    const announcementId = crypto.randomUUID();
    const sentAt = new Date().toISOString();

    const { error: saveError } = await admin
      .from("app_config")
      .update({
        announcement_id: announcementId,
        announcement_message: text,
        announcement_url: url,
        announcement_sent_at: sentAt,
      })
      .eq("id", "mobile");
    if (saveError) throw new Error("Couldn't save the announcement.");

    const { data: rows, error } = await admin.from("device_tokens").select("token");
    if (error) throw new Error("Couldn't load phones to notify.");
    const tokens = [...new Set((rows ?? []).map((row: { token?: string }) => String(row.token ?? "").trim()).filter(Boolean))];
    await sendPush(tokens, title, text, {
      kind: "app-update",
      announcement_id: announcementId,
      body: text,
      url,
    });
    return json({ ok: true, sent: tokens.length, announcement_id: announcementId, url });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("announce-app-update failed:", message);
    return json({ error: message }, 400);
  }
});
