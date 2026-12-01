-- Warning 12 hours before an unmarked session becomes an automatic no-show.
--
-- 36 hours after a session starts, if it is still unmarked, the client and
-- the coach of that session are told once. The words name the session
-- discipline when there is one, the day, and the coach's public name. They
-- say 12 hours are left to mark a status, and that after 48 hours an
-- unmarked session becomes a no-show and the no-show fee is charged. This
-- file does not charge that fee.
--
-- Same sessions the automatic no-show skips: already marked, cancelled,
-- staff, physical assessment, a frozen client, the exempt client, and
-- anything that started before the automatic no-show go-live time. Until
-- that go-live time is saved, nobody is warned, because the message would
-- be promising a no-show that is not turned on. Never reads
-- clients.primary_trainer_id. The coach is the session's trainer_id.
-- Clients are shown trainers.coach_name only (coach_public_name). A coach
-- is shown the client's first name only. No contact details and no payment
-- details are read or written here.
--
-- The check runs from unmarked-session-warning, on the timer in
-- 20261201040100_unmarked_session_warning_cron.sql. This file does not
-- start that timer, does not set go-live, does not mark attendance, and
-- does not charge anyone. Do not apply it until Coach Chris says so.
--
-- Safe to run more than once. Nothing is dropped. No charge, ledger row,
-- balance, or attendance mark is changed by running this.

-- One more in-app notice kind. The kinds already in use stay allowed.
alter table public.client_notices drop constraint if exists client_notices_kind;
alter table public.client_notices
  add constraint client_notices_kind
  check (kind in (
    'package_discount',
    'package_full',
    'package_confirmed',
    'balance_due',
    'session_refund',
    'unmarked_36h'
  ));

-- "Tuesday, Dec 1", the same shape the app uses for a session day.
create or replace function public.unmarked_session_day_label(p_date date)
returns text
language sql
immutable
set search_path to 'public'
as $$
  select case
    when p_date is null then 'that day'
    else
      (array['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'])[extract(dow from p_date)::integer + 1]
      || ', '
      || (array['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'])[extract(month from p_date)::integer]
      || ' ' || extract(day from p_date)::integer
  end;
$$;

revoke all on function public.unmarked_session_day_label(date) from public, anon, authenticated;
grant execute on function public.unmarked_session_day_label(date) to service_role;

-- Still unmarked, inside the hour that starts 36 hours after the session,
-- and the automatic no-show will actually apply. The hour-long window is
-- so a 15-minute check that is a little late still sends, and a check that
-- is more than an hour late does not say "12 more hours" when that is no
-- longer true. Already warned (scheduled_notices) is not due again.
create or replace function public.unmarked_session_warning_eligible(p_booking uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.bookings b
    join public.profiles p on p.id = b.client_id and p.role = 'client' and p.deleted_at is null
    where b.id = p_booking
      and public.session_fee_auto_noshow_from() is not null
      and b.date is not null
      and b.cancelled_at is null
      and not coalesce(b.is_staff, false)
      and not coalesce(b.is_physical_assessment, false)
      and b.attendance_status is null
      and public.session_fee_starts_at(b.date, b.slot_min) >= public.session_fee_auto_noshow_from()
      and public.session_fee_starts_at(b.date, b.slot_min) + interval '36 hours' <= now()
      and public.session_fee_starts_at(b.date, b.slot_min) + interval '37 hours' > now()
      and public.session_fee_block(b.client_id, b.date) is null
      and not exists (select 1 from public.charges c
                      where c.booking_id = b.id and c.type in ('late', 'noshow'))
      and not exists (select 1 from public.client_balance_ledger l
                      where l.booking_id = b.id and l.fee_type in ('late', 'close', 'noshow'))
      and not exists (select 1 from public.scheduled_notices n
                      where n.kind = 'unmarked-36h' and n.ref = b.id::text)
  );
$$;

revoke all on function public.unmarked_session_warning_eligible(uuid) from public, anon, authenticated;
grant execute on function public.unmarked_session_warning_eligible(uuid) to service_role;

-- Bookings the timer should warn now, oldest first.
create or replace function public.unmarked_session_warning_due(p_limit integer default 100)
returns table (booking_id uuid)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can look up unmarked-session warnings.';
  end if;
  return query
  select b.id
  from public.bookings b
  where public.session_fee_auto_noshow_from() is not null
    and b.date >= (public.session_fee_auto_noshow_from() at time zone 'America/Los_Angeles')::date
    and b.date <= public.session_fee_today()
    and public.unmarked_session_warning_eligible(b.id)
  order by b.date, b.slot_min
  limit greatest(coalesce(p_limit, 100), 1);
end;
$$;

revoke all on function public.unmarked_session_warning_due(integer) from public, anon, authenticated;
grant execute on function public.unmarked_session_warning_due(integer) to service_role;

-- Records the one warning for this booking and returns the words to send.
-- A second call returns claimed = false and writes nothing. Does not mark
-- attendance and does not charge.
create or replace function public.unmarked_session_warning_claim(p_booking uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  b record;
  day_label text;
  coach text;
  disc text;
  who text;
  opening text;
  client_body text;
  coach_body text;
  title text := 'Session not marked yet';
  tail constant text := ' has not had its status marked yet. You still have 12 more hours to mark a status. After 48 hours, if it is still unmarked, it will automatically become a no-show, ';
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can send this warning.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('unmarked-warning:' || p_booking::text, 0));
  if not public.unmarked_session_warning_eligible(p_booking) then
    return jsonb_build_object('claimed', false);
  end if;

  select b0.client_id, b0.trainer_id, b0.date, b0.discipline, p.name as client_name
    into b
  from public.bookings b0
  join public.profiles p on p.id = b0.client_id
  where b0.id = p_booking;

  day_label := public.unmarked_session_day_label(b.date);
  coach := coalesce(nullif(btrim(public.coach_public_name(b.trainer_id)), ''), 'your coach');
  disc := nullif(btrim(coalesce(b.discipline, '')), '');
  who := nullif(split_part(btrim(coalesce(b.client_name, '')), ' ', 1), '');
  if disc is null then
    opening := 'Your Session on “' || day_label || '” with “' || coach || '”';
  else
    opening := 'Your “' || disc || '” Session on “' || day_label || '” with “' || coach || '”';
  end if;

  client_body := opening || tail || 'charging you the no-show fee';
  if who is null then
    coach_body := opening || tail || 'charging the client the no-show fee';
  else
    coach_body := opening || tail || 'charging ' || who || ' the no-show fee';
  end if;

  insert into public.scheduled_notices (kind, ref, profile_id)
  values ('unmarked-36h', p_booking::text, b.client_id)
  on conflict do nothing;

  insert into public.client_notices (client_id, kind, plan_id, enrollment_start, title, body)
  values (b.client_id, 'unmarked_36h', p_booking::text, b.date, title, client_body)
  on conflict (client_id, kind, plan_id, enrollment_start) do nothing;

  if b.trainer_id is not null and b.trainer_id is distinct from b.client_id then
    insert into public.scheduled_notices (kind, ref, profile_id)
    values ('unmarked-36h', p_booking::text, b.trainer_id)
    on conflict do nothing;

    insert into public.client_notices (client_id, kind, plan_id, enrollment_start, title, body)
    values (b.trainer_id, 'unmarked_36h', p_booking::text, b.date, title, coach_body)
    on conflict (client_id, kind, plan_id, enrollment_start) do nothing;
  end if;

  return jsonb_build_object(
    'claimed', true,
    'clientId', b.client_id,
    'trainerId', b.trainer_id,
    'title', title,
    'clientBody', client_body,
    'coachBody', coach_body
  );
end;
$$;

revoke all on function public.unmarked_session_warning_claim(uuid) from public, anon, authenticated;
grant execute on function public.unmarked_session_warning_claim(uuid) to service_role;

notify pgrst, 'reload schema';
