// Database side of client-event alerts for send-push. The rules live in
// clientEventAlerts.mjs (unit-tested with node --test).
//
// Every read here filters on the caller's own id, so the event must be the
// caller's own. Recipients, title, and body come only from the server.
// Push for every alert. A signup, and a completed training or nutrition
// intake, also email each owner once, on the same claim as the push.
// Never SMS. Contact details are read only for that owner email and are
// not put on the push.
import { sendPush } from "./sendPush.ts";
import { sendEmail } from "./sendEmail.ts";
import { programAppLink } from "./programReadyEmail.mjs";
import type { Admin } from "./messagingGuard.ts";
import {
  CLIENT_ALERTS_PER_HOUR,
  EVENT_WINDOW_MIN,
  billingAddressOnFile,
  billingFromRecords,
  buildAlert,
  callerTargetAllowed,
  classifyClientPush,
  deliverOneRecipient,
  sameCoachName,
} from "./clientEventAlerts.mjs";

export type ClientPushResult = { ok: boolean; sent: number; skipped?: string };

async function ownerIds(admin: Admin): Promise<string[]> {
  const { data } = await admin.from("profiles").select("id").eq("role", "owner").is("deleted_at", null);
  return (data ?? []).map((r: { id: string }) => r.id);
}

// Owner accounts only, with the email on that account. Used for the signup
// email and the intake email. Other alerts keep using ownerIds and do not
// load addresses.
async function signupOwners(admin: Admin): Promise<{ id: string; email: string }[]> {
  const { data } = await admin.from("profiles").select("id, email").eq("role", "owner").is("deleted_at", null);
  return (data ?? []).map((r: { id: string; email: string | null }) => ({
    id: r.id,
    email: String(r.email ?? "").trim(),
  }));
}

type SignupBilling = { status: string; addressText?: string; card?: { brand?: string; last4?: string; expMonth?: number; expYear?: number } | null };

// Read-only Stripe GET. Never logs the response, which can carry a last 4.
async function stripeGet(path: string): Promise<Record<string, unknown>> {
  const secret = Deno.env.get("STRIPE_SECRET_KEY") ?? "";
  if (!secret) throw new Error("STRIPE_SECRET_KEY is not set");
  const res = await fetch(`https://api.stripe.com/v1/${path}`, {
    method: "GET",
    headers: { Authorization: `Bearer ${secret}`, "Stripe-Version": "2024-06-20" },
  });
  if (!res.ok) throw new Error(`Stripe read failed (${res.status})`);
  return await res.json() as Record<string, unknown>;
}

function addressParts(raw: unknown): { line1: string; line2: string; city: string; state: string; postal_code: string } | null {
  if (!raw || typeof raw !== "object") return null;
  const a = raw as Record<string, unknown>;
  return {
    line1: String(a.line1 ?? ""),
    line2: String(a.line2 ?? ""),
    city: String(a.city ?? ""),
    state: String(a.state ?? ""),
    postal_code: String(a.postal_code ?? ""),
  };
}

// The customer's default payment method, or the first saved card.
// A bank account counts as on file and its account number is not read.
async function readSavedPaymentMethod(customerId: string): Promise<{
  card: { brand: string; last4: string; expMonth: number; expYear: number } | null;
  cardAddress: { line1: string; line2: string; city: string; state: string; postal_code: string } | null;
  bankOnFile: boolean;
}> {
  const none = { card: null, cardAddress: null, bankOnFile: false };
  const customer = await stripeGet(`customers/${encodeURIComponent(customerId)}`);
  if (customer.deleted === true) return none;
  const invoice = customer.invoice_settings as { default_payment_method?: unknown } | undefined;
  const fallback = invoice?.default_payment_method;
  const defaultId = typeof fallback === "string" ? fallback : (fallback && typeof fallback === "object" ? String((fallback as { id?: string }).id ?? "") : "");
  const describe = (pm: Record<string, unknown>) => {
    const attached = pm.customer === customerId;
    if (!attached) return none;
    if (pm.type === "us_bank_account") return { card: null, cardAddress: null, bankOnFile: true };
    if (pm.type !== "card" || !pm.card || typeof pm.card !== "object") return none;
    const card = pm.card as { brand?: string; last4?: string; exp_month?: number; exp_year?: number };
    const details = pm.billing_details as { address?: unknown } | undefined;
    return {
      card: {
        brand: String(card.brand ?? ""),
        last4: String(card.last4 ?? ""),
        expMonth: Number(card.exp_month),
        expYear: Number(card.exp_year),
      },
      cardAddress: addressParts(details?.address),
      bankOnFile: false,
    };
  };
  let bankOnFile = false;
  if (defaultId) {
    const pm = await stripeGet(`payment_methods/${encodeURIComponent(defaultId)}`);
    const described = describe(pm);
    if (described.card) return described;
    bankOnFile = described.bankOnFile;
  }
  const list = await stripeGet(`customers/${encodeURIComponent(customerId)}/payment_methods?type=card&limit=1`);
  const first = Array.isArray(list.data) ? list.data[0] as Record<string, unknown> | undefined : undefined;
  const card = first ? describe(first) : none;
  return { card: card.card, cardAddress: card.cardAddress, bankOnFile: bankOnFile || card.bankOnFile };
}

// City and state live on the client row. Billing is the saved address
// and/or the Stripe customer's saved payment method. A failed read does
// not throw: the email still goes out, with billing marked unavailable.
async function readSignupClientFacts(admin: Admin, callerId: string): Promise<{ city: string; state: string; billing: SignupBilling }> {
  const unknown = { city: "", state: "", billing: { status: "unavailable" } as SignupBilling };
  try {
    const { data, error } = await admin.from("clients")
      .select("city, state, billing_address, stripe_customer_id")
      .eq("profile_id", callerId)
      .maybeSingle();
    if (error) {
      console.error("send-push: signup billing lookup failed:", error.message);
      return unknown;
    }
    const city = String(data?.city ?? "");
    const state = String(data?.state ?? "");
    const billingAddress = data?.billing_address ?? null;
    const customerId = String(data?.stripe_customer_id ?? "").trim();
    if (!customerId) return { city, state, billing: billingFromRecords({ billingAddress }) };
    try {
      const saved = await readSavedPaymentMethod(customerId);
      return {
        city,
        state,
        billing: billingFromRecords({
          billingAddress,
          cardAddress: saved.cardAddress,
          card: saved.card,
          bankOnFile: saved.bankOnFile,
        }),
      };
    } catch (e) {
      console.error("send-push: signup billing lookup failed:", e instanceof Error ? e.message : String(e));
      if (billingAddressOnFile(billingAddress)) return { city, state, billing: billingFromRecords({ billingAddress }) };
      return { city, state, billing: { status: "unavailable" } };
    }
  } catch (e) {
    console.error("send-push: signup billing lookup failed:", e instanceof Error ? e.message : String(e));
    return unknown;
  }
}

export async function handleClientPush(
  admin: Admin,
  callerId: string,
  body: { profileId?: unknown; title?: unknown },
): Promise<ClientPushResult> {
  const profileId = String(body.profileId ?? "").trim();
  const classified = classifyClientPush({ callerId, profileId, title: body.title });
  // The app's own "Welcome" / "Booking confirmed" style notices; client-notify
  // already confirms these, so do nothing and report success.
  if (classified.kind === "self") return { ok: true, sent: 0, skipped: "self" };
  if (!classified.kind) return { ok: false, sent: 0, skipped: "not-allowed" };

  const nowMs = Date.now();
  const since = new Date(nowMs - EVENT_WINDOW_MIN * 60_000).toISOString();
  const { data: me } = await admin.from("profiles").select("name, created_at, role").eq("id", callerId).maybeSingle();
  if (me?.role !== "client") return { ok: false, sent: 0, skipped: "not-allowed" };

  // deno-lint-ignore no-explicit-any
  const facts: any = { nowMs, clientName: me?.name ?? "", owners: [] };
  const signupOwnerEmails = new Map<string, string>();
  const intakeOwnerEmails = new Map<string, string>();
  let intakeClient: {
    clientName: string;
    clientEmail: string;
    clientPhone: string;
    form: string;
    appLink: string;
  } | null = null;
  let signupClient: {
    clientName: string;
    clientEmail: string;
    clientPhone: string;
    signedUpAt: string;
    city: string;
    state: string;
    billing: SignupBilling;
  } | null = null;
  switch (classified.kind) {
    case "booking": {
      const { data } = await admin.from("bookings")
        .select("id, trainer_id, date, slot_min, created_at")
        .eq("client_id", callerId).eq("trainer_id", profileId).gte("created_at", since)
        .order("created_at", { ascending: false }).limit(1).maybeSingle();
      facts.booking = data;
      break;
    }
    case "cancel": {
      const { data } = await admin.from("cancelled_visits")
        .select("booking_id, trainer_id, date, slot_min, status, cancelled_at")
        .eq("client_id", callerId).eq("trainer_id", profileId).gte("cancelled_at", since)
        .order("cancelled_at", { ascending: false }).limit(1).maybeSingle();
      facts.cancel = data;
      break;
    }
    case "signup": {
      const owners = await signupOwners(admin);
      facts.owners = owners.map((o) => o.id);
      facts.clientId = callerId;
      for (const o of owners) signupOwnerEmails.set(o.id, o.email);
      facts.profileCreatedAt = me?.created_at;
      // The caller's own contact row. Only the owner signup email reads it.
      const { data: contact } = await admin.from("profiles").select("email, phone").eq("id", callerId).maybeSingle();
      const place = await readSignupClientFacts(admin, callerId);
      signupClient = {
        clientName: String(me?.name ?? ""),
        clientEmail: String(contact?.email ?? ""),
        clientPhone: String(contact?.phone ?? ""),
        signedUpAt: String(me?.created_at ?? ""),
        city: place.city,
        state: place.state,
        billing: place.billing,
      };
      break;
    }
    case "measurement": {
      facts.owners = await ownerIds(admin);
      // Stamped by trg_client_records_stamp_measurement when an entry is added.
      const { data } = await admin.from("client_records").select("measurements_at").eq("profile_id", callerId).maybeSingle();
      facts.measurementAt = data?.measurements_at;
      break;
    }
    case "intake": {
      const owners = await signupOwners(admin);
      facts.owners = owners.map((o) => o.id);
      for (const o of owners) intakeOwnerEmails.set(o.id, o.email);
      const { data } = await admin.from("program_refresh_flags")
        .select("kind, flagged_at").eq("client_id", callerId).gte("flagged_at", since)
        .order("flagged_at", { ascending: false });
      const rows = (data ?? []) as { kind: string; flagged_at: string }[];
      const wantNutrition = classified.intakeKind === "nutrition";
      facts.intakeFlag = rows.find((r) => (r.kind === "nutrition") === wantNutrition) ?? null;
      const { data: subs } = await admin.from("intake_submissions")
        .select("assessment_key, created_at")
        .eq("client_id", callerId)
        .eq("completed", true)
        .gte("created_at", since)
        .order("created_at", { ascending: false });
      facts.intakeSubmissions = subs ?? [];
      // This client's own address, for the owner email only.
      const { data: contact } = await admin.from("profiles").select("email, phone").eq("id", callerId).maybeSingle();
      let appStoreUrl = "";
      try {
        const { data: config } = await admin.from("app_config").select("app_store_url").eq("id", "mobile").maybeSingle();
        appStoreUrl = String(config?.app_store_url ?? "");
      } catch (_e) {
        appStoreUrl = "";
      }
      intakeClient = {
        clientName: String(me?.name ?? ""),
        clientEmail: String(contact?.email ?? ""),
        clientPhone: String(contact?.phone ?? ""),
        form: "",
        appLink: programAppLink(appStoreUrl),
      };
      break;
    }
    case "swap": {
      facts.owners = await ownerIds(admin);
      // swaps_at / swap_log_id are stamped by trg_client_records_stamp_swap
      // when a saved workout gains (or changes) its swaps.
      const { data } = await admin.from("client_records")
        .select("swaps_at, swap_log_id, logs:data->workoutLogs, programs:data->savedPrograms")
        .eq("profile_id", callerId).maybeSingle();
      const logs = Array.isArray(data?.logs) ? data.logs : [];
      // deno-lint-ignore no-explicit-any
      const entry = logs.find((l: any) => String(l?.id ?? "") === String(data?.swap_log_id ?? ""));
      const count = Array.isArray(entry?.swaps) ? entry.swaps.length : 0;
      facts.swap = data?.swap_log_id ? { logId: data.swap_log_id, swapsAt: data.swaps_at, count } : null;
      const programs = Array.isArray(data?.programs) ? data.programs : [];
      // deno-lint-ignore no-explicit-any
      const program = programs.find((p: any) => String(p?.id ?? "") === String(entry?.programId ?? ""));
      const author = String(program?.createdBy ?? "").trim();
      if (author) {
        const { data: coaches } = await admin.from("trainers").select("profile_id, coach_name").not("coach_name", "is", null);
        // deno-lint-ignore no-explicit-any
        const hit = (coaches ?? []).find((t: any) => sameCoachName(t.coach_name, author));
        if (hit?.profile_id) {
          const { data: who } = await admin.from("profiles").select("role, deleted_at").eq("id", hit.profile_id).maybeSingle();
          if ((who?.role === "coach" || who?.role === "owner") && !who?.deleted_at) facts.programCoachId = hit.profile_id;
        }
      }
      break;
    }
  }

  const alert = buildAlert(classified, facts);
  if (!alert) return { ok: false, sent: 0, skipped: "no-matching-event" };
  if (intakeClient && alert.kind === "intake" && alert.form) intakeClient.form = String(alert.form);
  const { data: target } = await admin.from("profiles").select("role").eq("id", profileId).maybeSingle();
  if (!callerTargetAllowed(alert, profileId, String(target?.role ?? ""))) {
    return { ok: false, sent: 0, skipped: "wrong-recipient" };
  }

  // Per-client cap, then one row per (event, recipient) so repeats send nothing.
  const hourAgo = new Date(nowMs - 3_600_000).toISOString();
  const { count } = await admin.from("client_event_alerts")
    .select("ref", { count: "exact", head: true })
    .eq("caller_id", callerId).gte("created_at", hourAgo);
  if ((count ?? 0) >= CLIENT_ALERTS_PER_HOUR) return { ok: false, sent: 0, skipped: "rate-limited" };

  let sent = 0;
  for (const recipient of alert.recipients) {
    const ownerEmails = alert.kind === "intake" ? intakeOwnerEmails : signupOwnerEmails;
    const isOwnerMail = (alert.kind === "signup" || alert.kind === "intake") && ownerEmails.has(recipient);
    await deliverOneRecipient({
      claim: async () => {
        const { data: claimed, error } = await admin.from("client_event_alerts")
          .upsert(
            { caller_id: callerId, kind: alert.kind, ref: alert.ref, recipient_id: recipient },
            { onConflict: "kind,ref,recipient_id", ignoreDuplicates: true },
          )
          .select("ref");
        if (error) {
          console.error("send-push: client alert claim failed:", error.message);
          return false;
        }
        return !!claimed?.length;
      },
      alertKind: alert.kind,
      recipientRole: isOwnerMail ? "owner" : "",
      ownerEmail: isOwnerMail ? ownerEmails.get(recipient) ?? "" : "",
      client: alert.kind === "intake" ? intakeClient : signupClient,
      push: async () => {
        const { data: rows } = await admin.from("device_tokens").select("token").eq("profile_id", recipient);
        const tokens = (rows ?? []).map((r: { token: string }) => r.token);
        const data: Record<string, string> = { type: "client-event", kind: alert.kind, client_id: callerId };
        if (classified.kind === "booking" && facts.booking) {
          data.booking_id = String(facts.booking.id);
          if (facts.booking.date) data.date = String(facts.booking.date);
          if (facts.booking.slot_min != null) data.slot = String(facts.booking.slot_min);
          data.trainer_id = String(facts.booking.trainer_id);
        }
        if (classified.kind === "cancel" && facts.cancel) {
          data.booking_id = String(facts.cancel.booking_id);
          if (facts.cancel.date) data.date = String(facts.cancel.date);
          if (facts.cancel.slot_min != null) data.slot = String(facts.cancel.slot_min);
        }
        if (classified.kind === "intake" && facts.intakeFlag?.kind) data.program = String(facts.intakeFlag.kind);
        await sendPush(tokens, alert.title, alert.body, data);
        sent += tokens.length;
      },
      sendEmail,
    });
  }
  return { ok: true, sent };
}
