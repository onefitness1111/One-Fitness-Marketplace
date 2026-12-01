-- Session fee rules, Coach Chris, Nov 30 2026 (option A).
--
-- Client cancelling in the app (unchanged amounts, one fix):
--   12+ hours before the start: free. 4-12 hours: $15. Under 4 hours: $25.
--   After the session has started, on the session's own day: $25 (before
--   this it was $0). The session goes back on the plan, as before.
--
-- Coach or owner marking a session. The 48 hours start when the session
-- starts:
--   check-in      $0, the session is used.
--   early cancel  $0, the session goes back.
--   late cancel   Worked out now. Coach Late Cancel only sets
--                 attendance_status; it does not set cancelled_at, so that
--                 time is not used.
--                 Before the start, the same clock as a client cancel
--                 (session_fee_clock, same settings): 12+ hours $0, 4-12
--                 hours $15, under 4 hours $25. The session goes back.
--                 From the start until 48 hours after: always $15
--                 (lateCancellationFeeCents). The session goes back.
--                 After 48 hours: $0. The session goes back.
--                 The clock is not used once the session has started. It
--                 treats negative hours as $25, and that $25 is only for
--                 the client Cancel button.
--   no-show       $25 (noShowFeeCents), the session is used. Before the 48
--                 hours are up: always. After: only for a session that started
--                 after the automatic no-show went live (see below);
--                 otherwise $0, so marking an old session never brings back an
--                 old fee.
--
-- Automatic no-show. A session still unmarked 48 hours after it started is
-- marked no-show by the server and charged $25, and the session is used. Only
-- for sessions that START at or after the go-live time saved in
-- session_fee_rule_dates ('auto_noshow'). That row is written by the separate
-- migration 20261201014100_auto_noshow_cron.sql, which also starts the timer.
-- Until it exists nothing is marked or charged automatically, and anything
-- that started before it is never charged automatically. Never for a frozen
-- client, never for the exempt client (id starting 5ac0e6b7), never for a
-- cancelled, staff or physical-assessment booking, and never twice (the same
-- one-fee-per-booking lock as every other fee).
--
-- Clients can't change a session from an earlier day, can't set attendance
-- (except their own check-in), and can't change or delete a session a coach
-- already marked. Coaches, the owner, the server and timers are not limited
-- by this. RLS is unchanged.
--
-- Session use is unchanged: check-in and no-show count as used, early and
-- late cancel give the session back (sessions_toward_booking_limit).
--
-- Safe to run more than once. Nothing is dropped. No existing charge, ledger
-- row, balance or attendance mark is changed by running this. Nothing is
-- charged here. Never reads clients.primary_trainer_id.

-- When each automatic rule went live. Server only.
create table if not exists public.session_fee_rule_dates (
  rule text primary key,
  starts_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.session_fee_rule_dates enable row level security;
revoke all on table public.session_fee_rule_dates from public, anon, authenticated;
grant select, insert on table public.session_fee_rule_dates to service_role;

-- Sessions that start at or after this time get the automatic no-show.
-- Null until the go-live row exists.
create or replace function public.session_fee_auto_noshow_from()
returns timestamptz
language sql
stable
security definer
set search_path to 'public'
as $$
  select starts_at from public.session_fee_rule_dates where rule = 'auto_noshow';
$$;

revoke all on function public.session_fee_auto_noshow_from() from public, anon, authenticated;
grant execute on function public.session_fee_auto_noshow_from() to service_role;

-- A booking's start time (date + slot minutes, Pacific).
create or replace function public.session_fee_starts_at(p_date date, p_slot_min integer)
returns timestamptz
language sql
stable
set search_path to 'public'
as $$
  select (p_date::timestamp + make_interval(mins => coalesce(p_slot_min, 0))) at time zone 'America/Los_Angeles';
$$;

revoke all on function public.session_fee_starts_at(date, integer) from public, anon, authenticated;
grant execute on function public.session_fee_starts_at(date, integer) to service_role;

-- Fee for a client cancelling now.
create or replace function public.cancel_fee_for(p_booking uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  b record;
  blocked text;
begin
  select date, slot_min, client_id
    into b
  from public.bookings
  where id = p_booking;
  if not found or b.date is null then
    return jsonb_build_object('cents', 0, 'kind', 'missing', 'returnsSession', true);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  -- An earlier day is for a coach, the owner or the 48-hour rule, never a
  -- cancel fee. Clients can't cancel those (block_client_past_day_change).
  if b.date < public.session_fee_today() then
    return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'earlier-day',
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  -- Today or later. Once the start has passed the hours are negative, so the
  -- clock gives the $25 short-notice fee, the same as under 4 hours.
  return public.session_fee_clock(public.session_fee_starts_at(b.date, b.slot_min), now())
    || jsonb_build_object('returnsSession', true, 'clientId', b.client_id);
end;
$$;

revoke all on function public.cancel_fee_for(uuid) from public, anon, authenticated;
grant execute on function public.cancel_fee_for(uuid) to service_role;

-- Fee for an attendance mark (a coach's, the owner's, or the automatic
-- no-show), worked out at the moment the fee is asked for.
create or replace function public.attendance_fee_for(p_booking uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  b record;
  starts timestamptz;
  window_open boolean;
  late_cents integer := 1500;
  noshow_cents integer := 2500;
  auto_from timestamptz := public.session_fee_auto_noshow_from();
  sched jsonb;
  blocked text;
begin
  select date, slot_min, client_id, attendance_status
    into b
  from public.bookings
  where id = p_booking;
  if not found or b.attendance_status is null then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;
  if b.attendance_status = 'early-cancel' then
    return jsonb_build_object('cents', 0, 'kind', 'free', 'returnsSession', true);
  end if;
  if b.attendance_status not in ('late-cancel', 'no-show') then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;
  if b.date is null then
    return jsonb_build_object('cents', 0, 'kind', 'missing', 'returnsSession', true);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', b.attendance_status <> 'no-show', 'clientId', b.client_id);
  end if;

  select data -> 'scheduling' into sched from public.platform_settings where id = 'global';
  if sched is not null then
    late_cents := coalesce((sched ->> 'lateCancellationFeeCents')::integer, 1500);
    noshow_cents := coalesce((sched ->> 'noShowFeeCents')::integer, 2500);
  end if;

  starts := public.session_fee_starts_at(b.date, b.slot_min);
  window_open := now() < starts + interval '48 hours';

  if b.attendance_status = 'late-cancel' then
    -- Before the start: the same 12-hour / 4-hour clock as a client cancel,
    -- worked out now. A coach Late Cancel does not set cancelled_at.
    if now() < starts then
      return public.session_fee_clock(starts, now())
        || jsonb_build_object('returnsSession', true, 'clientId', b.client_id);
    end if;
    -- From the start until 48 hours after: always the late fee. After 48
    -- hours: nothing. Do not call the clock here. Negative hours are $25
    -- on that clock, and that $25 is only for the client Cancel button.
    if window_open then
      return jsonb_build_object('cents', late_cents, 'kind', 'late', 'returnsSession', true,
        'clientId', b.client_id);
    end if;
    return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'after-48h',
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  -- no-show
  if b.date > public.session_fee_today() then
    return jsonb_build_object('cents', 0, 'kind', 'future', 'reason', 'future',
      'returnsSession', false, 'clientId', b.client_id);
  end if;
  if window_open or (auto_from is not null and starts >= auto_from) then
    return jsonb_build_object('cents', noshow_cents, 'kind', 'noshow', 'returnsSession', false,
      'clientId', b.client_id);
  end if;
  return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'before-auto-noshow',
    'returnsSession', false, 'clientId', b.client_id);
end;
$$;

revoke all on function public.attendance_fee_for(uuid) from public, anon, authenticated;
grant execute on function public.attendance_fee_for(uuid) to service_role;

-- Is this booking due for the automatic no-show right now? Unmarked (or
-- marked no-show with no fee yet), 48 hours past its start, started at or
-- after go-live, not cancelled, a real client session, no freeze, not the
-- exempt client, and no session fee on it yet (paid, unpaid or waived).
create or replace function public.auto_noshow_eligible(p_booking uuid)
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
      and (b.attendance_status is null or b.attendance_status = 'no-show')
      and public.session_fee_starts_at(b.date, b.slot_min) >= public.session_fee_auto_noshow_from()
      and public.session_fee_starts_at(b.date, b.slot_min) + interval '48 hours' <= now()
      and public.session_fee_block(b.client_id, b.date) is null
      and not exists (select 1 from public.charges c
                      where c.booking_id = b.id and c.type in ('late', 'noshow'))
      and not exists (select 1 from public.client_balance_ledger l
                      where l.booking_id = b.id and l.fee_type in ('late', 'close', 'noshow'))
  );
$$;

revoke all on function public.auto_noshow_eligible(uuid) from public, anon, authenticated;
grant execute on function public.auto_noshow_eligible(uuid) to service_role;

-- Bookings the timer should handle now, oldest first.
create or replace function public.auto_noshow_due(p_limit integer default 100)
returns table (booking_id uuid)
language sql
stable
security definer
set search_path to 'public'
as $$
  select b.id
  from public.bookings b
  where public.session_fee_auto_noshow_from() is not null
    and b.date >= (public.session_fee_auto_noshow_from() at time zone 'America/Los_Angeles')::date
    and b.date <= public.session_fee_today()
    and public.auto_noshow_eligible(b.id)
  order by b.date, b.slot_min
  limit greatest(coalesce(p_limit, 100), 1);
$$;

revoke all on function public.auto_noshow_due(integer) from public, anon, authenticated;
grant execute on function public.auto_noshow_due(integer) to service_role;

-- Marks one due booking no-show (only if it is still unmarked). The fee is
-- then claimed and charged by the server through claim_session_fee, the
-- same path as a coach's mark. Never changes an existing mark.
create or replace function public.auto_noshow_mark(p_booking uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  n integer := 0;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can mark a no-show automatically.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('session_fee:' || p_booking::text, 0));
  if not public.auto_noshow_eligible(p_booking) then
    return jsonb_build_object('due', false, 'marked', false);
  end if;
  update public.bookings
     set attendance_status = 'no-show',
         attendance_marked_at = now()
   where id = p_booking
     and attendance_status is null;
  get diagnostics n = row_count;
  return jsonb_build_object('due', true, 'marked', n > 0);
end;
$$;

revoke all on function public.auto_noshow_mark(uuid) from public, anon, authenticated;
grant execute on function public.auto_noshow_mark(uuid) to service_role;

-- Clients can't change a session from an earlier day, and can't set or undo
-- a coach's attendance mark. Coaches, the owner, the server and cron jobs
-- pass straight through.
create or replace function public.block_client_past_day_change()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  today date := public.session_fee_today();
begin
  if auth.uid() is null or auth.role() = 'service_role' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if public.current_user_role() in ('owner', 'coach') then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if tg_op in ('UPDATE', 'DELETE') then
    if old.date < today then
      raise exception using
        message = 'Only a coach or the owner can change a session from an earlier day.',
        hint = 'past-day-locked';
    end if;
    if old.attendance_status in ('late-cancel', 'early-cancel', 'no-show') then
      raise exception using
        message = 'Your coach already marked this session. Message ONE Fitness to change it.',
        hint = 'attendance-locked';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  if new.date < today then
    raise exception using
      message = 'Only a coach or the owner can change a session from an earlier day.',
      hint = 'past-day-locked';
  end if;

  if (tg_op = 'INSERT' and new.attendance_status is not null and new.attendance_status <> 'checked-in')
     or (tg_op = 'UPDATE' and new.attendance_status is distinct from old.attendance_status
         and (new.attendance_status is distinct from 'checked-in' or old.attendance_status is not null)) then
    raise exception using
      message = 'Only a coach or the owner can mark attendance.',
      hint = 'attendance-locked';
  end if;

  return new;
end;
$$;

revoke all on function public.block_client_past_day_change() from public, anon, authenticated;

create or replace trigger block_client_past_day_change
  before insert or update or delete on public.bookings
  for each row execute function public.block_client_past_day_change();

notify pgrst, 'reload schema';
