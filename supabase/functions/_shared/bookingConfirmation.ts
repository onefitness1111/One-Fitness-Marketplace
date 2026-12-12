// The body of send-booking-confirmation, shared with booking by text.
// Same template, same claim on confirmation_emailed_at. A failed send
// releases the claim so a later try can still deliver it.
// This does not check who is signed in. The HTTP function does that first.
import { publicCoachName } from "./coachName.ts";
import { sendHtmlEmailOrThrow } from "./sendEmail.ts";
import { businessName, loadTemplate, renderEmail } from "./emailTemplates.ts";

// deno-lint-ignore no-explicit-any
type Admin = any;

export function timeLabel(slotMin: number): string {
  const h24 = Math.floor(slotMin / 60);
  const m = slotMin % 60;
  const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
  return `${h12}:${String(m).padStart(2, "0")} ${h24 >= 12 ? "PM" : "AM"}`;
}

export function dateLabel(iso: string): string {
  const d = new Date(iso + "T12:00:00Z");
  return d.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric", timeZone: "UTC" });
}

export function typeLabel(t: string): string {
  const v = (t || "").toLowerCase();
  if (v.includes("semi")) return "Semi-Private Coaching";
  if (v.includes("one") || v.includes("personal") || v.includes("private")) return "One-on-one";
  return t ? t.charAt(0).toUpperCase() + t.slice(1) : "Session";
}

export function locationName(raw: unknown): string {
  if (typeof raw === "string" && raw.trim()) return raw;
  if (raw && typeof raw === "object") {
    const n = raw as { name?: string; address?: string };
    return n.name || n.address || "";
  }
  return "";
}

export async function deliverBookingConfirmation(
  admin: Admin,
  bookingIds: string[],
): Promise<{ sent: boolean; reason?: string; sessions?: number }> {
  const claimed: string[] = [];
  try {
    const ids = [...new Set(bookingIds.map(String))].slice(0, 100);
    const { data: rows, error: loadErr } = await admin.from("bookings")
      .select("id, client_id")
      .in("id", ids);
    if (loadErr) throw loadErr;
    if (!rows || rows.length === 0) return { sent: false, reason: "no bookings" };

    const clientId = rows[0].client_id as string;
    if (rows.some((r: { client_id: string }) => r.client_id !== clientId)) {
      throw new Error("Bookings must all belong to one client.");
    }

    const template = await loadTemplate(admin, "booking_confirmation");
    if (!template || !template.enabled) return { sent: false, reason: "disabled" };

    const { data: won, error: claimErr } = await admin.from("bookings")
      .update({ confirmation_emailed_at: new Date().toISOString() })
      .in("id", rows.map((r: { id: string }) => r.id))
      .is("confirmation_emailed_at", null)
      .select("id, trainer_id, date, slot_min, session_type, location");
    if (claimErr) throw claimErr;
    if (!won || won.length === 0) return { sent: false, reason: "already confirmed" };
    claimed.push(...won.map((w: { id: string }) => w.id));

    const { data: client } = await admin.from("profiles").select("name, email").eq("id", clientId).maybeSingle();
    if (!client?.email) throw new Error("This client has no email address on file.");

    const trainerIds = [...new Set(won.map((w: { trainer_id: string }) => w.trainer_id))];
    const coachNames = new Map<string, string>();
    for (const id of trainerIds) coachNames.set(id as string, await publicCoachName(admin, id as string));
    const coachName = (id: string) => coachNames.get(id) ?? "your coach";

    const sessions = [...won]
      .sort((a: { date: string; slot_min: number }, b: { date: string; slot_min: number }) =>
        `${a.date}${String(a.slot_min).padStart(5, "0")}`.localeCompare(`${b.date}${String(b.slot_min).padStart(5, "0")}`))
      .map((w: { date: string; slot_min: number; trainer_id: string; session_type: string; location: unknown }) => ({
        session_date: dateLabel(String(w.date)),
        session_time: timeLabel(Number(w.slot_min)),
        coach_name: coachName(w.trainer_id),
        session_type: typeLabel(String(w.session_type)),
        session_location: locationName(w.location) || "See the app for the location",
      }));

    const firstName = ((client.name as string) || "there").trim().split(/\s+/)[0];
    const count = sessions.length;
    const business = await businessName(admin);
    const { subject, html } = renderEmail({
      template,
      business,
      sessions,
      vars: {
        client_first_name: firstName,
        business_name: business,
        session_count: `${count} session${count === 1 ? "" : "s"}`,
      },
    });

    await sendHtmlEmailOrThrow(client.email as string, subject, html);
    console.log(`send-booking-confirmation: ${count} session(s) -> ${client.email}`);
    return { sent: true, sessions: count };
  } catch (e) {
    if (claimed.length) {
      await admin.from("bookings").update({ confirmation_emailed_at: null }).in("id", claimed);
    }
    throw e;
  }
}
