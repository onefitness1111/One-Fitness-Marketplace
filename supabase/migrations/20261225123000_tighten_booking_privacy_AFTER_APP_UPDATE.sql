-- DO NOT APPLY until the app build that calls booking_open_spots,
-- check_coupon, and join_challenge is on phones.
--
-- Live App Store 1.2.15 still reads every booking, waitlist row, and
-- coupon. Applying this file first will hide those rows from that build.
--
-- Apply 20261225122000_booking_privacy_rpcs.sql first (safe anytime).
-- Ship the app. Then apply this file. Take a backup first.

alter policy challenges_insert_authenticated on public.challenges
  with check ((select public.current_user_role()) = any (array['coach', 'owner']));

alter policy challenges_update_authenticated on public.challenges
  using ((select public.current_user_role()) = any (array['coach', 'owner']))
  with check ((select public.current_user_role()) = any (array['coach', 'owner']));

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

alter policy coupons_select_authenticated on public.coupons
  using ((select public.current_user_role()) = any (array['coach', 'owner']));

notify pgrst, 'reload schema';

-- Rollback:
--   alter policy bookings_select_authenticated on public.bookings
--     using ((select auth.role()) = 'authenticated');
--   alter policy waitlist_select_authenticated on public.waitlist
--     using ((select auth.role()) = 'authenticated');
--   alter policy coupons_select_authenticated on public.coupons
--     using ((select auth.role()) = 'authenticated');
--   alter policy challenges_insert_authenticated on public.challenges
--     with check ((select auth.role()) = 'authenticated');
--   alter policy challenges_update_authenticated on public.challenges
--     using ((select auth.role()) = 'authenticated')
--     with check ((select auth.role()) = 'authenticated');
