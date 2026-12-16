// Booking branch for chat-auto-reply-sms.
//
// A client's text or in-app message is read here, on every client message,
// not only inside the 6-hour routing window. The window still decides which
// thread the message landed in. The reply goes back in that same thread.
//
// The model, when it is called, returns JSON only. Sentences come from
// textBooking.mjs. Nothing here charges a card or texts a coach.
import { askModel } from "./estimateAuth.ts";
import { canText, loadTextPerson } from "./autoSms.ts";
import { deliverBookingConfirmation } from "./bookingConfirmation.ts";
import { clientToStaff, smsRecipientId } from "./chatRouting.mjs";
import { loadParty } from "./chatPeople.ts";
import { sendPush } from "./sendPush.ts";
import { sendSmsDetailed } from "./sendSms.ts";
import { pushStaffForClientMessage } from "./staffAlert.ts";
import {
  addDaysIso,
  annotateSlots,
  bookedReply,
  bookingReplyRow,
  buildOfferedSlots,
  businessText,
  choosePlan,
  coachBookingPush,
  coachForwardPush,
  coachForwardThread,
  decideTextBooking,
  earlyBookingQuiet,
  formatWhen,
  normalizeModelParse,
  openQuestionExpired,
  parseRegex,
  prefilter,
  reasonReply,
  messageCameBySms,
  upcomingDays,
  waitlistJoinedReply,
  alreadyWaitlistedReply,
} from "./textBooking.mjs";

// deno-lint-ignore no-explicit-any
type Admin = any;

const MODEL = "claude-opus-5";

const MODEL_SYSTEM =
  "You read one client message about a fitness session and return JSON only. " +
  "Schema: {\"intent\":\"book|ask_space|accept|decline|choose|other\",\"date\":\"YYYY-MM-DD or null\"," +
  "\"time\":\"h:mm AM/PM or null\",\"daypart\":\"am|pm|null\",\"session_type\":null,\"discipline\":null," +
  "\"coach\":null,\"ambiguity\":[],\"choice\":null}. " +
  "intent book is an imperative such as book me, put me in, or can I book. " +
  "intent ask_space is a question such as is there space. " +
  "intent accept is yes. intent decline is no. intent choose is 1 or 2. " +
  "Cancel, reschedule, billing, and anything else are other. " +
  "ambiguity lists only what is missing: day, ampm, or coach. " +
  "Do not write a sentence. JSON only.";

export async function textBookingGate(
  admin: Admin,
  msg: { client_id?: string | null; body?: string | null; who?: string | null },
  senderRole: string,
): Promise<{ enabled: boolean; mode: "watch" | "live"; candidate: boolean }> {
  const off = { enabled: false, mode: "live" as const, candidate: false };
  if (senderRole !== "client" || msg.who === "auto" || !msg.client_id) return off;
  let enabled = false;
  let mode: "watch" | "live" = "live";
  try {
    const { data, error } = await admin
      .from("app_config")
      .select("text_booking_enabled, text_booking_mode")
      .eq("id", "mobile")
      .maybeSingle();
    if (error || !data || data.text_booking_enabled !== true) return off;
    enabled = true;
    mode = data.text_booking_mode === "watch" ? "watch" : "live";
  } catch {
    return off;
  }
  let open = false;
  try {
    const { data } = await admin
      .from("text_booking_offers")
      .select("id")
      .eq("client_id", msg.client_id)
      .eq("status", "open")
      .limit(1);
    open = Array.isArray(data) && data.length > 0;
  } catch {
    open = false;
  }
  return { enabled, mode, candidate: prefilter(String(msg.body || ""), open) };
}

function cameBySms(msg: { channel?: string | null; origin_channel?: string | null }): boolean {
  return messageCameBySms(msg);
}

// The owner profile is the business. Nov 16–17 auto replies that did save
// stored the client's id for a business note, which makes the note look
// like the client wrote it. who stays "auto": the client app puts that on
// the incoming side, and the insert trigger does not text the row again.
async function businessSenderId(admin: Admin): Promise<string | null> {
  try {
    const { data, error } = await admin
      .from("profiles")
      .select("id")
      .eq("role", "owner")
      .is("deleted_at", null)
      .order("created_at", { ascending: true })
      .limit(1);
    if (error || !data?.length || !data[0]?.id) return null;
    return data[0].id as string;
  } catch {
    return null;
  }
}

async function readIntent(
  text: string,
  now: Date,
  pending: { request?: Record<string, unknown>; options?: unknown[] } | null,
  recent: string[],
) {
  const regex = parseRegex(text, now);
  if (regex.terminal) return regex;
  if (pending && (regex.intent === "accept" || regex.intent === "decline" || regex.intent === "choose")) return regex;
  const days = upcomingDays(now, 21).map((d: { date: string; weekday: string }) => `${d.weekday} ${d.date}`).join("\n");
  const prompt = [
    `Now in Los Angeles: ${now.toISOString()}`,
    "Upcoming days:",
    days,
    pending ? `Pending offer: ${JSON.stringify({ phase: pending.request?.phase, options: pending.options || [] }).slice(0, 1500)}` : "Pending offer: none",
    recent.length ? `Recent messages:\n${recent.join("\n")}` : "Recent messages: none",
    `Message: ${text.slice(0, 500)}`,
  ].join("\n");
  try {
    const raw = await askModel({
      model: MODEL,
      max_tokens: 300,
      temperature: 0,
      system: MODEL_SYSTEM,
      messages: [{ role: "user", content: prompt }],
    });
    const model = normalizeModelParse(raw);
    if (!model) return regex;
    if (regex.intent === "book" || regex.intent === "ask_space") {
      return {
        ...model,
        intent: model.intent === "other" ? regex.intent : model.intent,
        date: model.date || regex.date,
        time: model.time || regex.time,
        minutes: regex.minutes ?? model.minutes,
        hour12: model.hour12 ?? regex.hour12,
        minute: model.minute ?? regex.minute,
        daypart: model.daypart || regex.daypart,
        coach: model.coach || regex.coach,
        terminal: false,
      };
    }
    return model;
  } catch {
    return regex;
  }
}

async function pushTokens(admin: Admin, profileId: string): Promise<string[]> {
  const { data } = await admin.from("device_tokens").select("token").eq("profile_id", profileId);
  return (data || []).map((r: { token: string }) => r.token).filter(Boolean);
}

async function say(
  admin: Admin,
  msg: { id: string; client_id: string; trainer_id: string | null; routed_to?: string | null; channel?: string | null; origin_channel?: string | null },
  reply: string,
  businessId: string | null,
) {
  const body = businessText(reply);
  if (!businessId) {
    console.warn("text booking reply not saved: no business sender");
  } else {
    const { error } = await admin.from("messages").insert(bookingReplyRow({
      clientId: msg.client_id,
      trainerId: msg.trainer_id,
      routedTo: msg.routed_to,
      senderId: businessId,
      reply,
    }));
    if (error) console.warn(`text booking reply not saved: ${error.message}`);
  }
  await sendPush(await pushTokens(admin, msg.client_id), "ONE Fitness Marketplace", reply.slice(0, 180), {
    type: "chat",
    message_id: msg.id,
    client_id: msg.client_id,
  });
  if (cameBySms(msg)) {
    const person = await loadTextPerson(admin, msg.client_id);
    if (canText(person)) {
      await sendSmsDetailed(person.phone, body, { kind: "chat" });
    }
  }
}

async function notifyCoach(
  admin: Admin,
  coachId: string,
  clientId: string,
  title: string,
  body: string,
  ref: string,
  kind: string,
) {
  const { error } = await admin.from("client_event_alerts").insert({
    kind,
    ref,
    recipient_id: coachId,
    caller_id: clientId,
  });
  if (error) {
    if ((error as { code?: string }).code === "23505") return;
    console.warn(`text booking coach alert not saved: ${error.message}`);
  }
  await sendPush(await pushTokens(admin, coachId), title, body.slice(0, 180), {
    type: "chat",
    client_id: clientId,
  });
}

function optionRow(slot: {
  trainerId: string;
  coachName: string;
  date: string;
  slot: number;
  sessionType: string;
  discipline: string;
  location: string;
  durationMin?: number;
}) {
  return {
    trainerId: slot.trainerId,
    coachName: slot.coachName,
    date: slot.date,
    slot: slot.slot,
    sessionType: slot.sessionType,
    discipline: slot.discipline || "",
    location: slot.location || "",
    durationMin: slot.durationMin || 60,
  };
}

/** Closes the client's open booking question. Used when a coach or the owner writes. */
export async function closeOpenTextBooking(admin: Admin, clientId: string, outcome: string): Promise<void> {
  if (!clientId) return;
  const { error } = await admin
    .from("text_booking_offers")
    .update({
      status: "superseded",
      resolved_at: new Date().toISOString(),
      outcome,
    })
    .eq("client_id", clientId)
    .eq("status", "open");
  if (error) console.warn(`text booking close: ${error.message}`);
}

async function loadPriorTurn(admin: Admin, msg: { id: string; client_id: string; trainer_id?: string | null; created_at?: string | null }) {
  let query = admin
    .from("messages")
    .select("id, sender_id, who, created_at, trainer_id")
    .eq("client_id", msg.client_id)
    .neq("id", msg.id)
    .order("created_at", { ascending: false })
    .limit(1);
  if (msg.created_at) query = query.lte("created_at", msg.created_at);
  if (msg.trainer_id) query = query.eq("trainer_id", msg.trainer_id);
  else query = query.is("trainer_id", null);
  const { data } = await query;
  const prior = data?.[0];
  if (!prior) return null;
  if (prior.who === "auto") return { role: "owner", who: "auto", createdAt: prior.created_at };
  const party = prior.sender_id ? await loadParty(admin, prior.sender_id) : null;
  return {
    role: party?.role || "",
    who: String(prior.who || ""),
    createdAt: prior.created_at,
  };
}

export async function runTextBooking(admin: Admin, messageId: string): Promise<{ handled: boolean; outcome: string }> {
  const { data: msg, error } = await admin
    .from("messages")
    .select("id, client_id, trainer_id, sender_id, who, body, channel, origin_channel, routed_to, created_at")
    .eq("id", messageId)
    .maybeSingle();
  if (error || !msg || msg.who === "auto" || !msg.client_id) return { handled: false, outcome: "" };
  const sender = await loadParty(admin, msg.sender_id as string);
  if (!sender || sender.role !== "client") return { handled: false, outcome: "" };

  const gate = await textBookingGate(admin, msg, sender.role);
  if (!gate.enabled || !gate.candidate) return { handled: false, outcome: "" };

  const now = new Date();
  const today = upcomingDays(now, 0)[0].date as string;
  const until = addDaysIso(today, 30);
  const text = String(msg.body || "");

  const { data: offerRows } = await admin
    .from("text_booking_offers")
    .select("id, status, request, options, expires_at, created_at")
    .eq("client_id", msg.client_id)
    .eq("status", "open")
    .order("created_at", { ascending: false })
    .limit(1);
  let open = offerRows?.[0] ?? null;
  if (open && openQuestionExpired({
    status: open.status,
    expiresAt: open.expires_at,
    createdAt: open.created_at,
    request: open.request,
  }, now)) {
    await admin.from("text_booking_offers").update({ status: "expired", resolved_at: now.toISOString() }).eq("id", open.id).eq("status", "open");
    open = { ...open, status: "expired" };
  }

  const since = new Date(now.getTime() - 60 * 60 * 1000).toISOString();
  const { count } = await admin
    .from("text_booking_offers")
    .select("id", { count: "exact", head: true })
    .eq("client_id", msg.client_id)
    .gte("created_at", since);

  const { data: recentRows } = await admin
    .from("messages")
    .select("body")
    .eq("client_id", msg.client_id)
    .order("created_at", { ascending: false })
    .limit(6);
  const recent = (recentRows || [])
    .map((r: { body?: string }) => String(r.body || "").replace(/[0-9]{7,}/g, "").slice(0, 180))
    .filter(Boolean);

  const pending = open
    ? { status: open.status, request: open.request || {}, options: open.options || [], expiresAt: open.expires_at, createdAt: open.created_at }
    : null;
  const priorTurn = await loadPriorTurn(admin, msg);
  const regexQuiet = earlyBookingQuiet({
    parse: parseRegex(text, now),
    now,
    openOffer: pending,
    priorTurn,
  });
  if (regexQuiet) {
    if (regexQuiet.supersede && open?.id && open.status === "open") {
      await admin.from("text_booking_offers").update({
        status: "superseded",
        resolved_at: now.toISOString(),
        outcome: regexQuiet.reason,
      }).eq("id", open.id).eq("status", "open");
    }
    return { handled: false, outcome: "" };
  }
  const parsed = await readIntent(text, now, pending && pending.status === "open" ? pending : null, recent);
  const parse = { ...parsed, text };

  if (gate.mode === "watch") {
    await admin.from("text_booking_offers").insert({
      client_id: msg.client_id,
      message_id: messageId,
      channel: cameBySms(msg) ? "sms" : "app",
      status: "refused",
      request: { phase: "watch", parse },
      options: [],
      outcome: "watch",
      resolved_at: now.toISOString(),
    });
    console.log(`text booking watch ${messageId} ${parse.intent}`);
    return { handled: false, outcome: "" };
  }

  const [{ data: trainerRows }, { data: bookingRows }, { data: blockedRows }, { data: waitRows }, { data: settingsRow }, { data: client }, { data: plans }, { data: coachNames }, businessId] = await Promise.all([
    admin.from("trainers").select("profile_id, coach_name, availability, unavailability"),
    admin.from("bookings").select("id, client_id, trainer_id, date, slot_min, session_type, discipline, attendance_status, cancelled_at").gte("date", today).lte("date", until).is("cancelled_at", null),
    admin.from("blocked_time").select("trainer_id, date, start_min, end_min, full_day").gte("date", today).lte("date", until),
    admin.from("waitlist").select("client_id, trainer_id, date, slot, status").gte("date", today).lte("date", until).in("status", ["waiting", "offered"]),
    admin.from("platform_settings").select("data").eq("id", "global").maybeSingle(),
    admin.from("clients").select("membership_plan_id, membership_cancels_at, booking_restricted, plans").eq("profile_id", msg.client_id).maybeSingle(),
    admin.from("membership_plans").select("id, data"),
    admin.from("profiles").select("id, name").eq("role", "coach").is("deleted_at", null),
    businessSenderId(admin),
  ]);
  const nameById = new Map((coachNames || []).map((p: { id: string; name?: string | null }) => [p.id, String(p.name || "").trim()]));

  const scheduling = settingsRow?.data?.scheduling || {};
  const services = settingsRow?.data?.services || {};
  const catalog = {
    sessionTypes: Array.isArray(services.offeredSessionTypes) ? services.offeredSessionTypes : null,
    disciplines: Array.isArray(services.offeredDisciplines) ? services.offeredDisciplines : null,
  };
  const offered = buildOfferedSlots({
    trainers: (trainerRows || []).map((t: { profile_id: string; coach_name?: string; availability?: unknown; unavailability?: unknown }) => ({
      id: t.profile_id,
      coachName: t.coach_name || "your coach",
      names: [nameById.get(t.profile_id)].filter(Boolean),
      availability: t.availability,
      unavailability: t.unavailability,
    })),
    blocked: (blockedRows || []).map((b: { trainer_id: string; date: string; start_min?: number; end_min?: number; full_day?: boolean }) => ({
      trainerId: b.trainer_id,
      date: String(b.date).slice(0, 10),
      allDay: b.full_day === true,
      startMin: b.start_min,
      endMin: b.end_min,
    })),
    catalog,
    fromDate: today,
    days: 30,
  });
  const bookings = (bookingRows || []).map((b: { client_id: string; trainer_id: string; date: string; slot_min: number; session_type: string; discipline?: string; attendance_status?: string; cancelled_at?: string | null }) => ({
    clientId: b.client_id,
    trainerId: b.trainer_id,
    date: String(b.date).slice(0, 10),
    slot: b.slot_min,
    sessionType: b.session_type,
    discipline: b.discipline || "",
    attendanceStatus: b.attendance_status,
    cancelled: b.cancelled_at != null,
  }));
  const slots = annotateSlots({
    slots: offered,
    bookings,
    waitlist: (waitRows || []).map((w: { trainer_id: string; date: string; slot: number; status: string }) => ({
      trainerId: w.trainer_id,
      date: String(w.date).slice(0, 10),
      slot: w.slot,
      status: w.status,
    })),
    now,
    clientId: msg.client_id,
    caps: scheduling.sessionTypeCaps || {},
    semiPrivateCap: Number(scheduling.semiPrivateCap) || 4,
  });

  const planRows = new Map((plans || []).map((p: { id: string; data?: Record<string, unknown> }) => [p.id, p.data || {}]));
  const heldIds: string[] = [];
  const enrollments = Array.isArray(client?.plans) ? client.plans : [];
  const addHeld = (id: string | null | undefined) => {
    if (!id || heldIds.includes(id)) return;
    const data = planRows.get(id) as { kind?: string } | undefined;
    if (!data || data.kind === "program" || data.kind === "nutritionProgram") return;
    heldIds.push(id);
  };
  addHeld(client?.membership_plan_id);
  for (const e of enrollments) {
    if (e && e.status === "active") addHeld(e.planId || e.plan_id);
  }
  const held = [
    ...heldIds.filter((id) => (planRows.get(id) as { kind?: string } | undefined)?.kind === "membership"),
    ...heldIds.filter((id) => (planRows.get(id) as { kind?: string } | undefined)?.kind !== "membership"),
  ].map((id) => {
    const data = planRows.get(id) as { kind?: string; allowedTypes?: string[] };
    return { id, kind: data?.kind || "package", allowedTypes: data?.allowedTypes || [] };
  });

  const usedByPlanId: Record<string, number> = {};
  const allowanceByPlanId: Record<string, number | null> = {};
  for (const plan of held) {
    try {
      const { data: allowance } = await admin.rpc("client_plan_allowance", { p_client: msg.client_id, p_plan: plan.id });
      const { data: used } = await admin.rpc("sessions_toward_booking_limit", {
        p_client: msg.client_id,
        p_plan: plan.id,
        p_except: null,
      });
      allowanceByPlanId[plan.id] = allowance == null ? null : Number(allowance);
      usedByPlanId[plan.id] = Number(used || 0);
    } catch {
      allowanceByPlanId[plan.id] = null;
      usedByPlanId[plan.id] = 0;
    }
  }

  const decision = decideTextBooking({
    parse,
    now,
    slots,
    openOffer: pending,
    priorTurn,
    hourlyCount: count || 0,
    planCheck: (slot: { sessionType: string; date: string; duplicate?: boolean }) => choosePlan({
      plans: held,
      sessionType: slot.sessionType,
      date: slot.date,
      membershipCancelsAt: client?.membership_cancels_at ? String(client.membership_cancels_at).slice(0, 10) : null,
      restricted: client?.booking_restricted === true,
      duplicate: slot.duplicate === true,
      waiverOk: true,
      usedByPlanId,
      allowanceByPlanId,
    }),
  });

  if (decision.action === "ignore") {
    if (decision.supersede && open?.id && open.status === "open") {
      const patch: Record<string, unknown> = { status: "superseded", resolved_at: now.toISOString() };
      if (decision.reason) patch.outcome = decision.reason;
      await admin.from("text_booking_offers").update(patch).eq("id", open.id).eq("status", "open");
    }
    return { handled: false, outcome: "" };
  }

  const channel = cameBySms(msg) ? "sms" : "app";
  const recordOffer = async (row: Record<string, unknown>) => {
    if (open?.status === "open") {
      await admin.from("text_booking_offers").update({ status: "superseded", resolved_at: now.toISOString() }).eq("id", open.id).eq("status", "open");
    }
    await admin.from("text_booking_offers").insert({
      client_id: msg.client_id,
      message_id: messageId,
      channel,
      request: {},
      options: [],
      ...row,
    });
  };

  const staffPush = async () => {
    const otherId = smsRecipientId({
      sender,
      clientId: msg.client_id,
      trainerId: msg.trainer_id,
    });
    const recipient = otherId ? await loadParty(admin, otherId) : null;
    if (recipient && clientToStaff(sender, recipient)) {
      await pushStaffForClientMessage(admin, {
        messageId,
        staffId: recipient.id,
        clientId: msg.client_id,
        clientName: sender.displayName,
        body: text,
      });
    }
  };

  if (decision.action === "reply" || decision.action === "clarify" || decision.action === "decline") {
    if (decision.reply) await say(admin, msg, decision.reply, businessId);
    const status = decision.action === "decline" ? "declined" : decision.action === "clarify" ? "open" : "refused";
    await recordOffer({
      status,
      request: { phase: decision.phase || decision.reason, partial: decision.partial || parse },
      options: [],
      outcome: decision.reason || decision.action,
      resolved_at: status === "open" ? null : now.toISOString(),
      // Clarify rows used to be saved with no deadline, so a question could
      // stay open for days. The same deadline the decision computed is stored.
      expires_at: status === "open" ? (decision.expiresAt || null) : null,
    });
    await staffPush();
    return { handled: true, outcome: decision.reason || "replied" };
  }

  if (decision.action === "offer" || decision.action === "offer_waitlist") {
    if (decision.reply) await say(admin, msg, decision.reply, businessId);
    await recordOffer({
      status: "open",
      request: { phase: decision.phase || decision.reason, partial: parse },
      options: (decision.options || []).map(optionRow),
      expires_at: decision.expiresAt || null,
      outcome: decision.reason || "offer",
    });
    await staffPush();
    return { handled: true, outcome: decision.reason || "offer" };
  }

  if (decision.action === "forward" && decision.slot) {
    const when = formatWhen(decision.slot.date, decision.slot.slot);
    await say(admin, msg, decision.reply || reasonReply("cutoff", decision.slot), businessId);
    const { data: profile } = await admin.from("profiles").select("name").eq("id", msg.client_id).maybeSingle();
    const fullName = String(profile?.name || "").trim();
    if (msg.trainer_id !== decision.slot.trainerId) {
      if (!businessId) {
        console.warn("text booking forward not saved: no business sender");
      } else {
        const { error: forwardErr } = await admin.from("messages").insert(bookingReplyRow({
          clientId: msg.client_id,
          trainerId: decision.slot.trainerId,
          routedTo: "conversation",
          senderId: businessId,
          reply: coachForwardThread(fullName, when),
        }));
        if (forwardErr) console.warn(`text booking forward not saved: ${forwardErr.message}`);
      }
    }
    await notifyCoach(
      admin,
      decision.slot.trainerId,
      msg.client_id,
      "Booking request",
      coachForwardPush(fullName, when),
      `text-forward:${messageId}`,
      "text_forward",
    );
    await recordOffer({
      status: "forwarded",
      request: { phase: "forward", partial: parse },
      options: [optionRow(decision.slot)],
      outcome: "cutoff",
      resolved_at: now.toISOString(),
    });
    await staffPush();
    return { handled: true, outcome: "forwarded" };
  }

  if ((decision.action === "book" || decision.action === "join_waitlist") && decision.slot) {
    const slot = decision.slot;
    const { data: rpc, error: rpcErr } = await admin.rpc("book_by_text", {
      p_client: msg.client_id,
      p_trainer: slot.trainerId,
      p_date: slot.date,
      p_slot: slot.slot,
      p_session_type: slot.sessionType,
      p_discipline: slot.discipline || "",
      p_location_name: slot.location || null,
      p_action: decision.action === "join_waitlist" ? "waitlist" : "book",
    });
    if (rpcErr) {
      console.warn(`text booking rpc: ${rpcErr.message}`);
      return { handled: false, outcome: "" };
    }
    const result = (rpc || {}) as { status?: string; booking_id?: string; reason?: string; sessions_left?: number | null; coach_name?: string; location?: string };
    let reply = "";
    let status = "refused";
    if (result.status === "booked" && result.booking_id) {
      const when = formatWhen(slot.date, slot.slot);
      reply = bookedReply({
        when,
        coach: result.coach_name || slot.coachName,
        location: result.location || slot.location,
        sessionsLeft: result.sessions_left == null ? null : Number(result.sessions_left),
      });
      status = "accepted";
      const { data: profile } = await admin.from("profiles").select("name").eq("id", msg.client_id).maybeSingle();
      await notifyCoach(
        admin,
        slot.trainerId,
        msg.client_id,
        "New booking",
        coachBookingPush(String(profile?.name || ""), when),
        `booking:${result.booking_id}`,
        "booking",
      );
      try {
        await deliverBookingConfirmation(admin, [result.booking_id]);
      } catch (e) {
        console.warn(`text booking email: ${e instanceof Error ? e.message : String(e)}`);
      }
    } else if (result.status === "waitlisted") {
      reply = result.reason === "already" ? alreadyWaitlistedReply(slot) : waitlistJoinedReply(slot);
      status = "accepted";
    } else if (result.reason === "cutoff") {
      const when = formatWhen(slot.date, slot.slot);
      reply = reasonReply("cutoff", { coachName: result.coach_name || slot.coachName });
      status = "forwarded";
      const { data: profile } = await admin.from("profiles").select("name").eq("id", msg.client_id).maybeSingle();
      await notifyCoach(
        admin,
        slot.trainerId,
        msg.client_id,
        "Booking request",
        coachForwardPush(String(profile?.name || ""), when),
        `text-forward:${messageId}`,
        "text_forward",
      );
    } else {
      reply = reasonReply(result.reason || "not_offered", slot);
      status = result.status === "full" ? "refused" : "refused";
    }
    if (reply) await say(admin, msg, reply, businessId);
    await recordOffer({
      status,
      request: { phase: decision.action, partial: parse },
      options: [optionRow(slot)],
      booking_id: result.booking_id || null,
      outcome: result.status || decision.action,
      resolved_at: status === "open" ? null : now.toISOString(),
    });
    await staffPush();
    return { handled: true, outcome: result.status || "booked" };
  }

  return { handled: false, outcome: "" };
}
