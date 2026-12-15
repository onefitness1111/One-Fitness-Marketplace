-- =====================================================================
-- Tighten table and function privileges.
-- Project: rivhgutksyddeckieknc (ONE Fitness Marketplace)
-- Drafted: 2026-12-14 (America/Los_Angeles) from a read-only audit.
-- This file is the migration. It is not applied to the live database
-- by the pull request that adds it.
--
-- Rollback: re-GRANT the privileges this file revokes. The audit's
-- before_grants_snapshot.json was not committed with this repository.
-- See the pull request for the plain-language rollback.
--
-- What this does NOT touch:
--   * Any row-level rule (policy).
--   * service_role, postgres, or supabase_auth_admin privileges.
--   * storage schema grants (managed by Supabase).
--
-- Changes from the 2026-12-14 draft, and why:
--   * No BEGIN/COMMIT. Supabase runs each migration file inside its own
--     transaction. An inner COMMIT would record the privilege changes
--     before the migration itself is marked applied.
--   * REVOKE EXECUTE is skipped when that exact function signature is
--     not in this database. Thirty-three of the audited functions were
--     created before these migration files and are not defined here.
--     On the live database the signature is present and the revoke runs.
--     On a replay that never created the function, the file continues.
--   * The supabase_admin default-privilege block also ignores a missing
--     role, not only "not allowed". A local Postgres has no such role.
--   * SELECT on profiles.email and profiles.phone is revoked from
--     public, anon, and authenticated. The audit already found those
--     columns not selectable. Repeating the revoke changes nothing when
--     that is still true, and it stops a leftover grant. This file
--     grants no profiles column.
--   * The self-unban guard from the audit's P1 note is installed at the
--     end. It also allows postgres and supabase_admin (the dashboard and
--     SQL editor). P2 (challenges) is not included.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. anon (not signed in): remove every table and sequence privilege,
--    then give back the one thing the app reads before sign-in.
--    (Today every anon write is blocked by row rules anyway, because they
--    all need a signed-in user, so this changes nothing that works now.)
-- ---------------------------------------------------------------------
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
-- Belt and braces: the table-level revoke also clears column grants, but
-- say it explicitly for profiles.
REVOKE ALL (accepted_terms_at, accepted_terms_version, ban_reason, banned_at, calendar_token, chat_intro_seen_at, created_at, deleted_at, device_calendar_sync, device_calendar_sync_updated_at, email, first_name, id, last_name, name, over_18_confirmed_at, phone, photo_url, push_opt_in, role, sms_consent_at, sms_consent_text, sms_opted_out, sms_undeliverable_at) ON public.profiles FROM anon;

-- Contact columns stay hidden from signed-in users as well. No-op when
-- 20261204200000_lock_private_profile_columns.sql has already run.
REVOKE SELECT (email, phone) ON TABLE public.profiles FROM PUBLIC, anon, authenticated;

-- Kept: the update-sheet check in main.dart runs before sign-in.
GRANT SELECT ON public.app_config TO anon;

-- ---------------------------------------------------------------------
-- 2. authenticated (signed in): TRUNCATE ignores row rules, and
--    REFERENCES / TRIGGER are never needed by app users.
-- ---------------------------------------------------------------------
REVOKE TRUNCATE, REFERENCES, TRIGGER ON ALL TABLES IN SCHEMA public FROM authenticated;

-- 2b. Write/read privileges that no row rule allows for signed-in users
--     and that the app never uses. (With RLS on and no matching rule these
--     already do nothing; removing them is defence in depth.)
REVOKE INSERT, UPDATE, DELETE ON public.activity_log FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, DELETE ON public.app_config FROM authenticated;  -- no row rule allows INSERT/DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE, SELECT ON public.attendance_emails FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE/SELECT for signed-in users; the app never touches this table directly
REVOKE DELETE ON public.beeps FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.cancelled_visits FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.client_billing_anchor_history FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.client_notices FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.client_records FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.coach_approval_code FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.coach_merit_badges FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE UPDATE, DELETE ON public.coach_pr_events FROM authenticated;  -- no row rule allows UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.conversations FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE DELETE ON public.custom_meals FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE, SELECT ON public.device_tokens FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE/SELECT for signed-in users; the app never touches this table directly
REVOKE INSERT, DELETE ON public.email_templates FROM authenticated;  -- no row rule allows INSERT/DELETE for signed-in users; the app never does this
REVOKE UPDATE ON public.equipment FROM authenticated;  -- no row rule allows UPDATE for signed-in users; the app never does this
REVOKE DELETE ON public.intake_form_templates FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.intake_submissions FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never touches this table directly
REVOKE INSERT, UPDATE, DELETE ON public.lead_sms FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE DELETE ON public.message_reactions FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.messages FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, DELETE ON public.orders FROM authenticated;  -- no row rule allows INSERT/DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.platform_settings FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE UPDATE, DELETE ON public.platform_settings_audit FROM authenticated;  -- no row rule allows UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, DELETE ON public.profiles FROM authenticated;  -- no row rule allows INSERT/DELETE for signed-in users; the app never does this
REVOKE DELETE ON public.reports FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.scheduled_notices FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE DELETE ON public.session_runs FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.single_session_credits FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.sms_log FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE INSERT, UPDATE, DELETE ON public.sms_outbox FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE INSERT, UPDATE, DELETE ON public.sms_reply_routes FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never touches this table directly
REVOKE DELETE ON public.staff_messages FROM authenticated;  -- no row rule allows DELETE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE, SELECT ON public.stripe_processed_events FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE/SELECT for signed-in users; the app never touches this table directly
REVOKE UPDATE ON public.waitlist FROM authenticated;  -- no row rule allows UPDATE for signed-in users; the app never does this
REVOKE INSERT, UPDATE, DELETE ON public.waiver_signatures FROM authenticated;  -- no row rule allows INSERT/UPDATE/DELETE for signed-in users; the app never does this

-- ---------------------------------------------------------------------
-- 3. Functions: stop "everyone" (PUBLIC) and anon from calling them.
--    * coach_code_status(text) keeps anon: the coach sign-up screen checks
--      the approval code before the account exists.
--    * Trigger functions also lose authenticated: Postgres only checks
--      EXECUTE when a trigger is created, never when it fires, so the
--      triggers keep working.
--    * Every other function keeps its explicit authenticated grant, so all
--      the app's RPCs and the row-rule helpers (is_owner, current_user_role,
--      can_read_client_file, ...) keep working. service_role keeps all.
--
--    Lines below whose function is created in this repository's migrations
--    are plain REVOKE statements. The others are applied by the block at
--    the end of this section, which skips a signature that is not installed.
-- ---------------------------------------------------------------------
REVOKE EXECUTE ON FUNCTION public.block_restricted_client_booking() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.block_unpaid_balance_booking() FROM authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.bookings_set_updated_at() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.business_display_name() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.clients_fill_balance_ledger_gap() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.clients_guard_billing() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.clients_guard_sms_invite() FROM anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.clients_record_sms_decline() FROM anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.enforce_client_session_allowance() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.enforce_points_redemption_bounds() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.enforce_profile_phone() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.guard_client_balance() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.guard_coach_gated_client_fields() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.guard_coach_plan_edits() FROM authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.mark_grace_booking() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.messages_auto_reply() FROM authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.messages_before_insert() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.messages_guard_sms_pending() FROM anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.messages_stamp_route() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.phone_digits(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.prevent_role_escalation() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.profiles_guard_private() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.profiles_record_sms_decline() FROM anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.protect_challenge_badges() FROM authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.release_single_session_credit() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.reset_grace_when_balance_clear() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.squad_chat_like_before_write() FROM authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.sync_membership_plan_visibility() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.sync_single_session_credit_attendance() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.trainers_coach_name_unique() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly
REVOKE EXECUTE ON FUNCTION public.trainers_guard_role_and_pay() FROM PUBLIC, anon, authenticated;  -- trigger function: never called directly

-- Audited functions that are not created by the migrations in this
-- repository (they already exist on the live database). Same revokes as
-- the draft. A missing signature is skipped instead of failing the file.
DO $missing_fns$
DECLARE
  rec record;
BEGIN
  FOR rec IN
    SELECT * FROM (VALUES
      ('public.activity_subject(uuid)', 'PUBLIC, anon, authenticated'),  -- only called inside other SECURITY DEFINER functions
      ('public.archive_cancelled_booking(uuid)', 'PUBLIC, anon'),
      ('public.block_booking_with_balance()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.contains_objectionable_text(text)', 'PUBLIC, anon, authenticated'),  -- only called inside other SECURITY DEFINER functions
      ('public.enforce_booking_limits()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.enforce_waiver_before_booking()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.ensure_client_row()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.guard_beep_update()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.join_challenge(text)', 'anon'),
      ('public.link_single_session_credit()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.log_activity(text,text,text,text,text,jsonb)', 'PUBLIC, anon, authenticated'),  -- only called inside other SECURITY DEFINER functions
      ('public.objectionable_words(text)', 'PUBLIC, anon, authenticated'),  -- only called inside other SECURITY DEFINER functions
      ('public.prevent_checkin_with_balance()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.prevent_client_ai_draft_self_approve()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.prevent_membership_self_grant()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.prevent_owner_only_client_field_edit()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.prevent_waiver_signature_change()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.profiles_text_filter()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.rename_package_category(text,text)', 'anon'),
      ('public.rls_auto_enable()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.stamp_email_template_edit()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.sync_one_fitness_badge()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.sync_squad_badge_for(uuid)', 'PUBLIC, anon, authenticated'),  -- only called inside other SECURITY DEFINER functions
      ('public.sync_squad_badges()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trainers_bio_filter()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_booking()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_catalogue()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_charge()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_client_access()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_order()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.trg_log_settings()', 'PUBLIC, anon, authenticated'),  -- trigger function: never called directly
      ('public.upsert_live_set(uuid,date,text,text,text,integer,text,numeric,timestamp with time zone)', 'PUBLIC, anon'),
      ('public.validate_email_template()', 'PUBLIC, anon, authenticated')  -- trigger function: never called directly
    ) AS t(sig, roles)
  LOOP
    IF to_regprocedure(rec.sig) IS NULL THEN
      RAISE NOTICE 'Skipped missing function %', rec.sig;
      CONTINUE;
    END IF;
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM %s', rec.sig, rec.roles);
  END LOOP;
END
$missing_fns$;

-- ---------------------------------------------------------------------
-- 4. Default privileges: new tables / sequences / functions created by
--    postgres (that is, by our migrations) stop handing anon access.
-- ---------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES    FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM authenticated;
-- Postgres' built-in default gives EXECUTE on every new function to
-- PUBLIC (which includes anon). This must be set without IN SCHEMA.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
-- Note: new tables still default to SELECT/INSERT/UPDATE/DELETE for
-- authenticated (row rules decide), and new functions still default to
-- EXECUTE for authenticated, so future features don't silently break.
-- Each future migration should still REVOKE what it doesn't need.

-- supabase_admin's defaults can only be changed by supabase_admin (the
-- postgres role is not a member on hosted Supabase). Try, but don't fail
-- the migration if not allowed or if that role does not exist. All current
-- public tables and all our functions are owned by postgres, so this only
-- matters for objects Supabase itself creates.
DO $do$
BEGIN
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM anon';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE TRUNCATE, REFERENCES, TRIGGER ON TABLES FROM authenticated';
EXCEPTION
  WHEN insufficient_privilege OR undefined_object THEN
    RAISE NOTICE 'Skipped supabase_admin default privileges (not permitted for this role).';
END
$do$;

-- ---------------------------------------------------------------------
-- 5. Self-unban guard.
--
-- A signed-in user can UPDATE their own profiles row. prevent_role_escalation
-- only protects role. profiles_guard_private only protects email, phone, and
-- calendar_token. Without this, that person can clear banned_at, ban_reason,
-- deleted_at, or sms_undeliverable_at on the way past.
--
-- Who may still change those four columns:
--   * service_role. delete-account stamps deleted_at with the service key.
--     delete-client-account and delete-coach-account also use that key
--     (they remove the auth user, which cascades the profile). sms_mark_phone
--     stamps sms_undeliverable_at and is granted only to service_role. Edge
--     functions and the Twilio webhooks call it with the service key.
--     auth.role() is service_role for those requests.
--   * The signed-in owner. is_owner() reads profiles.role. An owner ban or
--     unban done while signed in as the owner is kept.
--   * The database owner roles postgres and supabase_admin. The app has no
--     screen that writes banned_at or ban_reason, so an owner ban from the
--     Supabase table editor or SQL editor runs as one of those roles, with
--     no user JWT. session_user is used because this function is
--     SECURITY DEFINER: current_user is postgres while it runs, which would
--     let every caller through. A signed-in person comes in as authenticator
--     (PostgREST) and is not one of these roles.
--   None of the app or edge-function writers run as a signed-in non-owner.
--
-- The trigger name sorts before trg_profiles_phone_resets_sms_flags.
-- BEFORE UPDATE triggers fire in name order, so a real phone-number change
-- still clears sms_undeliverable_at after this guard has put the old value
-- back. Postgres does not check EXECUTE when a trigger fires, only when
-- the trigger is created, so signed-in users do not need EXECUTE here.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.profiles_guard_admin_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $f$
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND session_user NOT IN ('postgres', 'supabase_admin')
     AND NOT public.is_owner()
  THEN
    NEW.banned_at := OLD.banned_at;
    NEW.ban_reason := OLD.ban_reason;
    NEW.deleted_at := OLD.deleted_at;
    NEW.sms_undeliverable_at := OLD.sms_undeliverable_at;
  END IF;
  RETURN NEW;
END
$f$;

REVOKE EXECUTE ON FUNCTION public.profiles_guard_admin_fields() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_profiles_guard_admin_fields ON public.profiles;
CREATE TRIGGER trg_profiles_guard_admin_fields
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.profiles_guard_admin_fields();

-- Fail the file if email or phone became readable by the public roles.
DO $contact$
BEGIN
  IF has_column_privilege('anon', 'public.profiles'::regclass, 'email', 'SELECT')
     OR has_column_privilege('anon', 'public.profiles'::regclass, 'phone', 'SELECT')
     OR has_column_privilege('authenticated', 'public.profiles'::regclass, 'email', 'SELECT')
     OR has_column_privilege('authenticated', 'public.profiles'::regclass, 'phone', 'SELECT')
  THEN
    RAISE EXCEPTION 'profiles.email and profiles.phone must not be selectable by anon or authenticated';
  END IF;
END
$contact$;

-- =====================================================================
-- Checks to run AFTER applying (read-only):
--   -- anon should hold only SELECT on app_config:
--   select table_name, privilege_type from information_schema.role_table_grants
--    where table_schema='public' and grantee='anon';
--   -- profiles contact columns still hidden:
--   select column_name, grantee, privilege_type from information_schema.column_privileges
--    where table_schema='public' and table_name='profiles' and column_name in ('email','phone')
--      and grantee in ('anon','authenticated') and privilege_type='SELECT';   -- expect 0 rows
--   -- anon-callable functions: expect only coach_code_status
--   select p.oid::regprocedure from pg_proc p where p.pronamespace='public'::regnamespace
--    and has_function_privilege('anon', p.oid, 'EXECUTE');
--   -- no TRUNCATE/REFERENCES/TRIGGER left for app roles:
--   select table_name, grantee, privilege_type from information_schema.role_table_grants
--    where table_schema='public' and grantee in ('anon','authenticated')
--      and privilege_type in ('TRUNCATE','REFERENCES','TRIGGER');
-- Rollback: re-GRANT the privileges this file revokes. The audit snapshot
-- was not committed in this repository.
-- =====================================================================
