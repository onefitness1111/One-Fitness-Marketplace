import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  WHOOP_SCOPES,
  clearedWhoopDay,
  decodeTokenKey,
  decryptToken,
  encryptToken,
  evaluateOAuthState,
  generateOAuthState,
  mapWhoopCollections,
  mergePhoneDay,
  mergeWhoopDay,
  nextTokensAfterRefresh,
  planWhoopWrite,
  refreshAccessToken,
  signWhoopWebhook,
  verifyWhoopWebhook,
  whoopAuthorizeUrl,
  whoopRedirectUri,
  workoutsOverlap,
} from "./whoop.mjs";

const NOW = Date.parse("2026-12-14T16:00:00.000Z");

function stateRow(overrides = {}) {
  return {
    state: "Ab12Cd34",
    client_id: "client-1",
    provider: "whoop",
    expires_at: new Date(NOW + 60_000).toISOString(),
    used_at: null,
    ...overrides,
  };
}

test("authorize url asks for the read scopes and offline, not profile", () => {
  const url = new URL(whoopAuthorizeUrl({
    clientId: "cid",
    redirectUri: whoopRedirectUri("https://rivhgutksyddeckieknc.supabase.co"),
    state: "Ab12Cd34",
  }));
  assert.equal(url.origin + url.pathname, "https://api.prod.whoop.com/oauth/oauth2/auth");
  assert.equal(url.searchParams.get("response_type"), "code");
  assert.equal(url.searchParams.get("redirect_uri"), "https://rivhgutksyddeckieknc.supabase.co/functions/v1/wearable-callback");
  const scopes = url.searchParams.get("scope").split(" ");
  assert.deepEqual(scopes, WHOOP_SCOPES);
  assert.equal(scopes.includes("read:profile"), false);
  assert.equal(scopes.includes("offline"), true);
  assert.equal(url.searchParams.get("state"), "Ab12Cd34");
});

test("oauth state is eight letters and fails when used, expired, or mismatched", () => {
  const state = generateOAuthState(Uint8Array.from([1, 2, 3, 4, 5, 6, 7, 8]));
  assert.equal(state.length, 8);
  assert.match(state, /^[A-Za-z0-9]{8}$/);

  assert.equal(evaluateOAuthState(stateRow(), { nowMs: NOW }).ok, true);
  assert.equal(evaluateOAuthState(null, { nowMs: NOW }).reason, "missing");
  assert.equal(evaluateOAuthState(stateRow({ used_at: "2026-12-14T15:00:00.000Z" }), { nowMs: NOW }).reason, "used");
  assert.equal(evaluateOAuthState(stateRow({ expires_at: new Date(NOW - 1).toISOString() }), { nowMs: NOW }).reason, "expired");
  assert.equal(evaluateOAuthState(stateRow({ provider: "fitbit" }), { nowMs: NOW }).reason, "provider");
  assert.equal(evaluateOAuthState(stateRow({ state: "short" }), { nowMs: NOW }).reason, "state");
  assert.equal(evaluateOAuthState(stateRow({ client_id: "" }), { nowMs: NOW }).reason, "client");

  const once = stateRow();
  assert.equal(evaluateOAuthState(once, { nowMs: NOW }).ok, true);
  once.used_at = new Date(NOW).toISOString();
  assert.equal(evaluateOAuthState(once, { nowMs: NOW }).reason, "used");
});

test("webhook signature is hmac-sha256 of timestamp plus raw body", async () => {
  const secret = "test-client-secret";
  const timestamp = "1734182400000";
  const body = '{"user_id":456,"id":"550e8400-e29b-41d4-a716-446655440000","type":"sleep.updated","trace_id":"abc"}';
  const signature = await signWhoopWebhook(secret, timestamp, body);
  assert.equal(await verifyWhoopWebhook({ secret, timestamp, signature, rawBody: body }), true);
  assert.equal(await verifyWhoopWebhook({ secret, timestamp, signature, rawBody: body + " " }), false);
  assert.equal(await verifyWhoopWebhook({ secret, timestamp: "1734182400001", signature, rawBody: body }), false);
  assert.equal(await verifyWhoopWebhook({ secret: "other", timestamp, signature, rawBody: body }), false);
  assert.equal(await verifyWhoopWebhook({ secret, timestamp: "", signature, rawBody: body }), false);
  assert.equal(await verifyWhoopWebhook({ secret, timestamp, signature: "", rawBody: body }), false);

  const raw = new TextEncoder().encode(body);
  const fromBytes = await signWhoopWebhook(secret, timestamp, raw);
  assert.equal(fromBytes, signature);
});

test("token refresh stores the rotated refresh token and a second caller does not reuse the old one", async () => {
  let serverRefresh = "r1";
  let calls = 0;
  const seen = [];
  let releaseRefresh;
  const gate = new Promise((resolve) => {
    releaseRefresh = resolve;
  });
  const whoop = {
    async refresh(presented) {
      calls += 1;
      seen.push(presented);
      await gate;
      if (presented !== serverRefresh) return { error: "invalid_grant" };
      serverRefresh = "r2";
      return { access_token: "a2", refresh_token: "r2", expires_in: 3600 };
    },
  };

  let row = { accessToken: "a1", refreshToken: "r1", expiresAt: "2020-01-01T00:00:00.000Z" };
  let locked = false;
  const waiters = [];
  const store = {
    async read() {
      return { ...row };
    },
    async tryClaim() {
      if (locked) return { claimed: false };
      locked = true;
      return { claimed: true };
    },
    async waitForUnlock() {
      if (!locked) return { ...row };
      await new Promise((resolve) => waiters.push(resolve));
      return { ...row };
    },
    async save(next) {
      row = { ...row, ...next };
    },
    async release() {
      locked = false;
      const pending = waiters.splice(0);
      for (const resolve of pending) resolve();
    },
  };

  const first = refreshAccessToken({ store, whoop, nowMs: NOW });
  await new Promise((resolve) => setTimeout(resolve, 10));
  const second = refreshAccessToken({ store, whoop, nowMs: NOW });
  releaseRefresh();
  const [winner, follower] = await Promise.all([first, second]);

  assert.equal(calls, 1);
  assert.deepEqual(seen, ["r1"]);
  assert.equal(winner.refreshToken, "r2");
  assert.equal(winner.rotated, true);
  assert.equal(follower.refreshToken, "r2");
  assert.equal(follower.refreshed, false);
  assert.equal(row.refreshToken, "r2");

  assert.throws(() => nextTokensAfterRefresh({ refreshToken: "r1" }, { error: "invalid_grant" }, NOW), /refresh_failed/);
  const again = nextTokensAfterRefresh({ refreshToken: "r2" }, { access_token: "a3", refresh_token: "r3", expires_in: 3600 }, NOW);
  assert.equal(again.refreshToken, "r3");
  assert.equal(again.rotated, true);
  assert.notEqual(again.refreshToken, "r2");
});

test("aes-gcm round trip keeps the token out of the stored text", async () => {
  const key = decodeTokenKey("00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff");
  const packed = await encryptToken("refresh-token-r1", key);
  assert.equal(packed.startsWith("v1:"), true);
  assert.equal(packed.includes("refresh-token-r1"), false);
  assert.equal(await decryptToken(packed, key), "refresh-token-r1");
  const other = decodeTokenKey(btoa("0123456789abcdef0123456789abcdef"));
  await assert.rejects(() => decryptToken(packed, other));
});

test("whoop fills empty phone values and never overwrites them", () => {
  const onlyWhoop = mergeWhoopDay(null, {
    client_id: "client-1",
    day: "2026-12-14",
    steps: 9000,
    sleep_minutes: 420,
    hrv_ms: 48,
    resting_heart_rate: 52,
    recovery_pct: 71,
    strain: 10.5,
    sleep_performance_pct: 86,
  }, { replace: true });
  assert.equal(onlyWhoop.steps, 9000);
  assert.equal(onlyWhoop.sleep_minutes, 420);
  assert.equal(onlyWhoop.field_sources.steps, "whoop");
  assert.equal(onlyWhoop.field_sources.recovery_pct, "whoop");

  const phone = mergePhoneDay(onlyWhoop, {
    client_id: "client-1",
    day: "2026-12-14",
    steps: 11000,
    sleep_minutes: 400,
    hrv_ms: null,
    resting_heart_rate: null,
  }, "apple_health");
  assert.equal(phone.steps, 11000);
  assert.equal(phone.field_sources.steps, "apple_health");
  assert.equal(phone.sleep_minutes, 400);
  assert.equal(phone.hrv_ms, 48);
  assert.equal(phone.field_sources.hrv_ms, "whoop");
  assert.equal(phone.recovery_pct, 71);
  assert.equal(phone.strain, 10.5);
  assert.equal(phone.sleep_performance_pct, 86);

  const whoopAgain = mergeWhoopDay(phone, {
    client_id: "client-1",
    day: "2026-12-14",
    steps: 1000,
    sleep_minutes: 200,
    hrv_ms: 50,
    recovery_pct: 80,
    strain: 12,
    sleep_performance_pct: 90,
  }, { replace: true });
  assert.equal(whoopAgain.steps, 11000);
  assert.equal(whoopAgain.sleep_minutes, 400);
  assert.equal(whoopAgain.field_sources.sleep_minutes, "apple_health");
  assert.equal(whoopAgain.hrv_ms, 50);
  assert.equal(whoopAgain.field_sources.hrv_ms, "whoop");
  assert.equal(whoopAgain.recovery_pct, 80);

  const phoneHrv = mergePhoneDay(whoopAgain, {
    client_id: "client-1",
    day: "2026-12-14",
    steps: null,
    sleep_minutes: null,
    hrv_ms: 55,
  }, "health_connect");
  // A null from the phone clears a number the phone itself wrote.
  // It does not clear a WHOOP fill (recovery stays) and it does not
  // keep the old phone number.
  assert.equal(phoneHrv.steps, null);
  assert.equal(phoneHrv.field_sources.steps, undefined);
  assert.equal(phoneHrv.sleep_minutes, null);
  assert.equal(phoneHrv.hrv_ms, 55);
  assert.equal(phoneHrv.field_sources.hrv_ms, "health_connect");
  assert.equal(phoneHrv.recovery_pct, 80);
  assert.equal(phoneHrv.field_sources.recovery_pct, "whoop");

  const blocked = mergeWhoopDay(phoneHrv, {
    day: "2026-12-14",
    hrv_ms: 10,
    steps: 1,
    sleep_minutes: 1,
    recovery_pct: 90,
  }, { replace: true });
  assert.equal(blocked.hrv_ms, 55);
  assert.equal(blocked.field_sources.hrv_ms, "health_connect");
  assert.equal(blocked.steps, 1);
  assert.equal(blocked.field_sources.steps, "whoop");
  assert.equal(blocked.sleep_minutes, 1);
  assert.equal(blocked.recovery_pct, 90);
});

test("a full pull drops a deleted whoop workout but keeps an overlapping phone workout", () => {
  const mapped = mapWhoopCollections({
    cycles: {
      records: [{
        id: 10,
        user_id: 456,
        start: "2026-12-14T07:00:00.000Z",
        end: "2026-12-15T07:00:00.000Z",
        timezone_offset: "-08:00",
        score_state: "SCORED",
        score: { strain: 12.25, kilojoule: 4184, average_heart_rate: 72 },
        step_count: 8000,
      }],
    },
    sleeps: {
      records: [{
        id: "sleep-1",
        cycle_id: 10,
        user_id: 456,
        start: "2026-12-14T07:00:00.000Z",
        end: "2026-12-14T15:00:00.000Z",
        timezone_offset: "-08:00",
        nap: false,
        score_state: "SCORED",
        score: {
          stage_summary: {
            total_light_sleep_time_milli: 3 * 60 * 60 * 1000,
            total_slow_wave_sleep_time_milli: 60 * 60 * 1000,
            total_rem_sleep_time_milli: 60 * 60 * 1000,
          },
          sleep_performance_percentage: 86,
        },
      }],
    },
    recoveries: {
      records: [{
        cycle_id: 10,
        sleep_id: "sleep-1",
        user_id: 456,
        score_state: "SCORED",
        score: { recovery_score: 67, resting_heart_rate: 51, hrv_rmssd_milli: 44.2 },
      }],
    },
    workouts: {
      records: [
        {
          id: "overlap",
          user_id: 456,
          start: "2026-12-14T16:00:00.000Z",
          end: "2026-12-14T17:00:00.000Z",
          sport_name: "running",
          score_state: "SCORED",
          score: { kilojoule: 1000 },
        },
        {
          id: "solo",
          user_id: 456,
          start: "2026-12-13T18:00:00.000Z",
          end: "2026-12-13T18:30:00.000Z",
          sport_name: "weightlifting",
          score_state: "SCORED",
          score: { kilojoule: 800 },
        },
      ],
    },
    body: { weight_kilogram: 70 },
    nowIso: "2026-12-14T16:00:00.000Z",
  });

  const day = mapped.days.find((row) => row.day === "2026-12-14");
  assert.ok(day);
  assert.equal(day.strain, 12.25);
  assert.equal(day.steps, 8000);
  assert.equal(day.sleep_minutes, 300);
  assert.equal(day.sleep_performance_pct, 86);
  assert.equal(day.recovery_pct, 67);
  assert.equal(day.resting_heart_rate, 51);
  assert.equal(day.hrv_ms, 44.2);
  assert.equal(mapped.providerUserId, "456");
  assert.equal(mapped.workouts.some((workout) => workout.external_id === "whoop:overlap" && workout.activity === "Run"), true);

  const existingDays = [{
    client_id: "client-1",
    day: "2026-12-14",
    steps: 12000,
    sleep_minutes: 450,
    field_sources: { steps: "apple_health", sleep_minutes: "apple_health" },
  }];
  const phoneWorkout = {
    id: "phone-1",
    external_id: "apple-1",
    source: "apple_health",
    started_at: "2026-12-14T16:02:00.000Z",
    ended_at: "2026-12-14T16:50:00.000Z",
  };
  assert.equal(workoutsOverlap(mapped.workouts[0], phoneWorkout), true);

  const plan = planWhoopWrite({
    clientId: "client-1",
    existingDays,
    existingWorkouts: [
      phoneWorkout,
      {
        id: "old-whoop",
        external_id: "whoop:gone",
        source: "whoop",
        started_at: "2026-12-12T15:00:00.000Z",
        ended_at: "2026-12-12T15:20:00.000Z",
      },
    ],
    mapped,
    windowStartDay: "2026-11-14",
    windowStartIso: "2026-11-14T16:00:00.000Z",
  });

  const written = plan.days.find((row) => row.day === "2026-12-14");
  assert.equal(written.steps, 12000);
  assert.equal(written.field_sources.steps, "apple_health");
  assert.equal(written.sleep_minutes, 450);
  assert.equal(written.recovery_pct, 67);
  assert.equal(written.field_sources.recovery_pct, "whoop");
  assert.equal(written.hrv_ms, 44.2);
  assert.equal(written.field_sources.hrv_ms, "whoop");
  assert.equal(plan.workouts.some((workout) => workout.external_id === "whoop:overlap"), false);
  assert.equal(plan.workouts.some((workout) => workout.external_id === "whoop:solo"), true);
  assert.deepEqual(plan.deleteWorkoutIds, ["old-whoop"]);

  const cleared = clearedWhoopDay(written);
  assert.equal(cleared.steps, 12000);
  assert.equal(cleared.sleep_minutes, 450);
  assert.equal(cleared.recovery_pct, null);
  assert.equal(cleared.hrv_ms, null);
  assert.equal(cleared.strain, null);
  assert.equal(cleared.field_sources.steps, "apple_health");
  assert.equal(cleared.field_sources.hrv_ms, undefined);
});

test("migration locks the token tables and does not touch profile contact columns", () => {
  const sql = readFileSync(new URL("../../migrations/20261214120000_whoop_wearable_link.sql", import.meta.url), "utf8");
  const lower = sql.toLowerCase();
  assert.match(lower, /revoke all on table public\.wearable_links from public, anon, authenticated/);
  assert.match(lower, /revoke all on table public\.wearable_oauth_states from public, anon, authenticated/);
  assert.match(lower, /revoke maintain, truncate, references, trigger on table public\.wearable_links/);
  assert.match(lower, /enable row level security/);
  assert.equal(lower.includes("create policy"), false);
  assert.match(sql, /recovery_pct/);
  assert.match(sql, /sleep_performance_pct/);
  assert.match(sql, /field_sources/);
  assert.match(lower, /'whoop'/);
  assert.equal(lower.includes("primary_trainer_id"), false);
  assert.equal(lower.includes("profiles.email"), false);
  assert.equal(lower.includes("profiles.phone"), false);
  assert.match(lower, /not applied/);
});

test("function source reads whoop secrets from the environment", () => {
  const sync = readFileSync(new URL("./whoopSync.mjs", import.meta.url), "utf8");
  assert.match(sync, /Deno\.env\.get\("WHOOP_CLIENT_ID"\)/);
  assert.match(sync, /Deno\.env\.get\("WHOOP_CLIENT_SECRET"\)/);
  assert.match(sync, /Deno\.env\.get\("WEARABLE_TOKEN_KEY"\)/);
  assert.equal(/WHOOP_CLIENT_SECRET\s*=\s*["'][^"']+["']/.test(sync), false);
  const config = readFileSync(new URL("../../config.toml", import.meta.url), "utf8");
  assert.match(config, /\[functions\.whoop-webhook\][\s\S]*verify_jwt = false/);
  assert.match(config, /\[functions\.wearable-callback\][\s\S]*verify_jwt = false/);
  assert.match(config, /\[functions\.wearable-connect-start\][\s\S]*verify_jwt = true/);
  assert.match(config, /\[functions\.wearable-sync\][\s\S]*verify_jwt = true/);
});
