import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

function read(name) {
  return readFileSync(new URL(name, import.meta.url), "utf8");
}

test("is_owner fails closed when nobody is signed in", () => {
  const sql = read("./20261225120000_fail_closed_auth_and_grants.sql");
  assert.match(sql, /auth\.uid\(\) is not null/);
  assert.match(sql, /coalesce\(public\.current_user_role\(\) = 'owner', false\)/);
  assert.match(sql, /create or replace function public\.is_staff\(\)/);
  assert.match(sql, /create or replace function public\.is_coach\(\)/);
});

test("the five named privileged functions fail closed and lose anon execute", () => {
  const sql = read("./20261225120000_fail_closed_auth_and_grants.sql");
  assert.match(sql, /archive_cancelled_booking/);
  assert.match(sql, /if auth\.uid\(\) is null and auth\.role\(\) is distinct from 'service_role'/);
  assert.match(sql, /if auth\.uid\(\) is null or not coalesce\(public\.is_owner\(\), false\)/);
  assert.match(sql, /revoke all on function public\.log_activity/);
  assert.match(sql, /revoke all on function public\.activity_subject/);
  assert.match(sql, /revoke all on function public\.sync_squad_badge_for/);
  assert.match(sql, /revoke all on function public\.join_challenge\(text\) from public, anon/);
});

test("callable SECURITY DEFINER helpers require a signed-in caller", () => {
  const sql = read("./20261225120000_fail_closed_auth_and_grants.sql");
  for (const name of [
    "append_workout_log",
    "close_recent_expired_session_runs",
    "coach_fee_notes_for",
    "end_live_logs",
    "end_open_live_days",
    "patch_client_intake",
    "patch_client_record",
    "start_live_day",
    "upsert_live_set",
  ]) {
    assert.match(sql, new RegExp(name));
  }
  assert.match(sql, /if auth\.uid\(\) is null/);
});

test("search_path is pinned on the 13 mutable functions", () => {
  const sql = read("./20261225120000_fail_closed_auth_and_grants.sql");
  for (const name of [
    "bookings_set_updated_at",
    "coach_name_key",
    "ensure_client_row",
    "phone_digits",
    "plan_visibility",
    "prevent_membership_self_grant",
    "prevent_waiver_signature_change",
    "stamp_email_template_edit",
    "stamp_plan_session_override",
    "sync_membership_plan_visibility",
    "trainers_coach_name_unique",
    "upsert_live_set",
    "validate_email_template",
  ]) {
    assert.match(sql, new RegExp(`alter function public\\.${name}`));
  }
  assert.match(sql, /set search_path = public, pg_temp/);
});

test("booking limits run on insert and update, with a trainer-date lock", () => {
  const sql = read("./20261225121000_booking_limits_and_assessment.sql");
  assert.match(sql, /before insert or update of date, slot_min, trainer_id, session_type, discipline, cancelled_at, client_id/);
  assert.match(sql, /hashtextextended\(new\.trainer_id::text \|\| new\.date::text, 0\)/);
  assert.doesNotMatch(sql, /new\.trainer_id::text \|\| new\.date::text \|\| new\.slot_min::text/);
  assert.match(sql, /This client already has a session that overlaps this time/);
  assert.match(sql, /b\.id <> new\.id/);
  assert.match(sql, /Book the free physical assessment before a regular session/);
  assert.match(sql, /A free physical assessment can be booked only once/);
});

test("open spots stay anonymized and include booked_count", () => {
  const sql = read("./20261225122000_booking_privacy_rpcs.sql");
  assert.match(sql, /booked_count integer/);
  assert.doesNotMatch(sql, /client_id/);
  assert.match(sql, /revoke all on function public\.booking_open_spots/);
});

test("privacy policies wait for the app update", () => {
  const sql = read("./20261225123000_tighten_booking_privacy_AFTER_APP_UPDATE.sql");
  assert.match(sql, /DO NOT APPLY until the app build/);
  assert.match(sql, /client_id = \(select auth\.uid\(\)\)/);
  assert.match(sql, /coupons_select_authenticated/);
  assert.match(sql, /challenges_insert_authenticated/);
});
