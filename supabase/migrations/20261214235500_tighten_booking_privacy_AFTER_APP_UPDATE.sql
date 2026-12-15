-- DO NOT APPLY until the new app build is on phones.
--
-- The App Store build that is out today still joins a challenge by writing
-- the challenge row, and still reads every booking, every waitlist row, and
-- every coupon. Applying this file first will break those phones.
--
-- Apply 20261214235000_booking_privacy_rpcs.sql first (that one is safe
-- anytime). Ship the app that calls booking_open_spots, check_coupon, and
-- join_challenge. Then apply this file.
--
-- Do not apply this to the live database until the owner says so.
-- Take a backup first.
--
-- This file changes policies only. It creates no table and no function, so
-- there is no new default-privilege grant to revoke.

-- Challenges: a client joins through join_challenge. Creating a challenge,
-- picking a winner, and changing the prize stay with the coach and the owner.
alter policy challenges_insert_authenticated on public.challenges
  with check ((select public.current_user_role()) = any (array['coach', 'owner']));

alter policy challenges_update_authenticated on public.challenges
  using ((select public.current_user_role()) = any (array['coach', 'owner']))
  with check ((select public.current_user_role()) = any (array['coach', 'owner']));

-- Bookings a person may read:
--   their own rows,
--   rows where they are the coach,
--   the owner (every row),
--   a coach who may book onto other calendars (every row),
--   any coach, for a booking whose client is on the client list.
-- The last one is what the client file, the status dots, and an attendance
-- challenge need. It does not use primary_trainer_id. Open spots for a
-- client come from booking_open_spots, not from this policy.
alter policy bookings_select_authenticated on public.bookings
  using (
    client_id = (select auth.uid())
    or trainer_id = (select auth.uid())
    or (select public.current_user_role()) = 'owner'
    or (
      (select public.current_user_role()) = 'coach'
      and (select public.has_coach_permission((select auth.uid()), 'manage_other_schedules'))
    )
    or (
      (select public.current_user_role()) = 'coach'
      and exists (
        select 1
        from public.clients c
        where c.profile_id = bookings.client_id
      )
    )
  );

-- Waitlist names stay with the person themselves, the coach of that
-- session, the owner, and a coach allowed to manage other calendars.
-- Everyone else learns how many people are waiting from booking_open_spots.
alter policy waitlist_select_authenticated on public.waitlist
  using (
    client_id = (select auth.uid())
    or trainer_id = (select auth.uid())
    or (select public.current_user_role()) = 'owner'
    or (
      (select public.current_user_role()) = 'coach'
      and (select public.has_coach_permission((select auth.uid()), 'manage_other_schedules'))
    )
  );

-- Coupon codes are a staff catalog. A client checks one code with check_coupon.
alter policy coupons_select_authenticated on public.coupons
  using ((select public.current_user_role()) = any (array['coach', 'owner']));

notify pgrst, 'reload schema';
