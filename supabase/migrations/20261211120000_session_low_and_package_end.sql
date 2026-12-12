-- Session alerts, package end at 0, and the remaining-sessions audit.
--
-- Do not apply this to the live database until the owner says so.
-- Deploy the session-low-alerts function first. This file starts the
-- hourly timer that calls it. Until that function is deployed the timer
-- has nowhere to send, and nothing is emailed, pushed, or texted by
-- applying this file alone.
--
-- Nothing here calls Stripe, cancels a membership, or charges a fee.
-- A membership at 0 stays. A package at 0 stays visible for 48 hours
-- (longer when a future session is already on the books), then its
-- enrollment is marked ended. It is not deleted. A bank payment that is
-- still processing does not start that clock. Freeze columns are not written.
--
-- Remaining sessions are the allowance minus check-ins and no-shows.
-- Booking does not use a session. An early or late cancel gives it back.
-- Alerts are once per plan per threshold. A new package purchase (a new
-- start date) or a succeeded renewal, and a new membership month, can
-- send again.
--
-- Safe to run more than once. Nothing is dropped.

-- One more column so a notice can show again next cycle without a second row.
alter table public.client_notices add column if not exists cycle_key text;

alter table public.client_notices drop constraint if exists client_notices_kind;
alter table public.client_notices
  add constraint client_notices_kind
  check (kind in (
    'package_discount',
    'package_full',
    'package_confirmed',
    'balance_due',
    'session_refund',
    'unmarked_36h',
    'package_used_up',
    'membership_used_up',
    'sessions_low'
  ));

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'client_notices_one') then
    alter table public.client_notices
      add constraint client_notices_one unique (client_id, kind, plan_id, enrollment_start);
  end if;
end $$;

-- Staff edits of the remaining-sessions field. Owner can read. Nobody else.
create table if not exists public.plan_session_adjustments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  old_value integer,
  new_value integer,
  changed_by uuid references public.profiles (id) on delete set null,
  changed_at timestamptz not null default now(),
  note text
);

comment on table public.plan_session_adjustments is
  'Remaining sessions a staff member set on one client plan. Owner read only.';

create index if not exists plan_session_adjustments_client_plan
  on public.plan_session_adjustments (client_id, plan_id, changed_at desc);

alter table public.plan_session_adjustments enable row level security;

revoke all on table public.plan_session_adjustments from public, anon, authenticated;
do $$ begin
  execute 'revoke maintain on table public.plan_session_adjustments from public, anon, authenticated';
exception when syntax_error or feature_not_supported then null;
end $$;
grant select on table public.plan_session_adjustments to authenticated;
grant all on table public.plan_session_adjustments to service_role;

drop policy if exists plan_session_adjustments_owner_select on public.plan_session_adjustments;
create policy plan_session_adjustments_owner_select
  on public.plan_session_adjustments
  for select
  to authenticated
  using (public.is_owner());

-- When a used-up package will leave the profile. Not a Stripe cancel.
create table if not exists public.package_end_schedules (
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  enrollment_start date not null,
  ends_at timestamptz not null,
  ended_at timestamptz,
  cancelled_at timestamptz,
  -- True after a renewal during the window, until sessions are above 0 again.
  suppress_until_restored boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (client_id, plan_id, enrollment_start)
);

comment on table public.package_end_schedules is
  'When a used-up package leaves the active profile. Cancelled if sessions are added back or the client buys it again.';

alter table public.package_end_schedules enable row level security;

revoke all on table public.package_end_schedules from public, anon, authenticated;
do $$ begin
  execute 'revoke maintain on table public.package_end_schedules from public, anon, authenticated';
exception when syntax_error or feature_not_supported then null;
end $$;
grant select on table public.package_end_schedules to authenticated;
grant all on table public.package_end_schedules to service_role;

drop policy if exists package_end_schedules_owner_select on public.package_end_schedules;
create policy package_end_schedules_owner_select
  on public.package_end_schedules
  for select
  to authenticated
  using (public.is_owner());

-- One unsent alert per client, plan, cycle, and threshold.
create table if not exists public.session_alert_outbox (
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  enrollment_start date not null,
  cycle_key text not null,
  threshold text not null,
  plan_kind text not null,
  plan_name text not null,
  remaining integer not null,
  renewal_label text,
  title text not null,
  body text not null,
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  primary key (client_id, plan_id, cycle_key, threshold),
  constraint session_alert_outbox_threshold check (threshold in ('2', '0')),
  constraint session_alert_outbox_kind check (plan_kind in ('package', 'membership'))
);

comment on table public.session_alert_outbox is
  'Session alerts waiting to be sent. The same plan and threshold is not queued twice in one cycle.';

create index if not exists session_alert_outbox_unsent
  on public.session_alert_outbox (created_at)
  where processed_at is null;

alter table public.session_alert_outbox enable row level security;

revoke all on table public.session_alert_outbox from public, anon, authenticated;
do $$ begin
  execute 'revoke maintain on table public.session_alert_outbox from public, anon, authenticated';
exception when syntax_error or feature_not_supported then null;
end $$;
grant all on table public.session_alert_outbox to service_role;

-- Check-ins and no-shows only. A future booking does not count.
-- Same month and freeze window as the booking limit, for memberships.
create or replace function public.sessions_consumed(p_client uuid, p_plan text)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  kind text;
  month text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
  today date := timezone('America/Los_Angeles', now())::date;
  h_from date;
  h_until date;
  in_hold boolean := false;
  n integer;
begin
  select coalesce(data->>'kind', '') into kind
  from public.membership_plans where id = p_plan;

  if kind = 'membership' then
    select h.held_from, h.held_until into h_from, h_until
    from public.client_plan_hold(p_client, p_plan) h;
    in_hold := h_from is not null and today >= h_from and today < h_until;
  end if;

  select count(*) into n
  from public.bookings b
  where b.client_id = p_client
    and b.cancelled_at is null
    and coalesce(b.is_physical_assessment, false) = false
    and b.attendance_status in ('checked-in', 'no-show')
    and coalesce(b.plan_id, '') not like 'single:%'
    and b.plan_id = p_plan
    and (
      kind is distinct from 'membership'
      or (in_hold and b.date >= h_from and b.date < h_until)
      or (
        not in_hold
        and to_char(b.date, 'YYYY-MM') = month
        and not (h_from is not null and b.date >= h_from and b.date < h_until)
      )
    );
  return coalesce(n, 0);
end;
$$;

revoke all on function public.sessions_consumed(uuid, text) from public, anon, authenticated;
grant execute on function public.sessions_consumed(uuid, text) to service_role;

-- Allowance from one enrollment, without reading the client row.
-- Null means the plan does not cap sessions.
create or replace function public.enrollment_session_allowance(
  p_plan jsonb,
  p_enrollment jsonb,
  p_month text,
  p_legacy integer,
  p_legacy_month text,
  p_legacy_applies boolean
) returns integer
language plpgsql
immutable
set search_path to 'public'
as $$
declare
  kind text;
  base integer;
  limited boolean;
  override integer;
  override_month text;
  rollover integer := 0;
begin
  if p_plan is null then
    return null;
  end if;
  kind := coalesce(p_plan->>'kind', '');
  if kind in ('program', 'nutritionProgram') then
    return null;
  end if;
  base := coalesce((p_plan->>'maxSessions')::int, 0);
  limited := base > 0;
  if kind = 'membership'
     and p_enrollment is not null
     and p_enrollment->>'rolloverMonth' = p_month then
    rollover := greatest(coalesce((p_enrollment->>'rolloverSessions')::int, 0), 0);
  end if;
  if p_enrollment is not null and nullif(p_enrollment->>'maxSessionsOverride', '') is not null then
    override := (p_enrollment->>'maxSessionsOverride')::int;
    override_month := nullif(p_enrollment->>'maxSessionsOverrideMonth', '');
    if not (kind = 'membership' and override_month is not null and override_month <> p_month) then
      base := greatest(override, 0);
      limited := true;
    end if;
  elsif coalesce(p_legacy_applies, false) and p_legacy is not null then
    if not (kind = 'membership' and nullif(p_legacy_month, '') is not null and p_legacy_month <> p_month) then
      base := greatest(p_legacy, 0);
      limited := true;
    end if;
  end if;
  base := base + rollover;
  if rollover > 0 then
    limited := true;
  end if;
  if not limited then
    return null;
  end if;
  return greatest(base, 0);
end;
$$;

revoke all on function public.enrollment_session_allowance(jsonb, jsonb, text, integer, text, boolean) from public, anon, authenticated;
grant execute on function public.enrollment_session_allowance(jsonb, jsonb, text, integer, text, boolean) to service_role;

create or replace function public.sessions_remaining(p_client uuid, p_plan text)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  allowance integer;
begin
  allowance := public.client_plan_allowance(p_client, p_plan);
  if allowance is null then
    return null;
  end if;
  return greatest(allowance - public.sessions_consumed(p_client, p_plan), 0);
end;
$$;

revoke all on function public.sessions_remaining(uuid, text) from public, anon, authenticated;
grant execute on function public.sessions_remaining(uuid, text) to service_role;

-- "December 15, 2026". Billing day, else the day they started, else the 1st.
create or replace function public.membership_refill_label(
  p_anchor integer,
  p_start date,
  p_today date default null
) returns text
language plpgsql
stable
set search_path to 'public'
as $$
declare
  today date := coalesce(p_today, timezone('America/Los_Angeles', now())::date);
  day integer;
  y integer;
  m integer;
  target date;
begin
  day := p_anchor;
  if day is null or day < 1 then
    if p_start is not null then
      day := extract(day from p_start)::int;
    end if;
  end if;
  if day is null or day < 1 then
    target := (date_trunc('month', today) + interval '1 month')::date;
    return to_char(target, 'FMMonth FMDD, YYYY');
  end if;
  if day > 28 then
    day := 28;
  end if;
  y := extract(year from today)::int;
  m := extract(month from today)::int;
  if extract(day from today)::int >= day then
    m := m + 1;
    if m > 12 then
      m := 1;
      y := y + 1;
    end if;
  end if;
  target := make_date(y, m, day);
  return to_char(target, 'FMMonth FMDD, YYYY');
end;
$$;

revoke all on function public.membership_refill_label(integer, date, date) from public, anon, authenticated;
grant execute on function public.membership_refill_label(integer, date, date) to service_role;

-- Mark one enrollment ended. Other plans, prices, and subscription ids stay.
create or replace function public.mark_enrollment_ended(p_plans jsonb, p_plan text, p_start date)
returns jsonb
language plpgsql
immutable
set search_path to 'public'
as $$
declare
  result jsonb := '[]'::jsonb;
  elem jsonb;
  i integer;
  n integer;
  stamp text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM-DD"T"HH24:MI:SS');
begin
  n := jsonb_array_length(coalesce(p_plans, '[]'::jsonb));
  for i in 0 .. n - 1 loop
    elem := p_plans -> i;
    if coalesce(elem->>'status', '') = 'active'
       and elem->>'planId' = p_plan
       and left(coalesce(elem->>'startDate', ''), 10) = to_char(p_start, 'YYYY-MM-DD') then
      elem := elem || jsonb_build_object('status', 'ended', 'endedAt', stamp);
    end if;
    result := result || jsonb_build_array(elem);
  end loop;
  return result;
end;
$$;

revoke all on function public.mark_enrollment_ended(jsonb, text, date) from public, anon, authenticated;
grant execute on function public.mark_enrollment_ended(jsonb, text, date) to service_role;

-- Coaches of upcoming sessions, or the coach of the most recent one.
-- Bookings only. Never reads clients.primary_trainer_id.
create or replace function public.session_alert_coach_ids(p_client uuid)
returns setof uuid
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if exists (
    select 1
    from public.bookings b
    where b.client_id = p_client
      and b.trainer_id is not null
      and b.cancelled_at is null
      and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
      and (b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0)))
            at time zone 'America/Los_Angeles' > now()
  ) then
    return query
    select distinct b.trainer_id
    from public.bookings b
    where b.client_id = p_client
      and b.trainer_id is not null
      and b.cancelled_at is null
      and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
      and (b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0)))
            at time zone 'America/Los_Angeles' > now();
    return;
  end if;

  return query
  select b.trainer_id
  from public.bookings b
  where b.client_id = p_client
    and b.trainer_id is not null
    and b.cancelled_at is null
    and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
  order by b.date desc, b.slot_min desc
  limit 1;
end;
$$;

revoke all on function public.session_alert_coach_ids(uuid) from public, anon, authenticated;
grant execute on function public.session_alert_coach_ids(uuid) to service_role;

create or replace function public.refresh_client_session_state(p_client uuid)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  plans jsonb;
  slot text;
  legacy integer;
  legacy_month text;
  paused boolean;
  anchor integer;
  month text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
  today date := timezone('America/Los_Angeles', now())::date;
  elem jsonb;
  i integer;
  n integer;
  pid text;
  start_on date;
  enroll_status text;
  vkind text;
  plan jsonb;
  bank text;
  allowance integer;
  consumed integer;
  left_n integer;
  renewals integer;
  cycle text;
  want text;
  plan_name text;
  renewal_label text;
  vtitle text;
  vbody text;
  notice_kind text;
  last_future timestamptz;
  computed timestamptz;
  existing public.package_end_schedules%rowtype;
  hf date;
  hu date;
  skip_alert boolean;
begin
  select coalesce(c.plans, '[]'::jsonb), c.membership_plan_id,
         c.session_count_override, nullif(c.session_count_override_month, ''),
         coalesce(c.membership_paused, false), c.billing_anchor_day
    into plans, slot, legacy, legacy_month, paused, anchor
  from public.clients c
  where c.profile_id = p_client;
  if not found or jsonb_typeof(plans) <> 'array' then
    return;
  end if;

  n := jsonb_array_length(plans);
  for i in 0 .. n - 1 loop
    elem := plans -> i;
    pid := nullif(elem->>'planId', '');
    enroll_status := coalesce(elem->>'status', '');
    if pid is null or enroll_status <> 'active' then
      continue;
    end if;
    if coalesce(elem->>'startDate', '') !~ '^\d{4}-\d{2}-\d{2}' then
      continue;
    end if;
    start_on := (elem->>'startDate')::date;
    select data into plan from public.membership_plans where id = pid;
    if plan is null then
      continue;
    end if;
    vkind := coalesce(plan->>'kind', '');
    if vkind not in ('package', 'membership') then
      continue;
    end if;
    plan_name := coalesce(nullif(plan->>'name', ''), case when vkind = 'package' then 'package' else 'membership' end);
    bank := lower(coalesce(elem->>'bankPaymentStatus', ''));

    allowance := public.enrollment_session_allowance(
      plan, elem, month, legacy, legacy_month, slot = pid and nullif(elem->>'maxSessionsOverride', '') is null
    );
    if allowance is null then
      left_n := null;
    else
      consumed := public.sessions_consumed(p_client, pid);
      left_n := greatest(allowance - consumed, 0);
    end if;

    -- A processing bank payment must not start the end clock or a used-up alert.
    if vkind = 'package' and bank = 'processing' then
      update public.package_end_schedules
         set cancelled_at = now()
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and ended_at is null and cancelled_at is null;
      delete from public.session_alert_outbox
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and processed_at is null;
      continue;
    end if;

    if vkind = 'package' then
      if left_n is not null and left_n = 0 then
        -- Bought again: a renewal that cleared after this window was opened.
        if exists (
          select 1
          from public.package_renewal_charges ch
          join public.package_end_schedules s
            on s.client_id = ch.client_id
           and s.plan_id = ch.plan_id
           and s.enrollment_start = ch.enrollment_start
          where ch.client_id = p_client
            and ch.plan_id = pid
            and ch.enrollment_start = start_on
            and ch.status = 'succeeded'
            and ch.confirmed_at is not null
            and ch.confirmed_at >= s.created_at
            and s.ended_at is null
            and s.cancelled_at is null
        ) then
          update public.package_end_schedules
             set cancelled_at = now(), suppress_until_restored = true
           where client_id = p_client and plan_id = pid and enrollment_start = start_on
             and ended_at is null and cancelled_at is null;
        else
          select max((b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0))) at time zone 'America/Los_Angeles')
            into last_future
          from public.bookings b
          where b.client_id = p_client
            and b.plan_id = pid
            and b.cancelled_at is null
            and coalesce(b.is_physical_assessment, false) = false
            and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
            and (b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0))) at time zone 'America/Los_Angeles' > now();

          select * into existing
          from public.package_end_schedules
          where client_id = p_client and plan_id = pid and enrollment_start = start_on;

          if not found or existing.ended_at is not null then
            if not found then
              computed := now() + interval '48 hours';
              if last_future is not null and last_future + interval '48 hours' > computed then
                computed := last_future + interval '48 hours';
              end if;
              insert into public.package_end_schedules (client_id, plan_id, enrollment_start, ends_at)
              values (p_client, pid, start_on, computed)
              on conflict (client_id, plan_id, enrollment_start) do nothing;
            end if;
          elsif existing.suppress_until_restored then
            null;
          elsif existing.cancelled_at is not null then
            computed := now() + interval '48 hours';
            if last_future is not null and last_future + interval '48 hours' > computed then
              computed := last_future + interval '48 hours';
            end if;
            update public.package_end_schedules
               set ends_at = computed, cancelled_at = null, suppress_until_restored = false, created_at = now()
             where client_id = p_client and plan_id = pid and enrollment_start = start_on
               and ended_at is null;
          else
            computed := existing.created_at + interval '48 hours';
            if last_future is not null and last_future + interval '48 hours' > computed then
              computed := last_future + interval '48 hours';
            end if;
            if computed is distinct from existing.ends_at then
              update public.package_end_schedules
                 set ends_at = computed
               where client_id = p_client and plan_id = pid and enrollment_start = start_on
                 and ended_at is null and cancelled_at is null;
            end if;
          end if;
        end if;
      else
        update public.package_end_schedules
           set cancelled_at = coalesce(cancelled_at, now()), suppress_until_restored = false
         where client_id = p_client and plan_id = pid and enrollment_start = start_on
           and ended_at is null
           and (cancelled_at is null or suppress_until_restored);
      end if;
    end if;

    skip_alert := false;
    if vkind = 'membership' then
      hf := null;
      hu := null;
      select h.held_from, h.held_until into hf, hu
      from public.client_plan_hold(p_client, pid) h;
      if paused and slot = pid then
        skip_alert := true;
      elsif hf is not null and today >= hf and today < hu then
        skip_alert := true;
      end if;
    end if;

    if left_n is null or left_n > 2 then
      want := null;
    elsif left_n = 0 then
      want := '0';
    else
      want := '2';
    end if;

    if vkind = 'package' then
      select count(*) into renewals
      from public.package_renewal_charges
      where client_id = p_client and plan_id = pid and enrollment_start = start_on and status = 'succeeded';
      cycle := to_char(start_on, 'YYYY-MM-DD') || ':' || renewals::text;
    else
      cycle := month;
      renewals := 0;
    end if;

    if skip_alert or want is null then
      delete from public.session_alert_outbox
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and processed_at is null;
    else
      delete from public.session_alert_outbox
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and processed_at is null;
      renewal_label := case
        when vkind = 'membership' then public.membership_refill_label(anchor, start_on, today)
        else null
      end;
      if want = '0' and vkind = 'package' then
        vtitle := 'Sessions used up';
        vbody := format('Your %s is used up. Renew now to keep booking.', plan_name);
      elsif want = '0' then
        vtitle := 'Sessions used up';
        vbody := format('You''ve used all your sessions this cycle. They refill on %s.', coalesce(renewal_label, 'your next renewal'));
      elsif vkind = 'membership' then
        vtitle := 'Sessions running low';
        vbody := format('You have %s session%s left on %s this cycle.', left_n, case when left_n = 1 then '' else 's' end, plan_name);
      else
        vtitle := 'Sessions running low';
        vbody := format('Your %s has %s session%s left. Renew now to keep your sessions going.', plan_name, left_n, case when left_n = 1 then '' else 's' end);
      end if;
      insert into public.session_alert_outbox (
        client_id, plan_id, enrollment_start, cycle_key, threshold, plan_kind,
        plan_name, remaining, renewal_label, title, body
      ) values (
        p_client, pid, start_on, cycle, want, vkind,
        plan_name, left_n, renewal_label, vtitle, vbody
      )
      on conflict (client_id, plan_id, cycle_key, threshold) do nothing;
    end if;

    -- Home cards. Packages at 2 keep the renewal card they already have.
    if want = '0' and vkind = 'package' and not skip_alert then
      notice_kind := 'package_used_up';
    elsif want = '0' and vkind = 'membership' and not skip_alert then
      notice_kind := 'membership_used_up';
    elsif want = '2' and vkind = 'membership' and not skip_alert then
      notice_kind := 'sessions_low';
    else
      notice_kind := null;
    end if;

    if notice_kind is not null then
      insert into public.client_notices (client_id, kind, plan_id, enrollment_start, title, body, cycle_key)
      values (p_client, notice_kind, pid, start_on, vtitle, vbody, cycle)
      on conflict (client_id, kind, plan_id, enrollment_start) do update
        set title = excluded.title,
            body = excluded.body,
            cycle_key = excluded.cycle_key,
            dismissed_at = case
              when public.client_notices.cycle_key is distinct from excluded.cycle_key then null
              else public.client_notices.dismissed_at
            end;
    end if;

    if want is distinct from '0' or skip_alert then
      update public.client_notices
         set dismissed_at = now()
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and kind in ('package_used_up', 'membership_used_up')
         and dismissed_at is null;
    end if;
    if want is distinct from '2' or vkind <> 'membership' or skip_alert then
      update public.client_notices
         set dismissed_at = now()
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and kind = 'sessions_low'
         and dismissed_at is null;
    end if;
    if want = '0' and vkind = 'package' and not skip_alert then
      update public.client_notices
         set dismissed_at = now()
       where client_id = p_client and plan_id = pid and enrollment_start = start_on
         and kind = 'package_full'
         and dismissed_at is null;
    end if;
  end loop;
end;
$$;

revoke all on function public.refresh_client_session_state(uuid) from public, anon, authenticated;
grant execute on function public.refresh_client_session_state(uuid) to service_role;

-- End packages whose 48 hours are up. Memberships are never ended.
-- Does not write a Stripe id and does not change a freeze.
create or replace function public.apply_due_package_ends()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  s record;
  kind text;
  bank text;
  remaining integer;
  n integer := 0;
  next_plans jsonb;
  slot text;
begin
  for s in
    select *
    from public.package_end_schedules
    where ended_at is null and cancelled_at is null and ends_at <= now()
  loop
    begin
      select coalesce(p.data->>'kind', '') into kind
      from public.membership_plans p where p.id = s.plan_id;
      if kind is distinct from 'package' then
        update public.package_end_schedules set cancelled_at = now()
         where client_id = s.client_id and plan_id = s.plan_id and enrollment_start = s.enrollment_start;
        continue;
      end if;

      select e->>'bankPaymentStatus' into bank
      from public.clients c
      cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
      where c.profile_id = s.client_id
        and e->>'planId' = s.plan_id
        and left(coalesce(e->>'startDate', ''), 10) = to_char(s.enrollment_start, 'YYYY-MM-DD')
        and coalesce(e->>'status', '') = 'active'
      limit 1;
      if lower(coalesce(bank, '')) = 'processing' then
        update public.package_end_schedules set cancelled_at = now()
         where client_id = s.client_id and plan_id = s.plan_id and enrollment_start = s.enrollment_start
           and ended_at is null;
        continue;
      end if;

      remaining := public.sessions_remaining(s.client_id, s.plan_id);
      if remaining is null or remaining > 0 then
        update public.package_end_schedules set cancelled_at = now()
         where client_id = s.client_id and plan_id = s.plan_id and enrollment_start = s.enrollment_start
           and ended_at is null and cancelled_at is null;
        continue;
      end if;

      select c.plans, c.membership_plan_id into next_plans, slot
      from public.clients c where c.profile_id = s.client_id;
      update public.clients
         set plans = public.mark_enrollment_ended(next_plans, s.plan_id, s.enrollment_start),
             membership_plan_id = case when membership_plan_id = s.plan_id then null else membership_plan_id end
       where profile_id = s.client_id;
      update public.package_end_schedules
         set ended_at = now()
       where client_id = s.client_id and plan_id = s.plan_id and enrollment_start = s.enrollment_start
         and ended_at is null;
      update public.client_notices
         set dismissed_at = now()
       where client_id = s.client_id
         and plan_id = s.plan_id
         and enrollment_start = s.enrollment_start
         and client_notices.kind = 'package_used_up'
         and dismissed_at is null;
      n := n + 1;
    exception when others then
      raise warning 'package end skipped: %', sqlerrm;
    end;
  end loop;
  return n;
end;
$$;

revoke all on function public.apply_due_package_ends() from public, anon, authenticated;
grant execute on function public.apply_due_package_ends() to service_role;

create or replace function public.scan_session_alerts()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  r record;
  ended integer;
begin
  for r in select profile_id from public.clients loop
    begin
      perform public.refresh_client_session_state(r.profile_id);
    exception when others then
      raise warning 'session scan skipped one client';
    end;
  end loop;
  ended := public.apply_due_package_ends();
  return ended;
end;
$$;

revoke all on function public.scan_session_alerts() from public, anon, authenticated;
grant execute on function public.scan_session_alerts() to service_role;

-- Staff save of the remaining-sessions number. A server update is not logged.
create or replace function public.log_plan_session_adjustments(p_old public.clients, p_new public.clients)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  month text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
  ids text[];
  pid text;
  old_elem jsonb;
  new_elem jsonb;
  plan jsonb;
  old_allow integer;
  new_allow integer;
  consumed integer;
  old_left integer;
  new_left integer;
  slot_old text;
  slot_new text;
begin
  if auth.uid() is null then
    return;
  end if;
  if p_old.plans is not distinct from p_new.plans
     and p_old.session_count_override is not distinct from p_new.session_count_override
     and p_old.session_count_override_month is not distinct from p_new.session_count_override_month then
    return;
  end if;

  select coalesce(array_agg(distinct e->>'planId'), '{}') into ids
  from (
    select e from jsonb_array_elements(coalesce(p_old.plans, '[]'::jsonb)) e
    union all
    select e from jsonb_array_elements(coalesce(p_new.plans, '[]'::jsonb)) e
  ) s
  where coalesce(e->>'planId', '') <> '';

  foreach pid in array ids loop
    select e into old_elem
    from jsonb_array_elements(coalesce(p_old.plans, '[]'::jsonb)) e
    where e->>'planId' = pid and coalesce(e->>'status', '') = 'active'
    limit 1;
    select e into new_elem
    from jsonb_array_elements(coalesce(p_new.plans, '[]'::jsonb)) e
    where e->>'planId' = pid and coalesce(e->>'status', '') = 'active'
    limit 1;
    if old_elem->>'maxSessionsOverride' is not distinct from new_elem->>'maxSessionsOverride'
       and old_elem->>'maxSessionsOverrideMonth' is not distinct from new_elem->>'maxSessionsOverrideMonth' then
      continue;
    end if;
    select data into plan from public.membership_plans where id = pid;
    if plan is null or coalesce(plan->>'kind', '') not in ('package', 'membership') then
      continue;
    end if;
    slot_old := p_old.membership_plan_id;
    slot_new := p_new.membership_plan_id;
    old_allow := public.enrollment_session_allowance(
      plan, old_elem, month,
      p_old.session_count_override, p_old.session_count_override_month,
      slot_old = pid and nullif(old_elem->>'maxSessionsOverride', '') is null
    );
    new_allow := public.enrollment_session_allowance(
      plan, new_elem, month,
      p_new.session_count_override, p_new.session_count_override_month,
      slot_new = pid and nullif(new_elem->>'maxSessionsOverride', '') is null
    );
    if old_allow is not distinct from new_allow then
      continue;
    end if;
    consumed := public.sessions_consumed(p_new.profile_id, pid);
    old_left := case when old_allow is null then null else greatest(old_allow - consumed, 0) end;
    new_left := case when new_allow is null then null else greatest(new_allow - consumed, 0) end;
    insert into public.plan_session_adjustments (client_id, plan_id, old_value, new_value, changed_by, note)
    values (p_new.profile_id, pid, old_left, new_left, auth.uid(), 'Remaining sessions');
  end loop;

  if p_old.session_count_override is distinct from p_new.session_count_override
     or p_old.session_count_override_month is distinct from p_new.session_count_override_month then
    pid := coalesce(p_new.membership_plan_id, p_old.membership_plan_id);
    if pid is not null then
      select e into new_elem
      from jsonb_array_elements(coalesce(p_new.plans, '[]'::jsonb)) e
      where e->>'planId' = pid and coalesce(e->>'status', '') = 'active'
      limit 1;
      if nullif(new_elem->>'maxSessionsOverride', '') is null then
        select data into plan from public.membership_plans where id = pid;
        if plan is not null and coalesce(plan->>'kind', '') in ('package', 'membership') then
          old_allow := public.enrollment_session_allowance(
            plan, new_elem, month, p_old.session_count_override, p_old.session_count_override_month, true
          );
          new_allow := public.enrollment_session_allowance(
            plan, new_elem, month, p_new.session_count_override, p_new.session_count_override_month, true
          );
          if old_allow is distinct from new_allow then
            consumed := public.sessions_consumed(p_new.profile_id, pid);
            insert into public.plan_session_adjustments (client_id, plan_id, old_value, new_value, changed_by, note)
            values (
              p_new.profile_id, pid,
              case when old_allow is null then null else greatest(old_allow - consumed, 0) end,
              case when new_allow is null then null else greatest(new_allow - consumed, 0) end,
              auth.uid(), 'Remaining sessions'
            );
          end if;
        end if;
      end if;
    end if;
  end if;
end;
$$;

revoke all on function public.log_plan_session_adjustments(public.clients, public.clients) from public, anon, authenticated;

create or replace function public.trg_clients_session_state()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  perform public.log_plan_session_adjustments(old, new);
  perform public.refresh_client_session_state(new.profile_id);
  return null;
end;
$$;

revoke all on function public.trg_clients_session_state() from public, anon, authenticated;

drop trigger if exists trg_clients_session_state on public.clients;
create trigger trg_clients_session_state
  after update of plans, session_count_override, session_count_override_month
  on public.clients
  for each row
  execute function public.trg_clients_session_state();

create or replace function public.trg_bookings_session_state()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  begin
    if tg_op = 'DELETE' then
      perform public.refresh_client_session_state(old.client_id);
      return null;
    end if;
    perform public.refresh_client_session_state(new.client_id);
    if tg_op = 'UPDATE' and old.client_id is distinct from new.client_id then
      perform public.refresh_client_session_state(old.client_id);
    end if;
  exception when others then
    -- A check-in or a booking must still save if the notice step fails.
    raise warning 'session refresh skipped: %', sqlerrm;
  end;
  return null;
end;
$$;

revoke all on function public.trg_bookings_session_state() from public, anon, authenticated;

drop trigger if exists trg_bookings_session_state on public.bookings;
create trigger trg_bookings_session_state
  after insert or delete or update of attendance_status, cancelled_at, plan_id, date, slot_min
  on public.bookings
  for each row
  execute function public.trg_bookings_session_state();

-- "December 13, 2026 at 3:45 PM", Pacific. Empty when nothing is scheduled.
create or replace function public.package_end_label(p_client uuid, p_plan text)
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  at timestamptz;
begin
  if auth.uid() is null or not public.is_owner() then
    return null;
  end if;
  select s.ends_at into at
  from public.package_end_schedules s
  where s.client_id = p_client
    and s.plan_id = p_plan
    and s.ended_at is null
    and s.cancelled_at is null
  order by s.ends_at
  limit 1;
  if at is null then
    return null;
  end if;
  return to_char(at at time zone 'America/Los_Angeles', 'FMMonth FMDD, YYYY')
    || ' at '
    || to_char(at at time zone 'America/Los_Angeles', 'FMHH12:MI AM');
end;
$$;

revoke all on function public.package_end_label(uuid, text) from public, anon, authenticated;
grant execute on function public.package_end_label(uuid, text) to authenticated;

create or replace function public.latest_plan_session_adjustment(p_client uuid, p_plan text)
returns table (staff_name text, changed_label text)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if auth.uid() is null or not public.is_owner() then
    return;
  end if;
  return query
  select coalesce(nullif(btrim(p.name), ''), 'Staff')::text,
         (to_char(a.changed_at at time zone 'America/Los_Angeles', 'FMMonth FMDD, YYYY')
           || ' at '
           || to_char(a.changed_at at time zone 'America/Los_Angeles', 'FMHH12:MI AM'))::text
  from public.plan_session_adjustments a
  left join public.profiles p on p.id = a.changed_by
  where a.client_id = p_client and a.plan_id = p_plan
  order by a.changed_at desc
  limit 1;
end;
$$;

revoke all on function public.latest_plan_session_adjustment(uuid, text) from public, anon, authenticated;
grant execute on function public.latest_plan_session_adjustment(uuid, text) to authenticated;

create or replace function public.dismiss_session_notice(p_plan text, p_start date, p_kind text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'Not signed in.';
  end if;
  if p_kind not in ('package_used_up', 'membership_used_up', 'sessions_low') then
    raise exception 'Unknown reminder.';
  end if;
  update public.client_notices
     set dismissed_at = now()
   where client_id = me
     and plan_id = p_plan
     and enrollment_start = p_start
     and kind = p_kind
     and dismissed_at is null;
end;
$$;

revoke all on function public.dismiss_session_notice(text, date, text) from public, anon, authenticated;
grant execute on function public.dismiss_session_notice(text, date, text) to authenticated;

-- An ended package grants no sessions. A membership is unchanged.
-- Same allowance as the freeze migration, plus that one stop.
create or replace function public.client_plan_allowance(p_client uuid, p_plan text)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  plan jsonb;
  kind text;
  base integer;
  limited boolean;
  enrollment jsonb;
  override integer;
  override_month text;
  slot text;
  month text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
  today date := timezone('America/Los_Angeles', now())::date;
  rollover integer := 0;
  h_held integer;
  h_from date;
  h_until date;
begin
  if p_plan is null or p_plan like 'single:%' then
    return null;
  end if;
  select data into plan from public.membership_plans where id = p_plan;
  if plan is null then
    return null;
  end if;
  kind := coalesce(plan->>'kind', '');
  if kind in ('program', 'nutritionProgram') then
    return null;
  end if;
  base := coalesce((plan->>'maxSessions')::int, 0);
  limited := base > 0;

  select e into enrollment
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active'
  limit 1;

  if enrollment is null and kind = 'package' then
    if exists (
      select 1
      from public.clients c
      cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
      where c.profile_id = p_client
        and e->>'planId' = p_plan
        and coalesce(e->>'status', '') = 'ended'
    ) then
      return 0;
    end if;
  end if;

  if kind = 'membership'
     and enrollment is not null
     and enrollment->>'rolloverMonth' = month then
    rollover := greatest(coalesce((enrollment->>'rolloverSessions')::int, 0), 0);
  end if;

  if enrollment is not null
     and nullif(enrollment->>'maxSessionsOverride', '') is not null then
    override := (enrollment->>'maxSessionsOverride')::int;
    override_month := nullif(enrollment->>'maxSessionsOverrideMonth', '');
    if not (kind = 'membership' and override_month is not null and override_month <> month) then
      base := greatest(override, 0);
      limited := true;
    end if;
  else
    select c.session_count_override, nullif(c.session_count_override_month, ''), c.membership_plan_id
      into override, override_month, slot
    from public.clients c
    where c.profile_id = p_client;
    if override is not null and slot = p_plan then
      if not (kind = 'membership' and override_month is not null and override_month <> month) then
        base := greatest(override, 0);
        limited := true;
      end if;
    end if;
  end if;

  if kind = 'membership' and limited then
    select h.held, h.held_from, h.held_until into h_held, h_from, h_until
    from public.client_plan_hold(p_client, p_plan) h;
    if h_from is not null and today >= h_from and today < h_until then
      return greatest(h_held, 0) + rollover;
    end if;
  end if;

  base := base + rollover;
  if rollover > 0 then
    limited := true;
  end if;
  if not limited then
    return null;
  end if;
  return greatest(base, 0);
end;
$$;

revoke all on function public.client_plan_allowance(uuid, text) from public, anon, authenticated;
grant execute on function public.client_plan_allowance(uuid, text) to authenticated, service_role;

-- Branded emails, when the automation-email table is already there.
do $$
begin
  if exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'email_templates' and column_name = 'key'
     )
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'email_templates' and column_name = 'subject'
     )
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'email_templates' and column_name = 'body'
     )
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'email_templates' and column_name = 'enabled'
     )
     and exists (
       select 1 from information_schema.columns
       where table_schema = 'public' and table_name = 'email_templates' and column_name = 'name'
     ) then
    begin
      insert into public.email_templates (key, name, subject, body, enabled)
      select v.key, v.name, v.subject, v.body, true
      from (values
        ('sessions_low', 'Sessions running low', '{{sessions_left}} sessions left on {{plan_name}}',
          E'Hi {{client_first_name}},\n\n{{message}}\n'),
        ('sessions_low_membership', 'Membership sessions running low', '{{sessions_left}} sessions left on {{plan_name}}',
          E'Hi {{client_first_name}},\n\n{{message}}\n'),
        ('package_used_up', 'Package used up', 'Your {{plan_name}} is used up',
          E'Hi {{client_first_name}},\n\n{{message}}\n'),
        ('membership_used_up', 'Membership sessions used up', 'Your sessions refill on {{renewal_date}}',
          E'Hi {{client_first_name}},\n\n{{message}}\n')
      ) as v(key, name, subject, body)
      where not exists (select 1 from public.email_templates t where t.key = v.key);
    exception when others then
      raise notice 'session email templates were not added: %', sqlerrm;
    end;
  end if;
end $$;

-- Hourly. Sends only after session-low-alerts is deployed.
do $$
declare
  existing bigint;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    select jobid into existing from cron.job where jobname = 'session-low-alerts';
    if existing is null then
      perform cron.schedule(
        'session-low-alerts',
        '7 * * * *',
        $cron$
        select net.http_post(
          url := 'https://rivhgutksyddeckieknc.supabase.co/functions/v1/session-low-alerts',
          headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-cron-secret', (select public.cron_vault_secret())
          ),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        );
        $cron$
      );
    end if;
  else
    raise notice 'pg_cron or pg_net is not enabled, so session-low-alerts was not scheduled.';
  end if;
end $$;

notify pgrst, 'reload schema';
