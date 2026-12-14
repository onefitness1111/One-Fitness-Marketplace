// WHOOP OAuth, sync, and disconnect. Tokens stay in this process.
// The service-role client is created without the caller's Authorization
// header so auth.uid() is null and the phone-merge trigger does not relabel
// a WHOOP write.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  REFRESH_LOCK_MS,
  REFRESH_SKEW_MS,
  STATE_TTL_MS,
  WHOOP_API_ORIGIN,
  WHOOP_REVOKE_PATH,
  WHOOP_SCOPES,
  WHOOP_TOKEN_URL,
  clearedWhoopDay,
  decodeTokenKey,
  decryptToken,
  encryptToken,
  evaluateOAuthState,
  generateOAuthState,
  mapWhoopCollections,
  nextTokensAfterRefresh,
  planWhoopWrite,
  whoopAuthorizeUrl,
  whoopCollectionUrl,
  whoopPages,
  whoopRedirectUri,
  windowStart,
} from "./whoop.mjs";

export function whoopEnv() {
  return {
    supabaseUrl: Deno.env.get("SUPABASE_URL") ?? "",
    clientId: Deno.env.get("WHOOP_CLIENT_ID") ?? "",
    clientSecret: Deno.env.get("WHOOP_CLIENT_SECRET") ?? "",
    tokenKey: Deno.env.get("WEARABLE_TOKEN_KEY") ?? "",
  };
}

export function missingWhoopSecret(env = whoopEnv()) {
  if (!env.clientId) return "WHOOP_CLIENT_ID";
  if (!env.clientSecret) return "WHOOP_CLIENT_SECRET";
  if (!env.tokenKey) return "WEARABLE_TOKEN_KEY";
  return null;
}

export function adminClient() {
  return createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "", {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

export async function requireClient(req) {
  const url = Deno.env.get("SUPABASE_URL") ?? "";
  const authed = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user }, error } = await authed.auth.getUser();
  if (error || !user) return { error: "Not signed in.", status: 401 };
  const admin = adminClient();
  const { data: profile } = await admin.from("profiles").select("role, deleted_at").eq("id", user.id).maybeSingle();
  if (!profile || profile.deleted_at || profile.role !== "client") {
    return { error: "Only a client can connect WHOOP.", status: 403 };
  }
  return { user, admin };
}

async function postToken(params, fetchImpl) {
  const res = await fetchImpl(WHOOP_TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
    body: new URLSearchParams(params),
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) return { error: json.error || `http_${res.status}` };
  return json;
}

async function readLink(admin, clientId) {
  const { data, error } = await admin
    .from("wearable_links")
    .select("*")
    .eq("client_id", clientId)
    .eq("provider", "whoop")
    .maybeSingle();
  if (error) throw error;
  return data;
}

export async function whoopStatus(admin, clientId) {
  const link = await readLink(admin, clientId);
  if (!link) return { connected: false, lastSyncedAt: null, status: "none", error: null };
  return {
    connected: link.status === "active",
    lastSyncedAt: link.last_sync_at ?? null,
    status: link.status,
    error: link.status === "error" ? "reconnect" : null,
  };
}

export async function startWhoopConnect(admin, clientId, env = whoopEnv()) {
  if (missingWhoopSecret(env)) {
    const error = new Error("not_configured");
    error.code = "not_configured";
    throw error;
  }
  await admin.from("wearable_oauth_states").delete().lt("expires_at", new Date().toISOString());
  let state = null;
  for (let attempt = 0; attempt < 5; attempt++) {
    const candidate = generateOAuthState();
    const { error } = await admin.from("wearable_oauth_states").insert({
      state: candidate,
      client_id: clientId,
      provider: "whoop",
      expires_at: new Date(Date.now() + STATE_TTL_MS).toISOString(),
    });
    if (!error) {
      state = candidate;
      break;
    }
  }
  if (!state) throw new Error("state");
  return {
    url: whoopAuthorizeUrl({
      clientId: env.clientId,
      redirectUri: whoopRedirectUri(env.supabaseUrl),
      state,
    }),
  };
}

export async function completeWhoopConnect(admin, { code, state, env = whoopEnv(), fetchImpl = fetch }) {
  const { data: row, error } = await admin.from("wearable_oauth_states").select("*").eq("state", state).maybeSingle();
  if (error) return { ok: false, reason: "state" };
  const verdict = evaluateOAuthState(row, { nowMs: Date.now() });
  if (!verdict.ok) return { ok: false, reason: "state" };
  const { data: consumed, error: consumeError } = await admin
    .from("wearable_oauth_states")
    .update({ used_at: new Date().toISOString() })
    .eq("state", state)
    .is("used_at", null)
    .select("client_id")
    .maybeSingle();
  if (consumeError || !consumed?.client_id) return { ok: false, reason: "state" };

  let key;
  try {
    key = decodeTokenKey(env.tokenKey);
  } catch {
    return { ok: false, reason: "config" };
  }
  const body = await postToken({
    grant_type: "authorization_code",
    code,
    redirect_uri: whoopRedirectUri(env.supabaseUrl),
    client_id: env.clientId,
    client_secret: env.clientSecret,
  }, fetchImpl);
  let tokens;
  try {
    tokens = nextTokensAfterRefresh({ refreshToken: "" }, body, Date.now());
  } catch {
    return { ok: false, reason: "token" };
  }
  const now = new Date().toISOString();
  const { error: linkError } = await admin.from("wearable_links").upsert({
    client_id: consumed.client_id,
    provider: "whoop",
    access_token: await encryptToken(tokens.accessToken, key),
    refresh_token: await encryptToken(tokens.refreshToken, key),
    expires_at: tokens.expiresAt,
    scopes: WHOOP_SCOPES.join(" "),
    status: "active",
    last_error: null,
    refresh_lock_until: null,
    updated_at: now,
  }, { onConflict: "client_id,provider" });
  if (linkError) return { ok: false, reason: "token" };

  const { data: conn } = await admin.from("health_connections").select("client_id").eq("client_id", consumed.client_id).maybeSingle();
  if (!conn) {
    await admin.from("health_connections").insert({
      client_id: consumed.client_id,
      source: "whoop",
      share_with_coach: false,
      updated_at: now,
    });
  }
  return { ok: true, clientId: consumed.client_id };
}

async function markReconnect(admin, clientId) {
  await admin.from("wearable_links").update({
    refresh_lock_until: null,
    status: "error",
    last_error: "reconnect",
    updated_at: new Date().toISOString(),
  }).eq("client_id", clientId).eq("provider", "whoop");
}

async function accessTokenFor(admin, link, env, fetchImpl) {
  const key = decodeTokenKey(env.tokenKey);
  const expires = Date.parse(link.expires_at ?? "");
  if (link.access_token && Number.isFinite(expires) && expires - Date.now() > REFRESH_SKEW_MS) {
    return decryptToken(link.access_token, key);
  }
  const { data: claimed, error: claimError } = await admin.rpc("wearable_claim_refresh_lock", {
    p_client: link.client_id,
    p_provider: "whoop",
    p_hold_seconds: Math.round(REFRESH_LOCK_MS / 1000),
  });
  if (claimError) throw claimError;
  if (claimed !== true) {
    for (let i = 0; i < 8; i++) {
      await new Promise((resolve) => setTimeout(resolve, 400));
      const { data: again } = await admin
        .from("wearable_links")
        .select("access_token, expires_at, refresh_lock_until")
        .eq("client_id", link.client_id)
        .eq("provider", "whoop")
        .maybeSingle();
      const againExpires = Date.parse(again?.expires_at ?? "");
      if (again?.access_token && Number.isFinite(againExpires) && againExpires - Date.now() > REFRESH_SKEW_MS) {
        return decryptToken(again.access_token, key);
      }
      const lockUntil = Date.parse(again?.refresh_lock_until ?? "");
      if (!Number.isFinite(lockUntil) || lockUntil < Date.now()) break;
    }
    throw new Error("refresh_locked");
  }
  try {
    const refresh = await decryptToken(link.refresh_token, key);
    const body = await postToken({
      grant_type: "refresh_token",
      refresh_token: refresh,
      client_id: env.clientId,
      client_secret: env.clientSecret,
      scope: WHOOP_SCOPES.join(" "),
    }, fetchImpl);
    const next = nextTokensAfterRefresh({ refreshToken: refresh }, body, Date.now());
    const { error } = await admin.from("wearable_links").update({
      access_token: await encryptToken(next.accessToken, key),
      refresh_token: await encryptToken(next.refreshToken, key),
      expires_at: next.expiresAt,
      refresh_lock_until: null,
      status: "active",
      last_error: null,
      updated_at: new Date().toISOString(),
    }).eq("client_id", link.client_id).eq("provider", "whoop");
    if (error) throw error;
    return next.accessToken;
  } catch (error) {
    await markReconnect(admin, link.client_id);
    throw error;
  }
}

async function authedGet(url, access, fetchImpl, { allowMissing = false } = {}) {
  const res = await fetchImpl(url, {
    headers: { Authorization: `Bearer ${access}`, Accept: "application/json" },
  });
  if (res.status === 401) {
    const error = new Error("unauthorized");
    error.code = "unauthorized";
    throw error;
  }
  // A missing body measurement is an empty reading. A missing collection is not:
  // treating that as "no records" would clear WHOOP values already stored.
  if (res.status === 404 && allowMissing) return null;
  if (!res.ok) throw new Error(`whoop_${res.status}`);
  return res.json();
}

async function ensureConnection(admin, clientId, syncedAt) {
  const { data: conn } = await admin.from("health_connections").select("client_id").eq("client_id", clientId).maybeSingle();
  if (!conn) {
    await admin.from("health_connections").insert({
      client_id: clientId,
      source: "whoop",
      share_with_coach: false,
      last_synced_at: syncedAt,
      updated_at: syncedAt,
    });
    return;
  }
  await admin.from("health_connections").update({
    last_synced_at: syncedAt,
    updated_at: syncedAt,
  }).eq("client_id", clientId);
}

export async function executeWhoopSync(admin, clientId, env = whoopEnv(), fetchImpl = fetch) {
  const link = await readLink(admin, clientId);
  if (!link || link.status !== "active") return { ok: false, reason: "not_connected" };
  if (missingWhoopSecret(env)) return { ok: false, reason: "config" };

  let access;
  try {
    access = await accessTokenFor(admin, link, env, fetchImpl);
  } catch (error) {
    console.error("whoop refresh failed", error?.code || error?.message || "refresh_failed");
    return { ok: false, reason: "reconnect" };
  }

  const bounds = windowStart(Date.now());
  try {
    const load = (path) => whoopPages((token) => authedGet(
      whoopCollectionUrl(path, { start: bounds.iso, nextToken: token }),
      access,
      fetchImpl,
    ));
    const [cycles, recoveries, sleeps, workouts, body] = await Promise.all([
      load("/developer/v2/cycle"),
      load("/developer/v2/recovery"),
      load("/developer/v2/activity/sleep"),
      load("/developer/v2/activity/workout"),
      authedGet(`${WHOOP_API_ORIGIN}/developer/v2/user/measurement/body`, access, fetchImpl, { allowMissing: true }),
    ]);
    const mapped = mapWhoopCollections({
      cycles: { records: cycles },
      recoveries: { records: recoveries },
      sleeps: { records: sleeps },
      workouts: { records: workouts },
      body,
      nowIso: new Date().toISOString(),
    });
    const { data: existingDays, error: dayError } = await admin
      .from("health_daily_stats")
      .select("*")
      .eq("client_id", clientId)
      .gte("day", bounds.day);
    if (dayError) throw dayError;
    const { data: existingWorkouts, error: workoutError } = await admin
      .from("health_workouts")
      .select("id, external_id, source, started_at, ended_at")
      .eq("client_id", clientId)
      .gte("started_at", bounds.iso);
    if (workoutError) throw workoutError;

    const plan = planWhoopWrite({
      clientId,
      existingDays: existingDays ?? [],
      existingWorkouts: existingWorkouts ?? [],
      mapped,
      windowStartDay: bounds.day,
      windowStartIso: bounds.iso,
    });
    const now = new Date().toISOString();
    if (plan.days.length > 0) {
      const { error } = await admin.from("health_daily_stats").upsert(
        plan.days.map((day) => ({ ...day, updated_at: now })),
        { onConflict: "client_id,day" },
      );
      if (error) throw error;
    }
    if (plan.workouts.length > 0) {
      const { error } = await admin.from("health_workouts").upsert(
        plan.workouts.map((workout) => ({ ...workout, updated_at: now })),
        { onConflict: "client_id,external_id" },
      );
      if (error) throw error;
    }
    if (plan.deleteWorkoutIds.length > 0) {
      const { error } = await admin.from("health_workouts").delete().in("id", plan.deleteWorkoutIds);
      if (error) throw error;
    }
    if (plan.providerUserId) {
      const { error } = await admin.from("wearable_links").update({
        provider_user_id: plan.providerUserId,
        updated_at: now,
      }).eq("client_id", clientId).eq("provider", "whoop");
      if (error?.code === "23505") return { ok: false, reason: "already_linked" };
      if (error) throw error;
    }
    await admin.from("wearable_links").update({
      last_sync_at: now,
      status: "active",
      last_error: null,
      updated_at: now,
    }).eq("client_id", clientId).eq("provider", "whoop");
    await ensureConnection(admin, clientId, now);
    return { ok: true, lastSyncedAt: now };
  } catch (error) {
    if (error?.code === "unauthorized") {
      await markReconnect(admin, clientId);
      return { ok: false, reason: "reconnect" };
    }
    console.error("whoop sync failed", error?.message || "sync_failed");
    return { ok: false, reason: "sync" };
  }
}

export async function clientIdForWhoopUser(admin, providerUserId) {
  if (providerUserId == null || providerUserId === "") return null;
  const { data, error } = await admin
    .from("wearable_links")
    .select("client_id, status")
    .eq("provider", "whoop")
    .eq("provider_user_id", String(providerUserId))
    .maybeSingle();
  if (error || !data || data.status !== "active") return null;
  return data.client_id;
}

export async function disconnectWhoop(admin, clientId, env = whoopEnv(), fetchImpl = fetch) {
  const link = await readLink(admin, clientId);
  if (link?.access_token && env.tokenKey) {
    try {
      const access = await decryptToken(link.access_token, decodeTokenKey(env.tokenKey));
      await fetchImpl(`${WHOOP_API_ORIGIN}${WHOOP_REVOKE_PATH}`, {
        method: "DELETE",
        headers: { Authorization: `Bearer ${access}` },
      });
    } catch {
      // The local row still goes. A dead token cannot be revoked.
    }
  }
  const { data: days } = await admin.from("health_daily_stats").select("*").eq("client_id", clientId);
  const now = new Date().toISOString();
  const cleared = (days ?? []).map((day) => ({ ...clearedWhoopDay(day), updated_at: now }));
  if (cleared.length > 0) {
    await admin.from("health_daily_stats").upsert(cleared, { onConflict: "client_id,day" });
  }
  await admin.from("health_workouts").delete().eq("client_id", clientId).eq("source", "whoop");
  const { data: conn } = await admin.from("health_connections").select("source").eq("client_id", clientId).maybeSingle();
  if (conn?.source === "whoop") {
    await admin.from("health_connections").delete().eq("client_id", clientId);
  }
  await admin.from("wearable_links").delete().eq("client_id", clientId).eq("provider", "whoop");
  return { ok: true };
}

export async function syncActiveWhoopLinks(admin, env = whoopEnv(), fetchImpl = fetch) {
  const { data, error } = await admin
    .from("wearable_links")
    .select("client_id")
    .eq("provider", "whoop")
    .eq("status", "active");
  if (error) throw error;
  let synced = 0;
  let failed = 0;
  for (const row of data ?? []) {
    const result = await executeWhoopSync(admin, row.client_id, env, fetchImpl);
    if (result.ok) synced += 1;
    else failed += 1;
  }
  return { ok: true, synced, failed };
}
