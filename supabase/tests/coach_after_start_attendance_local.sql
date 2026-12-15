-- Local check for 20261215030000_coach_after_start_attendance.sql.
-- Never run against the live project.
--   createdb coach_after_start_test
--   psql -d coach_after_start_test -f supabase/tests/coach_after_start_attendance_local.sql
\set ON_ERROR_STOP 1
\ir coach_late_cancel_window_local.sql
\ir ../migrations/20261215030000_coach_after_start_attendance.sql
\ir ../migrations/20261215030000_coach_after_start_attendance.sql

do $$
declare
  coach uuid := '00000000-0000-0000-0000-0000000000aa';
  owner uuid := '00000000-0000-0000-0000-0000000000bb';
  client uuid := '00000000-0000-0000-0000-0000000000c1';
  fresh uuid;
  claim jsonb;
begin
  update platform_settings
     set data = '{"scheduling":{"lateCancellationHours":12,"noShowCancelHours":4,"lateCancellationFeeCents":1500,"noShowFeeCents":2500}}'
   where id = 'global';

  -- Coach after the start: check-in is saved and is not a fee.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() - interval '1 hour');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  update bookings set attendance_status = 'checked-in' where id = fresh;
  if (select attendance_status from bookings where id = fresh) <> 'checked-in' then
    raise exception 'coach check-in after the start was not saved';
  end if;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if coalesce((claim->>'cents')::int, 0) <> 0 or claim->>'claimed' = 'true' then
    raise exception 'coach check-in charged a fee: %', claim;
  end if;

  -- Coach after the start: no-show is saved. Inside 48 hours it is $25.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() - interval '1 hour');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  update bookings set attendance_status = 'no-show' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'noshow' or claim->>'returnsSession' <> 'false' then
    raise exception 'coach no-show after the start: %', claim;
  end if;

  -- Coach after the start: Late Cancel is refused and nothing is charged.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() - interval '1 hour');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  begin
    update bookings set attendance_status = 'late-cancel' where id = fresh;
    raise exception 'coach late cancel after the start was allowed';
  exception
    when others then
      if sqlerrm not like '%Check-in and No Show%' then
        raise;
      end if;
  end;
  if (select attendance_status from bookings where id = fresh) is not null then
    raise exception 'refused late cancel was saved';
  end if;
  if exists (select 1 from charges where booking_id = fresh) then
    raise exception 'refused late cancel created a charge';
  end if;

  -- Coach after the start cannot remove the booking.
  begin
    delete from bookings where id = fresh;
    raise exception 'coach deleted a started session';
  exception
    when others then
      if sqlerrm not like '%Check-in and No Show%' then
        raise;
      end if;
  end;
  if not exists (select 1 from bookings where id = fresh) then
    raise exception 'started session was deleted';
  end if;

  -- Owner after the start: Late Cancel is the $15 late fee.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() - interval '30 minutes');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', owner::text, true);
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' then
    raise exception 'owner late cancel after the start: %', claim;
  end if;

  -- Before-start rules still hold, and a client cancel under 4 hours stays $25.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() + interval '5 hours');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'coach more than 4 hours ahead: %', claim;
  end if;

  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() + interval '2 hours');
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  begin
    update bookings set attendance_status = 'late-cancel' where id = fresh;
    raise exception 'coach inside 4 hours was allowed';
  exception
    when others then
      if sqlerrm not like '%Ask the owner%' then
        raise;
      end if;
  end;

  perform set_config('test.role', 'service_role', true);
  perform set_config('test.uid', '', true);
  fresh := pg_temp.book(client, now() + interval '3 hours');
  claim := public.claim_session_fee(fresh, 'cancel');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' then
    raise exception 'client cancel under 4 hours: %', claim;
  end if;
end $$;

\echo ALL CHECKS PASSED
