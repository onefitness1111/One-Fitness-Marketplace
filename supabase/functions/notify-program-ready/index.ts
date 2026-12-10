// Tells a client their workout program or nutrition plan is ready.
//
// Proposed. Not deployed until you deploy this function.
// Called after a coach or the owner publishes a program (approves a draft,
// or saves a new one onto the client). The address is that client's own
// email on file. The body is written here. A draft, an edit, or a rebuild
// of a program they already have sends nothing. The claim row is the same
// table the other alerts use, so a retry does not send a second copy.
// A mailbox failure is logged and does not fail this call.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { publicCoachName } from "../_shared/coachName.ts";
import { businessName } from "../_shared/emailTemplates.ts";
import {
  CORS_HEADERS,
  json,
  memberById,
  requireStaff,
} from "../_shared/messagingGuard.ts";
import {
  announceBuiltProgram,
  mayAnnounceProgram,
  nutritionLiveBuilt,
  programAppLink,
  programReadyMessage,
} from "../_shared/programReadyEmail.mjs";
import { sendEmailOrThrow } from "../_shared/sendEmail.ts";

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });
  try {
    const body = await req.json().catch(() => ({}));
    const clientId = String(body.clientId ?? "").trim();
    const kind = body.kind === "nutrition" ? "nutrition" : body.kind === "workout" ? "workout" : "";
    const programId = String(body.programId ?? "").trim().slice(0, 80);
    if (!clientId || !kind || !programId) return json({ ok: false, sent: false, reason: "missing" }, 400);

    const { admin, userId } = await requireStaff(req);
    const member = await memberById(admin, clientId);
    if (!member || member.role !== "client") return json({ ok: false, sent: false, reason: "not-a-client" }, 400);

    const { data: row, error: readErr } = await admin
      .from("client_records")
      .select("data")
      .eq("profile_id", clientId)
      .maybeSingle();
    if (readErr) {
      console.error("notify-program-ready: record read failed:", readErr.message);
      return json({ ok: true, sent: false, reason: "read-failed" });
    }
    const data = (row?.data ?? {}) as Record<string, unknown>;
    const listKey = kind === "workout" ? "savedPrograms" : "savedNutritionPrograms";
    const programs = Array.isArray(data[listKey]) ? data[listKey] as Record<string, unknown>[] : [];

    let program: Record<string, unknown> | null = null;
    if (kind === "nutrition" && programId === "live") {
      if (!nutritionLiveBuilt(data.nutrition)) return json({ ok: true, sent: false, reason: "not-built" });
      program = { id: "live", status: "live", source: "coach" };
    } else {
      program = programs.find((p) => String(p?.id ?? "") === programId) ?? null;
    }
    if (!program) return json({ ok: true, sent: false, reason: "not-found" });

    const siblings = programs.filter((p) => String(p?.id ?? "") !== String(program?.id ?? ""));
    const decision = mayAnnounceProgram({ kind, program, siblings });
    if (!decision.send) return json({ ok: true, sent: false, reason: decision.reason });

    let business = "";
    try {
      business = await businessName(admin);
    } catch (_e) {
      business = "";
    }
    let appStoreUrl = "";
    try {
      const { data: config } = await admin.from("app_config").select("app_store_url").eq("id", "mobile").maybeSingle();
      appStoreUrl = String(config?.app_store_url ?? "");
    } catch (_e) {
      appStoreUrl = "";
    }
    const coachTitle = await publicCoachName(admin, userId);
    const message = programReadyMessage({
      kind,
      clientName: member.name,
      appLink: programAppLink(appStoreUrl),
      coachTitle,
      business,
    });

    const result = await announceBuiltProgram({
      decision,
      email: member.email,
      message,
      claim: async () => {
        const { data: claimed, error } = await admin.from("client_event_alerts")
          .upsert(
            { caller_id: userId, kind: "program-ready", ref: decision.ref, recipient_id: clientId },
            { onConflict: "kind,ref,recipient_id", ignoreDuplicates: true },
          )
          .select("ref");
        if (error) {
          console.error("notify-program-ready: claim failed:", error.message);
          return false;
        }
        return !!claimed?.length;
      },
      send: async (mail: { to: string; subject: string; text: string; html: string }) => {
        await sendEmailOrThrow(mail.to, mail.subject, mail.text, mail.html);
      },
    });
    if (!result.sent && result.reason === "email-failed") {
      console.error("notify-program-ready: email failed");
    }
    return json({ ok: true, sent: result.sent === true, reason: result.sent ? undefined : result.reason });
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    console.error("notify-program-ready failed:", message);
    const status = message === "Not signed in." ? 401 : 400;
    return json({ ok: false, sent: false, error: message }, status);
  }
});
