# ONE Fitness security and functional remediation audit

Date: 2026-12-25  
Branch: `cursor/security-functional-remediation-fc71`  
Live project (read-only): Supabase `rivhgutksyddeckieknc`  
This pull request does **not** apply migrations, deploy functions, mutate Stripe, charge clients, or send notifications.

## Executive summary

Live read-only checks confirmed 215 Supabase security advisories (193 WARN, 22 INFO), fail-open `is_owner()`, five privileged `SECURITY DEFINER` functions still executable by `anon`/`PUBLIC`, booking SELECT open to every signed-in user, INSERT-only capacity checks, and 0 of 3 staff accounts with a verified MFA factor.

This branch drafts the database and app fixes. Nothing in this PR is live until Coach Chris applies the ordered plan below.

Repo `pubspec.yaml` is still `1.1.4+19`. That file is not the store version. App Store listing checked 2026-12-25 shows **1.2.15**. `main` HEAD is `1487b91` (PRs #235, #236, #237). TestFlight commit `075e519` is PR #234. Source on `main` is ahead of the store build by those three PRs, while the committed pubspec version string is stale.

## 1. Defects

### Security

| ID | Defect | Live evidence |
|---|---|---|
| S1 | `is_owner()` returns NULL for anon; `IF NOT is_owner()` skips RAISE | Live function body |
| S2 | `archive_cancelled_booking` fail-open when `auth.uid()` is NULL | Live function body; anon EXECUTE true |
| S3 | `rename_package_category` uses `if not is_owner()` | Live function body; anon EXECUTE true |
| S4 | `log_activity` has no auth check | anon/authenticated/PUBLIC EXECUTE |
| S5 | `activity_subject` enumerates `profiles.name` | anon EXECUTE true |
| S6 | `sync_squad_badge_for` can grant/revoke squad badges | anon EXECUTE true |
| S7 | 50 anon + 128 authenticated SECURITY DEFINER advisories | `get_advisors` |
| S8 | 13 `function_search_path_mutable` warnings | live `proconfig` null |
| S9 | `bookings_select_authenticated` is `auth.role() = 'authenticated'` | live policies |
| S10 | waitlist / challenges / coupons similarly broad | live policies |
| S11 | `booking_open_spots` and `check_coupon` are **not installed** live | `pg_proc` lookup |
| S12 | `join_challenge` still executable by anon | live grant |
| S13 | `upsert_live_set` has no caller check and anon EXECUTE | live grant |
| S14 | Staff MFA: 0 of 3 staff have a verified factor; no enrollment/challenge UI; password and cold-start session restore skip MFA | live `auth.mfa_factors` count; Flutter auth screens |
| S15 | Face ID restore already refuses an aal2 challenge, but password sign-in never challenges MFA | `trainer_auth_screen.dart` |
| S16 | Leaked password protection is off | advisor `auth_leaked_password_protection` |
| S17 | `pg_net` is in `public` | advisor `extension_in_public` |

Unapplied repo migrations that live never received include `20261214235000_booking_privacy_rpcs.sql`, `20261214235500_tighten_booking_privacy_AFTER_APP_UPDATE.sql`, and `20261215000000_tighten_privileges.sql`.

### Scheduling

| ID | Defect |
|---|---|
| C1 | `trg_enforce_booking_limits` is BEFORE INSERT only, so moves/edits skip capacity and overlap |
| C2 | Advisory lock is `(trainer_id, date, slot_min)`, so 9:00 and 9:30 can both pass the 60-minute overlap check |
| C3 | No database client overlap / double-booking check |
| C4 | Free physical assessment is enforced in the app only; a client can set `is_physical_assessment` and skip allowance (`enforce_client_session_allowance` returns early for that flag) |

`enforce_client_session_allowance` already excludes `NEW.id` and already fires on UPDATE of date, so in-place moves keep the booking id and do not double-count that row.

### Workouts

| ID | Defect |
|---|---|
| W1 | PR #236 made `displayLoggedWeight` always return canonical lbs, while `exercise_set_grid.dart` still labeled rows `(kg)` when the unit toggle was kg |

`weight_suggestion.dart` was not changed. `pubspec.yaml` version was not bumped.

### Billing

| ID | Defect |
|---|---|
| B1 | Live audit recorded two $360 package charges on 2026-12-16 where the second grant replaced the first in `clients.plans` |
| B2 | Current repo and live `stripe-webhook` v34 already keep a second purchase as a separate enrollment and treat a repeated PaymentIntent as already granted. Tests now lock that behavior. No live Stripe mutation was made. |

Renewal, freeze, rollover, failed payment, and retry helpers already have Node tests. This audit re-ran them.

### Functional workflows

| Workflow | Status | Notes |
|---|---|---|
| Intake | Pass in unit/widget tests | `incomplete_intake_test`, `intake_*`, `custom_intake_forms_test` |
| Programs | Pass in unit/widget tests | program build, edit, tips, boxing |
| Nutrition | Pass in unit/widget tests | display, meals, food log (some shot tests failed on this Linux VM; same class of failure exists on `main`) |
| Chat | Pass in unit/widget tests | loading bar, live thread, formatting |
| Apple Health | Pass in unit/widget tests | `health_wearables_test`, connection restore |
| Scheduling | App checks pass; DB gaps C1–C4 drafted | `booking_limits_test` |
| Badges | Pass | `client_tile_badges_test`, badge SQL helpers |
| Coach payouts | Pass | trainer pay fields and My Pay navigation tests |
| Update notices | Pass | `app_update_test`, `app_update_notice_test`, `update_announcement_test` |

Linux `flutter test` on this VM: **2421 passed, 55 failed**. The same `client_back_test` / `client_view_layout_test` / `trainer_back_test` subset failed on unmodified `main` (54 passed, 33 failed). Those failures are environment/layout, not introduced by this branch. Workout and MFA tests added or touched here passed.

## 2. Fixes implemented

### Migrations (not applied live)

1. `supabase/migrations/20261225120000_fail_closed_auth_and_grants.sql`  
   Fail-closed `is_owner` / `is_coach` / `is_staff` / `current_user_role`. Hardens the five named functions and the NULL fail-open callable helpers. Revokes trigger EXECUTE from PUBLIC/anon/authenticated. Revokes anon EXECUTE on SECURITY DEFINER functions except `coach_code_status`. Pins search_path on the 13 mutable functions. Adds caller checks to `upsert_live_set`.

2. `supabase/migrations/20261225121000_booking_limits_and_assessment.sql`  
   Trainer-date and client-date locks. Capacity, coach overlap, and client overlap on INSERT and UPDATE, excluding `NEW.id`. Skip when cancelled. One free assessment per client unless staff. New clients without history, plan, or assessment cannot book a regular session. Existing clients with any booking, active plan, or completed assessment stay grandfathered.

3. `supabase/migrations/20261225122000_booking_privacy_rpcs.sql`  
   Installs `booking_open_spots` (adds `booked_count`, still no client ids) and `check_coupon`. Safe before the policy tighten.

4. `supabase/migrations/20261225123000_tighten_booking_privacy_AFTER_APP_UPDATE.sql`  
   Scopes booking, waitlist, coupon, and challenge policies. **Do not apply until the app that calls the RPCs is on phones.** Current `main` already calls those RPCs. Live App Store 1.2.15 may still read the tables directly.

### App

- `lib/features/client/plans/exercise_set_grid.dart`: displayed saved weights and labels stay lbs. Kg input still converts through `enteredToCanonicalLbs`.
- `lib/core/supabase/supabase_service.dart`: open-spot reader accepts `booked_count`.
- `lib/data/providers/supabase_bootstrap_provider.dart`: client waitlist load is scoped to the signed-in client.
- Staff MFA gate: `lib/core/auth/staff_mfa.dart`, `lib/features/auth/staff_mfa_screen.dart`, `lib/main.dart`. Coach/owner must enroll or complete TOTP before the staff shell. Face ID cannot skip it.

### Tests

- `supabase/migrations/security_functional_remediation.test.mjs`
- `test/staff_mfa_test.dart`
- `test/weight_logging_settings_test.dart` (labels stay lbs while kg entry still converts)
- `supabase/functions/_shared/bankPaymentGrant.test.mjs` (two $360 charges + replay)
- `supabase/functions/_shared/bankPaymentGrant.deno.test.ts`
- `supabase/migrations/unmarked_session_warning.test.mjs` (assertion matched the current `notifyProfile` call)

## 3. Test results

| Suite | Command | Result |
|---|---|---|
| Flutter analyze | `flutter analyze --no-fatal-infos --no-fatal-warnings` | 0 errors (741 info/warning issues, pre-existing) |
| Flutter test | `flutter test` | 2421 passed, 55 failed. Failures reproduced on unmodified `main` for the navigation subset. |
| Node | `node --test` on all 87 `*.test.mjs` files | 665 passed, 0 failed |
| Deno | `deno test` on both `*.deno.test.ts` files | 5 passed, 0 failed |

## 4. Installed app vs source

| Source | Version / commit |
|---|---|
| `pubspec.yaml` on `main` and this branch | `1.1.4+19` (not bumped) |
| App Store listing, checked 2026-12-25 | 1.2.15 (release notes dated 1 day prior) |
| TestFlight commit named in the request | `075e519` = merge of PR #234 |
| `main` HEAD | `1487b91` = PRs #235, #236, #237 on top of #234 |

Delta: store 1.2.15 matches the 1.2.15 line, not the stale pubspec string. `main` is three merged PRs ahead of `075e519`: chat loading bar (#235), canonical weight display (#236), calm motion (#237). This audit branch adds the lbs label fix on top of #236.

## 5. Ordered migration and deployment plan

Do these only after Coach Chris approves. This PR does not do them.

1. Take a database backup.
2. Apply `20261225120000_fail_closed_auth_and_grants.sql`.
3. Apply `20261225121000_booking_limits_and_assessment.sql`.
4. Apply `20261225122000_booking_privacy_rpcs.sql`.
5. Ship the app build from this branch (RPC callers + lbs labels + staff MFA). Do not bump version in this PR; versioning stays a separate release step.
6. After phones are on that build, apply `20261225123000_tighten_booking_privacy_AFTER_APP_UPDATE.sql`.
7. Dashboard: Authentication → enable Leaked password protection.
8. Each of the 3 staff accounts enrolls TOTP on first staff sign-in after the new app is installed.
9. Leave `public.pg_net` in place. Moving it can break live HTTP triggers. Treat as a planned maintenance item, not a blind migrate.
10. Deploy Edge Functions only if a later review finds live webhook drift. Live `stripe-webhook` v34 already contains `composePlanGrant` separate enrollments. This PR does not deploy functions.

## 6. Rollback

- `20261225120000`: restore previous function bodies from live definitions captured in this audit; drop `is_staff`/`is_coach` if unused; `ALTER FUNCTION ... RESET search_path` on the 13 functions; re-GRANT EXECUTE only from a pre-change grant snapshot.
- `20261225121000`: restore INSERT-only `trg_enforce_booking_limits` and the previous slot lock; drop `trg_enforce_physical_assessment_booking` and `enforce_physical_assessment_booking()`.
- `20261225122000`: drop `booking_open_spots` and `check_coupon`, or restore the `20261214235000` definitions.
- `20261225123000`: restore the four SELECT/INSERT/UPDATE policies to `auth.role() = 'authenticated'`.
- App: revert the commit. Staff MFA gate and lbs labels go away with that revert.
- Do not roll back on live without a backup.

## Non-migration advisories

- `auth_leaked_password_protection`: dashboard toggle, not SQL.
- `extension_in_public` (`pg_net`): document only; do not move during this remediation.
- 22 `rls_enabled_no_policy` INFO findings: tables with RLS and no policy deny API access. Review each before adding a policy.
