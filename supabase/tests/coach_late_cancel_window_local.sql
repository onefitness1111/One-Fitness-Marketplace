-- Local check for 20261215020000_coach_late_cancel_window.sql.
-- Never run against the live project.
--   createdb coach_late_cancel_window_test
--   psql -d coach_late_cancel_window_test -f supabase/tests/coach_late_cancel_window_local.sql
-- Builds on the staff Late Cancel check, then splits owner and coach.
\set ON_ERROR_STOP 1
\ir staff_late_cancel_fee_local.sql
\ir ../migrations/20261215020000_coach_late_cancel_window.sql
\ir ../migrations/20261215020000_coach_late_cancel_window.sql

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path to 'public'
as $$
  select p.role
  from public.profiles p
  where p.id = auth.uid()
    and p.deleted_at is null;
$$;

insert into profiles(id, role, name, first_name)
values ('00000000-0000-0000-0000-0000000000bb', 'owner', 'Owner', 'Owner')
on conflict (id) do update set role = 'owner';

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

  -- Coach inside 4 hours: the mark is refused and nothing is charged.
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  fresh := pg_temp.book(client, now() + interval '3 hours');
  begin
    update bookings set attendance_status = 'late-cancel' where id = fresh;
    raise exception 'coach within 4 hours was allowed to mark Late Cancel';
  exception
    when others then
      if sqlerrm not like '%Ask the owner%' then
        raise;
      end if;
  end;
  if (select attendance_status from bookings where id = fresh) is not null then
    raise exception 'refused Late Cancel was saved';
  end if;
  if exists (select 1 from charges where booking_id = fresh) then
    raise exception 'refused Late Cancel created a charge';
  end if;

  -- Owner inside 4 hours: $15 late fee.
  perform set_config('test.uid', owner::text, true);
  fresh := pg_temp.book(client, now() + interval '30 minutes');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  perform set_config('test.uid', '', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' then
    raise exception 'owner within 4 hours: %', claim;
  end if;

  -- Coach more than 4 hours ahead: $15 late fee.
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  fresh := pg_temp.book(client, now() + interval '5 hours');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'coach more than 4 hours ahead: %', claim;
  end if;

  -- Coach after the session has started: still allowed, still the late fee.
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', coach::text, true);
  fresh := pg_temp.book(client, now() - interval '1 hour');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  perform set_config('test.role', 'service_role', true);
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'coach after the start: %', claim;
  end if;

  -- Client self-cancel under 4 hours stays the $25 short-notice fee.
  perform set_config('test.role', 'service_role', true);
  fresh := pg_temp.book(client, now() + interval '3 hours');
  claim := public.claim_session_fee(fresh, 'cancel');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' then
    raise exception 'client cancel under 4 hours: %', claim;
  end if;

  if has_function_privilege('anon', 'public.reject_coach_late_cancel_window()', 'execute')
     or has_function_privilege('authenticated', 'public.reject_coach_late_cancel_window()', 'execute')
     or has_function_privilege('public', 'public.reject_coach_late_cancel_window()', 'execute') then
    raise exception 'the coach lock is callable by a public role';
  end if;
end $$;

\echo ALL CHECKS PASSED
