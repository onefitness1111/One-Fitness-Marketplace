// WHOOP Developer Platform API v2. Pure helpers: no secrets, no database.
//
// Apple Health and Health Connect win any number both sides have. WHOOP
// fills an empty value and writes recovery, day strain, and sleep
// performance, which the phone does not provide. A later phone sync can
// replace a WHOOP fill. WHOOP never replaces a phone value.
//
// The same phone rules are enforced in SQL by
// health_daily_stats_apply_phone_merge(), so the app's existing upsert
// still works after the owner applies the migration.

export const WHOOP_AUTHORIZE_URL = "https://api.prod.whoop.com/oauth/oauth2/auth";
export const WHOOP_TOKEN_URL = "https://api.prod.whoop.com/oauth/oauth2/token";
export const WHOOP_API_ORIGIN = "https://api.prod.whoop.com";
export const WHOOP_REVOKE_PATH = "/developer/v2/user/access";

// read:profile is intentionally absent. Name and email stay at WHOOP.
export const WHOOP_SCOPES = [
  "read:recovery",
  "read:cycles",
  "read:workout",
  "read:sleep",
  "read:body_measurement",
  "offline",
];

export const STATE_LENGTH = 8;
export const STATE_TTL_MS = 10 * 60 * 1000;
export const SYNC_WINDOW_DAYS = 30;
export const REFRESH_LOCK_MS = 20_000;
export const REFRESH_SKEW_MS = 60_000;

export const SHARED_FIELDS = [
  "steps",
  "active_energy_kcal",
  "resting_heart_rate",
  "heart_rate",
  "sleep_minutes",
  "hrv_ms",
  "weight_lb",
  "body_fat_pct",
  "lean_mass_lb",
];

export const WHOOP_ONLY_FIELDS = ["recovery_pct", "strain", "sleep_performance_pct"];

const PHONE_SOURCES = new Set(["apple_health", "health_connect"]);
const STATE_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

export function whoopRedirectUri(supabaseUrl) {
  const base = String(supabaseUrl ?? "").replace(/\/$/, "");
  return `${base}/functions/v1/wearable-callback`;
}

export function whoopAuthorizeUrl({ clientId, redirectUri, state }) {
  if (WHOOP_SCOPES.includes("read:profile")) {
    throw new Error("read:profile is not requested");
  }
  const url = new URL(WHOOP_AUTHORIZE_URL);
  url.searchParams.set("client_id", clientId);
  url.searchParams.set("redirect_uri", redirectUri);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", WHOOP_SCOPES.join(" "));
  url.searchParams.set("state", state);
  return url.toString();
}

export function generateOAuthState(randomBytes) {
  const bytes = randomBytes ?? crypto.getRandomValues(new Uint8Array(STATE_LENGTH));
  let out = "";
  for (let i = 0; i < STATE_LENGTH; i++) {
    out += STATE_ALPHABET[bytes[i] % STATE_ALPHABET.length];
  }
  return out;
}

export function evaluateOAuthState(row, { nowMs, provider = "whoop" } = {}) {
  if (!row) return { ok: false, reason: "missing" };
  if (typeof row.state !== "string" || !/^[A-Za-z0-9]{8}$/.test(row.state)) {
    return { ok: false, reason: "state" };
  }
  if (row.provider !== provider) return { ok: false, reason: "provider" };
  if (row.used_at) return { ok: false, reason: "used" };
  if (!row.client_id) return { ok: false, reason: "client" };
  const expires = Date.parse(row.expires_at);
  if (!Number.isFinite(expires) || expires <= nowMs) return { ok: false, reason: "expired" };
  return { ok: true, clientId: row.client_id };
}

export function whoopAppRedirect({ result, reason }) {
  const url = new URL("onefitness://whoop");
  url.searchParams.set("result", result === "connected" ? "connected" : "error");
  if (reason) url.searchParams.set("reason", reason);
  return url.toString();
}

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

export function whoopReturnHtml({ result, reason }) {
  const target = whoopAppRedirect({ result, reason });
  const safe = escapeHtml(target);
  const headline = result === "connected" ? "WHOOP is connected." : "WHOOP did not connect.";
  return `<!doctype html><html><head><meta charset="utf-8"><title>ONE Fitness</title><meta http-equiv="refresh" content="0;url=${safe}"></head><body style="font-family:sans-serif;background:#000;color:#fff;padding:24px"><p>${headline}</p><p><a style="color:#d9d9d9" href="${safe}">Return to ONE Fitness</a></p></body></html>`;
}

export function nextTokensAfterRefresh(current, body, nowMs) {
  if (!body || body.error) {
    const error = new Error("refresh_failed");
    error.code = body?.error || "refresh_failed";
    throw error;
  }
  if (!body.access_token || !body.refresh_token) {
    const error = new Error("refresh_incomplete");
    error.code = "refresh_incomplete";
    throw error;
  }
  const expiresIn = Number(body.expires_in);
  const seconds = Number.isFinite(expiresIn) && expiresIn > 0 ? expiresIn : 3600;
  return {
    accessToken: String(body.access_token),
    refreshToken: String(body.refresh_token),
    expiresAt: new Date(nowMs + seconds * 1000).toISOString(),
    rotated: String(body.refresh_token) !== String(current?.refreshToken ?? ""),
  };
}

// One refresh at a time. WHOOP invalidates the refresh token it just accepted,
// so a second in-flight refresh has to use the token the first one stored.
export async function refreshAccessToken({ store, whoop, nowMs }) {
  const now = nowMs ?? Date.now();
  const snapshot = await store.read();
  const expires = Date.parse(snapshot.expiresAt ?? "");
  if (snapshot.accessToken && Number.isFinite(expires) && expires - now > REFRESH_SKEW_MS) {
    return { ...snapshot, refreshed: false };
  }
  const claim = await store.tryClaim(now);
  if (!claim.claimed) {
    const latest = await store.waitForUnlock();
    return { ...latest, refreshed: false };
  }
  try {
    const fresh = await store.read();
    const freshExpires = Date.parse(fresh.expiresAt ?? "");
    if (fresh.accessToken && Number.isFinite(freshExpires) && freshExpires - now > REFRESH_SKEW_MS) {
      return { ...fresh, refreshed: false };
    }
    const body = await whoop.refresh(fresh.refreshToken);
    const next = nextTokensAfterRefresh(fresh, body, now);
    const stored = {
      accessToken: next.accessToken,
      refreshToken: next.refreshToken,
      expiresAt: next.expiresAt,
    };
    await store.save(stored);
    return { ...stored, refreshed: true, rotated: next.rotated };
  } finally {
    await store.release();
  }
}

export function decodeTokenKey(secret) {
  const trimmed = String(secret ?? "").trim();
  if (/^[0-9a-fA-F]{64}$/.test(trimmed)) {
    const bytes = new Uint8Array(32);
    for (let i = 0; i < 32; i++) bytes[i] = Number.parseInt(trimmed.slice(i * 2, i * 2 + 2), 16);
    return bytes;
  }
  const raw = Uint8Array.from(atob(trimmed), (char) => char.charCodeAt(0));
  if (raw.length !== 32) {
    throw new Error("WEARABLE_TOKEN_KEY must be 32 bytes");
  }
  return raw;
}

function bytesToBase64(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}

function base64ToBytes(value) {
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

export async function encryptToken(plain, keyBytes) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["encrypt"]);
  const cipher = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv }, cryptoKey, new TextEncoder().encode(String(plain))),
  );
  const packed = new Uint8Array(iv.length + cipher.length);
  packed.set(iv, 0);
  packed.set(cipher, iv.length);
  return `v1:${bytesToBase64(packed)}`;
}

export async function decryptToken(packed, keyBytes) {
  const body = String(packed ?? "");
  if (!body.startsWith("v1:")) throw new Error("token_format");
  const bytes = base64ToBytes(body.slice(3));
  if (bytes.length < 13) throw new Error("token_format");
  const iv = bytes.slice(0, 12);
  const cipher = bytes.slice(12);
  const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["decrypt"]);
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, cryptoKey, cipher);
  return new TextDecoder().decode(plain);
}

async function hmacSha256Base64(secret, data) {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(String(secret)),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, data));
  return bytesToBase64(sig);
}

export async function signWhoopWebhook(secret, timestamp, rawBody) {
  const prefix = new TextEncoder().encode(String(timestamp));
  const body = rawBody instanceof Uint8Array ? rawBody : new TextEncoder().encode(String(rawBody ?? ""));
  const data = new Uint8Array(prefix.length + body.length);
  data.set(prefix, 0);
  data.set(body, prefix.length);
  return hmacSha256Base64(secret, data);
}

export function signaturesMatch(left, right) {
  if (typeof left !== "string" || typeof right !== "string" || left.length === 0 || left.length !== right.length) {
    return false;
  }
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

// Timestamp is prepended to the raw body. There is no separator.
// WHOOP retries for about an hour with the original timestamp, so a short
// freshness window would drop a legitimate retry. The signature check is the gate.
export async function verifyWhoopWebhook({ secret, timestamp, signature, rawBody }) {
  if (!secret || timestamp == null || timestamp === "" || !signature) return false;
  const expected = await signWhoopWebhook(secret, timestamp, rawBody);
  return signaturesMatch(expected, String(signature).trim());
}

function finiteNumber(value) {
  const number = typeof value === "number" ? value : typeof value === "string" ? Number(value) : NaN;
  return Number.isFinite(number) ? number : null;
}

function clamp(value, min, max) {
  const number = finiteNumber(value);
  if (number == null) return null;
  return Math.min(max, Math.max(min, number));
}

function roundTo(value, places) {
  const factor = 10 ** places;
  return Math.round(value * factor) / factor;
}

export function localDay(iso, offset) {
  const instant = Date.parse(iso);
  if (!Number.isFinite(instant)) return null;
  const match = /^([+-])(\d{2}):(\d{2})$/.exec(offset || "+00:00");
  let shift = 0;
  if (match) {
    const sign = match[1] === "-" ? -1 : 1;
    shift = sign * (Number(match[2]) * 60 + Number(match[3])) * 60_000;
  }
  return new Date(instant + shift).toISOString().slice(0, 10);
}

export function sleepDay(endIso, offset) {
  const day = localDay(endIso, offset);
  if (!day) return null;
  const instant = Date.parse(endIso);
  const match = /^([+-])(\d{2}):(\d{2})$/.exec(offset || "+00:00");
  let shift = 0;
  if (match) {
    const sign = match[1] === "-" ? -1 : 1;
    shift = sign * (Number(match[2]) * 60 + Number(match[3])) * 60_000;
  }
  const local = new Date(instant + shift);
  const hours = local.getUTCHours();
  const minutes = local.getUTCMinutes();
  const seconds = local.getUTCSeconds();
  if (hours === 0 && minutes === 0 && seconds === 0) {
    const previous = new Date(`${day}T00:00:00Z`);
    previous.setUTCDate(previous.getUTCDate() - 1);
    return previous.toISOString().slice(0, 10);
  }
  return day;
}

function kcalFromKilojoule(value) {
  const number = finiteNumber(value);
  if (number == null || number < 0) return null;
  return roundTo(number / 4.184, 1);
}

function poundsFromKg(value) {
  const number = finiteNumber(value);
  if (number == null || number <= 0) return null;
  return roundTo(number * 2.2046226218, 2);
}

const SPORT_LABELS = {
  running: "Run",
  cycling: "Ride",
  weightlifting: "Strength",
  functional_fitness: "Strength",
  powerlifting: "Strength",
  yoga: "Yoga",
  swimming: "Swim",
  hiking: "Hike",
  rowing: "Row",
  walking: "Walk",
  hiit: "HIIT",
  pilates: "Pilates",
};

export function sportLabel(name) {
  const key = String(name ?? "").trim().toLowerCase().replaceAll(" ", "_").replaceAll("-", "_");
  if (!key || key === "other" || key === "activity") return "Workout";
  if (SPORT_LABELS[key]) return SPORT_LABELS[key];
  return key.split("_").filter(Boolean).map((part) => part.charAt(0).toUpperCase() + part.slice(1)).join(" ");
}

function recordsOf(payload) {
  if (Array.isArray(payload)) return payload;
  if (Array.isArray(payload?.records)) return payload.records;
  return [];
}

function dayBucket(days, key) {
  if (!key) return null;
  if (!days.has(key)) days.set(key, { day: key });
  return days.get(key);
}

function sleepMinutesOf(sleep) {
  const stages = sleep?.score?.stage_summary;
  if (!stages) return null;
  const light = finiteNumber(stages.total_light_sleep_time_milli) ?? 0;
  const deep = finiteNumber(stages.total_slow_wave_sleep_time_milli) ?? 0;
  const rem = finiteNumber(stages.total_rem_sleep_time_milli) ?? 0;
  const total = light + deep + rem;
  if (total <= 0) return null;
  return Math.round(total / 60_000);
}

// Strain, recovery, and sleep land on the morning the main sleep ended,
// which is the same day the phone attributes sleep to. A cycle's own start
// is often the night before, so it is not the day key when the sleep is known.
export function mapWhoopCollections({ cycles, recoveries, sleeps, workouts, body, nowIso }) {
  const cycleRows = recordsOf(cycles);
  const sleepRows = recordsOf(sleeps);
  const recoveryRows = recordsOf(recoveries);
  const workoutRows = recordsOf(workouts);
  const sleepsByCycle = new Map();
  const sleepsById = new Map();
  let providerUserId = null;

  const noteUser = (row) => {
    if (row?.user_id != null && providerUserId == null) providerUserId = String(row.user_id);
  };

  for (const sleep of sleepRows) {
    noteUser(sleep);
    if (sleep?.id != null) sleepsById.set(String(sleep.id), sleep);
    if (sleep?.cycle_id == null || sleep.nap === true) continue;
    const previous = sleepsByCycle.get(sleep.cycle_id);
    const minutes = sleepMinutesOf(sleep) ?? 0;
    const previousMinutes = previous ? (sleepMinutesOf(previous) ?? 0) : -1;
    if (!previous || minutes >= previousMinutes) sleepsByCycle.set(sleep.cycle_id, sleep);
  }

  const days = new Map();
  const cycleDay = new Map();

  for (const cycle of cycleRows) {
    noteUser(cycle);
    const sleep = sleepsByCycle.get(cycle.id);
    const key = sleep
      ? sleepDay(sleep.end, sleep.timezone_offset)
      : localDay(cycle.end || cycle.start, cycle.timezone_offset);
    cycleDay.set(cycle.id, key);
    const row = dayBucket(days, key);
    if (!row) continue;
    const steps = finiteNumber(cycle.step_count);
    if (steps != null && steps >= 0) row.steps = Math.round(steps);
    if (cycle.score_state === "SCORED" && cycle.score) {
      const strain = clamp(cycle.score.strain, 0, 21);
      if (strain != null) row.strain = roundTo(strain, 3);
      const kcal = kcalFromKilojoule(cycle.score.kilojoule);
      if (kcal != null) row.active_energy_kcal = kcal;
      const hr = finiteNumber(cycle.score.average_heart_rate);
      if (hr != null && hr > 0) row.heart_rate = Math.round(hr);
    }
  }

  for (const sleep of sleepRows) {
    if (sleep.nap === true || sleep.score_state !== "SCORED") continue;
    const key = cycleDay.get(sleep.cycle_id) ?? sleepDay(sleep.end, sleep.timezone_offset);
    const row = dayBucket(days, key);
    if (!row) continue;
    const minutes = sleepMinutesOf(sleep);
    if (minutes != null) row.sleep_minutes = minutes;
    const performance = clamp(sleep.score?.sleep_performance_percentage, 0, 100);
    if (performance != null) row.sleep_performance_pct = roundTo(performance, 1);
  }

  for (const recovery of recoveryRows) {
    noteUser(recovery);
    if (recovery.score_state !== "SCORED" || !recovery.score) continue;
    const sleep = recovery.sleep_id != null ? sleepsById.get(String(recovery.sleep_id)) : null;
    const key = (sleep && sleepDay(sleep.end, sleep.timezone_offset)) || cycleDay.get(recovery.cycle_id);
    const row = dayBucket(days, key);
    if (!row) continue;
    const score = clamp(recovery.score.recovery_score, 0, 100);
    if (score != null) row.recovery_pct = roundTo(score, 1);
    const resting = finiteNumber(recovery.score.resting_heart_rate);
    if (resting != null && resting > 0) row.resting_heart_rate = Math.round(resting);
    const hrv = finiteNumber(recovery.score.hrv_rmssd_milli);
    if (hrv != null && hrv > 0) row.hrv_ms = roundTo(hrv, 2);
  }

  const weight = poundsFromKg(body?.weight_kilogram);
  if (weight != null) {
    const keys = [...days.keys()].sort();
    const key = keys.length > 0 ? keys[keys.length - 1] : (nowIso ? localDay(nowIso, "+00:00") : null);
    const row = dayBucket(days, key);
    if (row) row.weight_lb = weight;
  }

  const mappedWorkouts = [];
  for (const workout of workoutRows) {
    noteUser(workout);
    if (workout?.id == null || !workout.start) continue;
    const start = Date.parse(workout.start);
    const end = Date.parse(workout.end || workout.start);
    if (!Number.isFinite(start)) continue;
    const duration = Number.isFinite(end) ? Math.max(0, Math.round((end - start) / 60_000)) : 0;
    const energy = workout.score_state === "SCORED" ? kcalFromKilojoule(workout.score?.kilojoule) : null;
    mappedWorkouts.push({
      external_id: `whoop:${workout.id}`,
      started_at: new Date(start).toISOString(),
      ended_at: Number.isFinite(end) ? new Date(end).toISOString() : new Date(start).toISOString(),
      duration_min: duration,
      activity: sportLabel(workout.sport_name),
      energy_kcal: energy,
      source: "whoop",
    });
  }

  return {
    days: [...days.values()],
    workouts: mappedWorkouts,
    providerUserId,
  };
}

function copySources(existing) {
  const raw = existing?.field_sources;
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return {};
  return { ...raw };
}

function phoneOwns(sources, field, existing) {
  return PHONE_SOURCES.has(sources[field]) && existing?.[field] != null;
}

// WHOOP write. A phone-owned number is left alone. An empty phone value can
// be filled. WHOOP-only metrics are always written when WHOOP has them.
export function mergeWhoopDay(existing, incoming, { replace = false } = {}) {
  const sources = copySources(existing);
  const row = {
    client_id: incoming?.client_id ?? existing?.client_id ?? null,
    day: incoming?.day ?? existing?.day ?? null,
  };
  for (const field of SHARED_FIELDS) {
    if (phoneOwns(sources, field, existing)) {
      row[field] = existing[field];
      continue;
    }
    if (incoming?.[field] != null) {
      row[field] = incoming[field];
      sources[field] = "whoop";
      continue;
    }
    if (replace && sources[field] === "whoop") {
      row[field] = null;
      delete sources[field];
      continue;
    }
    row[field] = existing?.[field] ?? null;
  }
  for (const field of WHOOP_ONLY_FIELDS) {
    if (incoming?.[field] != null) {
      row[field] = incoming[field];
      sources[field] = "whoop";
      continue;
    }
    if (replace) {
      row[field] = null;
      delete sources[field];
      continue;
    }
    row[field] = existing?.[field] ?? null;
  }
  row.field_sources = sources;
  return row;
}

// Phone write. A provided number replaces whatever was there, including a
// WHOOP fill. A null does not clear a WHOOP fill. WHOOP-only columns stay.
export function mergePhoneDay(existing, incoming, phoneSource) {
  const source = PHONE_SOURCES.has(phoneSource) ? phoneSource : "apple_health";
  const sources = copySources(existing);
  const row = {
    client_id: incoming?.client_id ?? existing?.client_id ?? null,
    day: incoming?.day ?? existing?.day ?? null,
  };
  for (const field of SHARED_FIELDS) {
    if (incoming?.[field] != null) {
      row[field] = incoming[field];
      sources[field] = source;
      continue;
    }
    if (sources[field] === "whoop" && existing?.[field] != null) {
      row[field] = existing[field];
      continue;
    }
    row[field] = null;
    delete sources[field];
  }
  for (const field of WHOOP_ONLY_FIELDS) {
    row[field] = existing?.[field] ?? null;
    if (row[field] == null) delete sources[field];
  }
  row.field_sources = sources;
  return row;
}

export function clearedWhoopDay(existing) {
  const sources = copySources(existing);
  const row = {
    client_id: existing?.client_id ?? null,
    day: existing?.day ?? null,
  };
  for (const field of SHARED_FIELDS) {
    if (sources[field] === "whoop") {
      row[field] = null;
      delete sources[field];
    } else {
      row[field] = existing?.[field] ?? null;
    }
  }
  for (const field of WHOOP_ONLY_FIELDS) {
    row[field] = null;
    delete sources[field];
  }
  row.field_sources = sources;
  return row;
}

export function workoutsOverlap(left, right, slackMs = 10 * 60 * 1000) {
  const a0 = Date.parse(left?.started_at);
  const b0 = Date.parse(right?.started_at);
  if (!Number.isFinite(a0) || !Number.isFinite(b0)) return false;
  const a1 = Date.parse(left?.ended_at || left?.started_at);
  const b1 = Date.parse(right?.ended_at || right?.started_at);
  if (Math.abs(a0 - b0) <= slackMs) return true;
  const aEnd = Number.isFinite(a1) ? a1 : a0;
  const bEnd = Number.isFinite(b1) ? b1 : b0;
  return a0 <= bEnd && b0 <= aEnd;
}

export function planWhoopWrite({ clientId, existingDays, existingWorkouts, mapped, windowStartDay, windowStartIso }) {
  const incoming = new Map((mapped?.days ?? []).map((day) => [day.day, day]));
  const writes = [];
  const seen = new Set();
  for (const row of existingDays ?? []) {
    if (!row?.day || (windowStartDay && row.day < windowStartDay)) continue;
    seen.add(row.day);
    const inc = incoming.get(row.day);
    writes.push(mergeWhoopDay(
      row,
      { ...(inc ?? {}), client_id: clientId, day: row.day },
      { replace: true },
    ));
  }
  for (const [day, inc] of incoming) {
    if (seen.has(day)) continue;
    if (windowStartDay && day < windowStartDay) continue;
    writes.push(mergeWhoopDay(null, { ...inc, client_id: clientId, day }, { replace: true }));
  }

  const phoneWorkouts = (existingWorkouts ?? []).filter((workout) => PHONE_SOURCES.has(workout.source));
  const kept = [];
  for (const workout of mapped?.workouts ?? []) {
    if (phoneWorkouts.some((phone) => workoutsOverlap(workout, phone))) continue;
    kept.push({ ...workout, client_id: clientId, source: "whoop" });
  }
  const keptIds = new Set(kept.map((workout) => workout.external_id));
  const deleteWorkoutIds = [];
  for (const workout of existingWorkouts ?? []) {
    if (workout.source !== "whoop" || workout.id == null) continue;
    const started = Date.parse(workout.started_at);
    const inWindow = !windowStartIso || (Number.isFinite(started) && new Date(started).toISOString() >= windowStartIso);
    const overlapsPhone = phoneWorkouts.some((phone) => workoutsOverlap(workout, phone));
    if (overlapsPhone || (inWindow && !keptIds.has(workout.external_id))) {
      deleteWorkoutIds.push(workout.id);
    }
  }
  return {
    days: writes,
    workouts: kept,
    deleteWorkoutIds,
    providerUserId: mapped?.providerUserId ?? null,
  };
}

export function windowStart(nowMs, days = SYNC_WINDOW_DAYS) {
  const start = new Date(nowMs - days * 24 * 60 * 60 * 1000);
  return {
    iso: start.toISOString(),
    day: start.toISOString().slice(0, 10),
  };
}

export async function whoopPages(fetchPage) {
  const records = [];
  let token = null;
  for (let page = 0; page < 10; page++) {
    const body = await fetchPage(token);
    records.push(...recordsOf(body));
    token = body?.next_token || null;
    if (!token) break;
  }
  return records;
}

export function whoopCollectionUrl(path, { start, nextToken, limit = 25 } = {}) {
  const url = new URL(`${WHOOP_API_ORIGIN}${path}`);
  url.searchParams.set("limit", String(limit));
  if (start) url.searchParams.set("start", start);
  if (nextToken) url.searchParams.set("nextToken", nextToken);
  return url.toString();
}
