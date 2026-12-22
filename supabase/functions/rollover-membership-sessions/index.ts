// Membership period rollover.
//
// Proposed. Not deployed until you deploy this function.
// A calendar-month job on the 1st would roll a Dec 21 membership before its
// paid period ends. This job rolls a membership only after a successful
// renewal has written the next billingPeriodStart, and only when rollover
// has not already been stamped for that period. The Stripe webhook does the
// same work on invoice.paid. Running either twice does not add sessions again.
//
// Failed, voided, and frozen renewals do not write a new period, so this
// job leaves those memberships alone.
import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { applyPeriodRollover, pacificCalendar } from "../_shared/membershipRollover.mjs";
import { resolveMembershipPeriod } from "../_shared/membershipBillingPeriod.mjs";
import { monthTouchedByFreeze } from "../_shared/membershipFreeze.mjs";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
};

const PAGE = 1000;

// deno-lint-ignore no-explicit-any
async function eachPage(build: () => any): Promise<any[]> {
  const rows: any[] = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build().range(from, from + PAGE - 1);
    if (error) throw new Error("Couldn't read the rows for rollover.");
    rows.push(...(data || []));
    if (!data || data.length < PAGE) break;
  }
  return rows;
}

function dayBefore(isoDay: string): string {
  const [y, m, d] = isoDay.split("-").map(Number);
  const prev = new Date(Date.UTC(y, m - 1, d - 1));
  return `${prev.getUTCFullYear()}-${String(prev.getUTCMonth() + 1).padStart(2, "0")}-${String(prev.getUTCDate()).padStart(2, "0")}`;
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS_HEADERS });

  try {
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const admin = createClient(url, serviceKey);

    const cron = req.headers.get("x-cron-secret");
    const { data: secretRow, error: secretErr } = await admin.rpc("cron_vault_secret");
    if (secretErr) console.error("cron vault read failed");
    const expected = typeof secretRow === "string" ? secretRow : "";
    const cronOk = expected.length > 0 && cron === expected;

    if (!cronOk) {
      const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
        global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
      });
      const { data: { user } } = await authed.auth.getUser();
      if (!user) throw new Error("Not signed in.");
      const { data: profile } = await admin.from("profiles").select("role").eq("id", user.id).maybeSingle();
      if (profile?.role !== "owner") throw new Error("Only the owner can run membership rollover.");
    }

    const pacific = pacificCalendar(new Date());
    const today = pacific.date;

    const planRows = await eachPage(() => admin.from("membership_plans").select("id, data"));
    // deno-lint-ignore no-explicit-any
    const planById = new Map<string, any>();
    for (const row of planRows) {
      if (!row?.id) continue;
      planById.set(String(row.id), { id: row.id, ...(row.data || {}) });
    }

    const clients = await eachPage(() =>
      admin.from("clients").select("profile_id, plans, membership_plan_id, session_count_override, session_count_override_month, membership_paused, membership_paused_at, membership_freeze_ends_at, billing_anchor_day")
    );
    const bookings = await eachPage(() =>
      admin.from("bookings")
        .select("client_id, plan_id, date, attendance_status, cancelled_at, is_physical_assessment")
        .in("attendance_status", ["checked-in", "no-show"])
        .is("cancelled_at", null)
    );

    const bookingsByClient = new Map<string, any[]>();
    for (const row of bookings) {
      if (!row?.client_id || row.is_physical_assessment) continue;
      const list = bookingsByClient.get(row.client_id) || [];
      list.push(row);
      bookingsByClient.set(row.client_id, list);
    }

    let updated = 0;
    for (const client of clients) {
      const plans = Array.isArray(client.plans) ? client.plans : [];
      if (plans.length === 0) continue;
      if (client.membership_paused === true) continue;
      const legacyValue = client.session_count_override == null ? null : Number(client.session_count_override);
      let changed = false;
      const next = plans.map((entry: any) => {
        if (!entry?.planId || entry.status !== "active") return entry;
        const plan = planById.get(entry.planId);
        if (!plan || plan.kind !== "membership") return entry;
        const start = entry.billingPeriodStart;
        const end = entry.billingPeriodEnd;
        if (!start || !end) return entry;
        // The paid period has to be the one covering today. A failed renewal
        // leaves the old end in the past, and this job does not open a new one.
        if (today < start || today >= end) return entry;
        if (entry.rolloverMonth === start) return entry;
        const closed = resolveMembershipPeriod({
          today: dayBefore(start),
          enrollment: { ...entry, billingPeriodStart: null, billingPeriodEnd: null },
          anchorDay: client.billing_anchor_day ?? null,
        });
        // Prefer the period that ended when this paid period started.
        const previous = {
          start: closed.end === start ? closed.start : dayBefore(start),
          end: start,
          openEnded: false,
          source: "fallback",
          key: closed.end === start ? closed.start : dayBefore(start),
        };
        if (closed.end === start) {
          previous.start = closed.start;
          previous.key = closed.start;
        }
        const legacy = legacyValue == null || client.membership_plan_id !== entry.planId
          ? null
          : { applies: true, value: legacyValue, month: client.session_count_override_month ?? null };
        const frozen = monthTouchedByFreeze(previous.start.slice(0, 7), entry, client)
          || monthTouchedByFreeze(dayBefore(start).slice(0, 7), entry, client);
        const rolled = applyPeriodRollover(
          plan,
          entry,
          bookingsByClient.get(client.profile_id) || [],
          { start, end, key: start, openEnded: false, source: "stripe" },
          legacy,
          frozen,
          client.billing_anchor_day ?? null,
          previous,
        );
        if (rolled.changed) changed = true;
        return rolled.enrollment;
      });
      if (!changed) continue;
      const { error } = await admin.from("clients").update({ plans: next }).eq("profile_id", client.profile_id);
      if (error) {
        console.error("rollover update failed", client.profile_id);
        throw new Error("Couldn't save rolled sessions.");
      }
      updated += 1;
    }

    return new Response(JSON.stringify({ ok: true, day: today, updated }), {
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  } catch (e) {
    const message = e instanceof Error ? e.message : "Couldn't roll sessions over.";
    console.error("rollover-membership-sessions failed:", message);
    return new Response(JSON.stringify({ error: message }), {
      status: 400,
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  }
});
