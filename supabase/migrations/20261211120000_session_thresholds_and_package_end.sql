-- Session thresholds, package end, and the remaining-sessions log.
--
-- DO NOT APPLY until the owner says so. Take a backup first.
-- This file does not call Stripe, does not charge a fee, and does not
-- send email, push, or text by itself. The hourly job and the database
-- wake call session-threshold-alerts, which is what sends. Deploy that
-- function before applying this if the messages should go out with the
-- first run. Applying this starts the hourly job. A package already at
-- 0 is given 48 hours from that first run (or 48 hours after its last
-- future session), then it ends. It is not deleted.
--
-- Remaining sessions = the allowance minus check-ins and no-shows.
-- Booking does not lower it. Cancelling puts it back. A package counts
-- sessions on or after its current start date, so buying it again starts
-- over. A membership counts the current Pacific month.
--
-- At 2 left, and at 0, the client, the owner, and the coach of the next
-- session (or the most recent session) are told once per plan per cycle.
-- A membership is never ended at 0. A bank payment still marked
-- processing is never ended. Freeze columns are not written.
--
-- Safe to run more than once. Nothing is dropped.

-- ---------------------------------------------------------------------------
-- Log of staff edits to the remaining-sessions allowance.
-- ---------------------------------------------------------------------------

create table if not exists public.plan_session_adjustments (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  old_value integer,
  new_value integer,
  changed_by uuid references public.profiles (id) on delete set null,
  changed_at timestamptz not null default now(),
  note text,
  constraint plan_session_adjustments_plan_len check (char_length(plan_id) between 1 and 200)
);

comment on table public.plan_session_adjustments is
  'Staff edits to the session allowance stored on a client plan. Owner read only. No email, phone, or bank details.';

create index if not exists plan_session_adjustments_latest
  on public.plan_session_adjustments (client_id, plan_id, changed_at desc);

alter table public.plan_session_adjustments enable row level security;

revoke all on table public.plan_session_adjustments from public, anon, authenticated;
revoke maintain on table public.plan_session_adjustments from public, anon, authenticated;
grant select on table public.plan_session_adjustments to authenticated;
grant all on table public.plan_session_adjustments to service_role;

drop policy if exists plan_session_adjustments_owner_select on public.plan_session_adjustments;
create policy plan_session_adjustments_owner_select
  on public.plan_session_adjustments
  for select
  to authenticated
  using (public.is_owner());

create or replace function public.log_plan_session_adjustment()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  actor uuid := auth.uid();
  pid text;
  old_e jsonb;
  new_e jsonb;
  old_raw text;
  new_raw text;
  old_n integer;
  new_n integer;
begin
  if actor is null or tg_op <> 'UPDATE' then
    return new;
  end if;
  if new.plans is not distinct from old.plans then
    return new;
  end if;

  for pid in
    select distinct coalesce(e->>'planId', '')
    from (
      select jsonb_array_elements(coalesce(old.plans, '[]'::jsonb)) as e
      union
      select jsonb_array_elements(coalesce(new.plans, '[]'::jsonb)) as e
    ) s
    where coalesce(e->>'planId', '') <> ''
  loop
    old_e := null;
    new_e := null;
    select e into old_e
    from jsonb_array_elements(coalesce(old.plans, '[]'::jsonb)) e
    where e->>'planId' = pid and coalesce(e->>'status', '') = 'active'
    limit 1;
    select e into new_e
    from jsonb_array_elements(coalesce(new.plans, '[]'::jsonb)) e
    where e->>'planId' = pid and coalesce(e->>'status', '') = 'active'
    limit 1;

    old_raw := nullif(old_e->>'maxSessionsOverride', '');
    new_raw := nullif(new_e->>'maxSessionsOverride', '');
    if old_raw is not distinct from new_raw then
      continue;
    end if;
    old_n := case when old_raw ~ '^-?[0-9]+$' then old_raw::integer else null end;
    new_n := case when new_raw ~ '^-?[0-9]+$' then new_raw::integer else null end;
    insert into public.plan_session_adjustments (
      client_id, plan_id, old_value, new_value, changed_by, changed_at, note
    ) values (
      new.profile_id, pid, old_n, new_n, actor, now(), 'remaining sessions'
    );
  end loop;
  return new;
end;
$$;

revoke all on function public.log_plan_session_adjustment() from public, anon, authenticated;

drop trigger if exists trg_log_plan_session_adjustment on public.clients;
create trigger trg_log_plan_session_adjustment
  after update of plans on public.clients
  for each row
  execute function public.log_plan_session_adjustment();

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
  select
    coalesce(nullif(btrim(p.name), ''), 'a staff member')::text,
    to_char(timezone('America/Los_Angeles', a.changed_at), 'Mon FMDD, YYYY')::text
  from public.plan_session_adjustments a
  left join public.profiles p on p.id = a.changed_by
  where a.client_id = p_client
    and a.plan_id = p_plan
  order by a.changed_at desc
  limit 1;
end;
$$;

revoke all on function public.latest_plan_session_adjustment(uuid, text) from public, anon, authenticated;
grant execute on function public.latest_plan_session_adjustment(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Package end clock, and the queue the sender drains.
-- ---------------------------------------------------------------------------

create table if not exists public.package_runouts (
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  enrollment_start date not null,
  zero_at timestamptz not null,
  ends_at timestamptz not null,
  ended_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (client_id, plan_id, enrollment_start)
);

comment on table public.package_runouts is
  'When a used-up package leaves the active profile. The plan row is kept with status ended. No email, phone, or bank details.';

alter table public.package_runouts enable row level security;

revoke all on table public.package_runouts from public, anon, authenticated;
revoke maintain on table public.package_runouts from public, anon, authenticated;
grant all on table public.package_runouts to service_role;

create table if not exists public.session_threshold_queue (
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  remaining integer not null,
  enqueued_at timestamptz not null default now(),
  primary key (client_id, plan_id)
);

comment on table public.session_threshold_queue is
  'Plans waiting for a 2-left or used-up notice. The sender removes a row after it claims the notice.';

alter table public.session_threshold_queue enable row level security;

revoke all on table public.session_threshold_queue from public, anon, authenticated;
revoke maintain on table public.session_threshold_queue from public, anon, authenticated;
grant all on table public.session_threshold_queue to service_role;

-- Home-card kinds for a used-up package and a used-up membership cycle.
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
    'membership_used_up'
  ));

create or replace function public.dismiss_package_renewal(
  p_plan text,
  p_start date,
  p_kind text
)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  me uuid := auth.uid();
  lose boolean;
begin
  if me is null then
    raise exception 'Not signed in.';
  end if;
  if p_kind not in ('package_discount', 'package_full', 'package_used_up', 'membership_used_up') then
    raise exception 'Unknown reminder.';
  end if;
  if p_plan is null or btrim(p_plan) = '' or p_start is null then
    raise exception 'That package was not found.';
  end if;
  lose := p_kind = 'package_discount';

  insert into public.client_notices (
    client_id, kind, plan_id, enrollment_start, title, body, forfeited, dismissed_at
  ) values (
    me,
    p_kind,
    p_plan,
    p_start,
    case
      when p_kind = 'package_used_up' then 'Used up'
      when p_kind = 'membership_used_up' then 'Sessions used up'
      when lose then 'Renew now at 5% off'
      else 'Renew now'
    end,
    case
      when lose then 'The renewal discount on this package has been given up.'
      when p_kind = 'package_used_up' then 'Renewal reminder closed.'
      when p_kind = 'membership_used_up' then 'Reminder closed.'
      else 'Renewal reminder closed.'
    end,
    lose,
    now()
  )
  on conflict (client_id, kind, plan_id, enrollment_start) do update set
    dismissed_at = now(),
    forfeited = client_notices.forfeited or excluded.forfeited;
end;
$$;

revoke all on function public.dismiss_package_renewal(text, date, text) from public, anon;
grant execute on function public.dismiss_package_renewal(text, date, text) to authenticated;

-- Allowance minus check-ins and no-shows. Null means the plan is unlimited.
-- A package ignores sessions from before the current enrollment start.
create or replace function public.client_sessions_remaining(p_client uuid, p_plan text)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  allowance integer;
  kind text;
  start_on date;
  month text := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
  today date := timezone('America/Los_Angeles', now())::date;
  h_from date;
  h_until date;
  in_hold boolean := false;
  used integer;
begin
  if p_plan is null or p_plan like 'single:%' then
    return null;
  end if;
  allowance := public.client_plan_allowance(p_client, p_plan);
  if allowance is null then
    return null;
  end if;

  select coalesce(data->>'kind', '') into kind
  from public.membership_plans where id = p_plan;

  select left(e->>'startDate', 10)::date into start_on
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active'
    and e->>'startDate' ~ '^\d{4}-\d{2}-\d{2}'
  limit 1;

  if kind = 'membership' then
    select h.held_from, h.held_until into h_from, h_until
    from public.client_plan_hold(p_client, p_plan) h;
    in_hold := h_from is not null and today >= h_from and today < h_until;
  end if;

  select count(*) into used
  from public.bookings b
  where b.client_id = p_client
    and b.cancelled_at is null
    and coalesce(b.is_physical_assessment, false) = false
    and b.attendance_status in ('checked-in', 'no-show')
    and coalesce(b.plan_id, '') not like 'single:%'
    and b.plan_id = p_plan
    and (
      kind is distinct from 'package'
      or start_on is null
      or b.date >= start_on
    )
    and (
      kind is distinct from 'membership'
      or (in_hold and b.date >= h_from and b.date < h_until)
      or (
        not in_hold
        and to_char(b.date, 'YYYY-MM') = month
        and not (h_from is not null and b.date >= h_from and b.date < h_until)
      )
    );
  return greatest(allowance - coalesce(used, 0), 0);
end;
$$;

revoke all on function public.client_sessions_remaining(uuid, text) from public, anon, authenticated;
grant execute on function public.client_sessions_remaining(uuid, text) to service_role;

-- "March 1, 2027". Billing day when one is saved, otherwise the 1st.
create or replace function public.next_session_refill_label(p_anchor integer)
returns text
language plpgsql
stable
set search_path to 'public'
as $$
declare
  today date := timezone('America/Los_Angeles', now())::date;
  anchor integer := case when p_anchor between 1 and 28 then p_anchor else null end;
  target date;
  next_month date;
begin
  if anchor is null then
    target := (date_trunc('month', today) + interval '1 month')::date;
  elsif extract(day from today)::integer < anchor then
    target := make_date(extract(year from today)::integer, extract(month from today)::integer, anchor);
  else
    next_month := (date_trunc('month', today) + interval '1 month')::date;
    target := make_date(extract(year from next_month)::integer, extract(month from next_month)::integer, anchor);
  end if;
  return btrim(to_char(target, 'FMMonth FMDD, YYYY'));
end;
$$;

revoke all on function public.next_session_refill_label(integer) from public, anon, authenticated;
grant execute on function public.next_session_refill_label(integer) to service_role;

create or replace function public.session_threshold_wake()
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_net') then
    perform net.http_post(
      url := 'https://rivhgutksyddeckieknc.supabase.co/functions/v1/session-threshold-alerts',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cron-secret', (select public.cron_vault_secret())
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 5000
    );
  end if;
exception when others then
  raise warning 'session threshold wake skipped: %', sqlerrm;
end;
$$;

revoke all on function public.session_threshold_wake() from public, anon, authenticated;
grant execute on function public.session_threshold_wake() to service_role;

-- Writes the end clock, or cancels it, and queues a notice when the count
-- is 2 or 0. Memberships are never ended. A processing bank payment is
-- never ended. Stripe columns are not written.
create or replace function public.refresh_client_plan_sessions(p_client uuid, p_plan text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  kind text;
  enrollment jsonb;
  start_text text;
  start_on date;
  bank boolean := false;
  remaining integer;
  runout public.package_runouts%rowtype;
  zero_at timestamptz;
  future_at timestamptz;
  ends_at timestamptz;
  label text;
  plans jsonb;
  next_plans jsonb;
  queued boolean := false;
begin
  if current_setting('ofm.session_refresh', true) = '1' then
    return;
  end if;
  if p_client is null or p_plan is null or btrim(p_plan) = '' or p_plan like 'single:%' then
    return;
  end if;

  select coalesce(data->>'kind', '') into kind
  from public.membership_plans where id = p_plan;
  if kind is null or kind not in ('package', 'membership') then
    delete from public.session_threshold_queue where client_id = p_client and plan_id = p_plan;
    return;
  end if;

  select e into enrollment
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active'
  limit 1;

  if enrollment is null then
    update public.package_runouts
       set cancelled_at = now()
     where client_id = p_client
       and plan_id = p_plan
       and ended_at is null
       and cancelled_at is null;
    delete from public.session_threshold_queue where client_id = p_client and plan_id = p_plan;
    return;
  end if;

  start_text := left(coalesce(enrollment->>'startDate', ''), 10);
  if start_text ~ '^\d{4}-\d{2}-\d{2}$' then
    start_on := start_text::date;
  else
    start_on := timezone('America/Los_Angeles', now())::date;
    start_text := to_char(start_on, 'YYYY-MM-DD');
  end if;

  bank := coalesce(enrollment->>'bankPaymentStatus', '') = 'processing';
  if not bank and to_regclass('public.plan_payment_grants') is not null then
    execute
      'select exists (select 1 from public.plan_payment_grants g where g.profile_id = $1 and g.plan_id = $2 and g.status = ''processing'')'
      into bank
      using p_client, p_plan;
  end if;

  remaining := public.client_sessions_remaining(p_client, p_plan);

  if kind <> 'package' or bank or remaining is null or remaining > 0 then
    update public.package_runouts
       set cancelled_at = now()
     where client_id = p_client
       and plan_id = p_plan
       and enrollment_start = start_on
       and ended_at is null
       and cancelled_at is null;

    if enrollment ? 'packageEndsAt' or enrollment ? 'packageEndsLabel' then
      select c.plans into plans from public.clients c where c.profile_id = p_client;
      select coalesce(jsonb_agg(
        case
          when elem->>'planId' = p_plan and coalesce(elem->>'status', '') = 'active'
            then elem - 'packageEndsAt' - 'packageEndsLabel'
          else elem
        end
      ), '[]'::jsonb) into next_plans
      from jsonb_array_elements(coalesce(plans, '[]'::jsonb)) elem;

      perform set_config('ofm.session_refresh', '1', true);
      update public.clients set plans = next_plans where profile_id = p_client;
      perform set_config('ofm.session_refresh', '', true);
    end if;
  else
    select * into runout
    from public.package_runouts
    where client_id = p_client and plan_id = p_plan and enrollment_start = start_on
    for update;

    if runout.client_id is not null and runout.ended_at is not null then
      delete from public.session_threshold_queue
       where client_id = p_client and plan_id = p_plan;
      return;
    elsif runout.client_id is not null and runout.cancelled_at is null then
      zero_at := runout.zero_at;
    else
      zero_at := now();
    end if;

    select max(public.session_fee_starts_at(b.date, b.slot_min)) into future_at
    from public.bookings b
    where b.client_id = p_client
      and b.plan_id = p_plan
      and b.cancelled_at is null
      and coalesce(b.is_physical_assessment, false) = false
      and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
      and (start_on is null or b.date >= start_on)
      and public.session_fee_starts_at(b.date, b.slot_min) > now();

    ends_at := coalesce(future_at, zero_at) + interval '48 hours';
    label := btrim(to_char(timezone('America/Los_Angeles', ends_at), 'Dy, Mon FMDD, FMHH12:MI AM'));

    insert into public.package_runouts (client_id, plan_id, enrollment_start, zero_at, ends_at, ended_at, cancelled_at)
    values (p_client, p_plan, start_on, zero_at, ends_at, null, null)
    on conflict (client_id, plan_id, enrollment_start) do update set
      zero_at = excluded.zero_at,
      ends_at = excluded.ends_at,
      ended_at = null,
      cancelled_at = null;

    if ends_at <= now() then
      update public.package_runouts
         set ended_at = now()
       where client_id = p_client and plan_id = p_plan and enrollment_start = start_on;

      select c.plans into plans from public.clients c where c.profile_id = p_client;
      select coalesce(jsonb_agg(
        case
          when elem->>'planId' = p_plan
           and coalesce(elem->>'status', '') = 'active'
           and left(coalesce(elem->>'startDate', ''), 10) = start_text
            then (elem - 'packageEndsAt' - 'packageEndsLabel')
                 || jsonb_build_object('status', 'ended', 'endedAt', now())
          else elem
        end
      ), '[]'::jsonb) into next_plans
      from jsonb_array_elements(coalesce(plans, '[]'::jsonb)) elem;

      perform set_config('ofm.session_refresh', '1', true);
      update public.clients
         set plans = next_plans,
             membership_plan_id = case
               when membership_plan_id = p_plan then null
               else membership_plan_id
             end
       where profile_id = p_client;
      perform set_config('ofm.session_refresh', '', true);
    else
      select c.plans into plans from public.clients c where c.profile_id = p_client;
      select coalesce(jsonb_agg(
        case
          when elem->>'planId' = p_plan
           and coalesce(elem->>'status', '') = 'active'
           and left(coalesce(elem->>'startDate', ''), 10) = start_text
            then elem || jsonb_build_object('packageEndsAt', ends_at, 'packageEndsLabel', label)
          else elem
        end
      ), '[]'::jsonb) into next_plans
      from jsonb_array_elements(coalesce(plans, '[]'::jsonb)) elem;

      if next_plans is distinct from plans then
        perform set_config('ofm.session_refresh', '1', true);
        update public.clients set plans = next_plans where profile_id = p_client;
        perform set_config('ofm.session_refresh', '', true);
      end if;
    end if;
  end if;

  if remaining is not null and remaining <= 2 and not bank and kind in ('package', 'membership') then
    with up as (
      insert into public.session_threshold_queue (client_id, plan_id, remaining, enqueued_at)
      values (p_client, p_plan, remaining, now())
      on conflict (client_id, plan_id) do update
        set remaining = excluded.remaining,
            enqueued_at = now()
        where public.session_threshold_queue.remaining is distinct from excluded.remaining
      returning 1
    )
    select exists (select 1 from up) into queued;
    if queued then
      perform public.session_threshold_wake();
    end if;
  else
    delete from public.session_threshold_queue where client_id = p_client and plan_id = p_plan;
  end if;
end;
$$;

revoke all on function public.refresh_client_plan_sessions(uuid, text) from public, anon, authenticated;
grant execute on function public.refresh_client_plan_sessions(uuid, text) to service_role;

create or replace function public.scan_session_thresholds()
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  rec record;
  n integer := 0;
begin
  if auth.role() is distinct from 'service_role' and session_user is distinct from 'postgres' then
    if auth.uid() is not null then
      raise exception 'Not allowed.';
    end if;
  end if;
  for rec in
    select c.profile_id as client_id, e->>'planId' as plan_id
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where coalesce(e->>'status', '') = 'active'
      and coalesce(e->>'planId', '') <> ''
  loop
    perform public.refresh_client_plan_sessions(rec.client_id, rec.plan_id);
    n := n + 1;
  end loop;
  return n;
end;
$$;

revoke all on function public.scan_session_thresholds() from public, anon, authenticated;
grant execute on function public.scan_session_thresholds() to service_role;

-- Claims one notice per plan, per threshold, per cycle. Returns the people
-- who still need a push. Does not return an email address or a phone number.
create or replace function public.session_threshold_take(p_limit integer default 50)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  lim integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  scanned integer;
  rec record;
  kind text;
  start_text text;
  month_key text;
  cycle text;
  ref text;
  anchor integer;
  refill text;
  plan_name text;
  client_name text;
  first_name text;
  opt_out boolean;
  coach uuid;
  threshold integer;
  silence integer;
  notify_client boolean;
  staff jsonb;
  owner_id uuid;
  inserted boolean;
  deliveries jsonb := '[]'::jsonb;
  item jsonb;
begin
  if auth.role() is distinct from 'service_role' and session_user is distinct from 'postgres' then
    raise exception 'Not allowed.';
  end if;

  scanned := public.scan_session_thresholds();

  for rec in
    select q.client_id, q.plan_id, q.remaining
    from public.session_threshold_queue q
    order by q.enqueued_at
    limit lim
  loop
    select coalesce(m.data->>'kind', ''), coalesce(m.data->>'name', '')
      into kind, plan_name
    from public.membership_plans m
    where m.id = rec.plan_id;

    select left(e->>'startDate', 10) into start_text
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = rec.client_id
      and e->>'planId' = rec.plan_id
      and coalesce(e->>'status', '') = 'active'
    limit 1;

    if start_text is null or kind not in ('package', 'membership') then
      delete from public.session_threshold_queue
      where client_id = rec.client_id and plan_id = rec.plan_id;
      continue;
    end if;

    month_key := to_char(timezone('America/Los_Angeles', now()), 'YYYY-MM');
    if kind = 'membership' then
      cycle := 'm:' || month_key;
    else
      cycle := 'p:' || start_text;
    end if;
    ref := rec.plan_id || ':' || cycle;

    select c.billing_anchor_day, coalesce(c.marketing_opt_out, false)
      into anchor, opt_out
    from public.clients c
    where c.profile_id = rec.client_id;
    refill := public.next_session_refill_label(anchor);

    select coalesce(nullif(btrim(p.name), ''), 'A client') into client_name
    from public.profiles p where p.id = rec.client_id;
    first_name := split_part(client_name, ' ', 1);

    -- Next session's coach, otherwise the most recent session's coach.
    select b.trainer_id into coach
    from public.bookings b
    join public.profiles coach_profile on coach_profile.id = b.trainer_id
    where b.client_id = rec.client_id
      and b.cancelled_at is null
      and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
      and coach_profile.deleted_at is null
      and coach_profile.role = 'coach'
      and public.session_fee_starts_at(b.date, b.slot_min) >= now()
    order by b.date, b.slot_min
    limit 1;
    if coach is null then
      select b.trainer_id into coach
      from public.bookings b
      join public.profiles coach_profile on coach_profile.id = b.trainer_id
      where b.client_id = rec.client_id
        and b.cancelled_at is null
        and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
        and coach_profile.deleted_at is null
        and coach_profile.role = 'coach'
        and public.session_fee_starts_at(b.date, b.slot_min) < now()
      order by b.date desc, b.slot_min desc
      limit 1;
    end if;

    if rec.remaining <= 0 then
      threshold := 0;
      silence := 2;
    elsif rec.remaining <= 2 then
      threshold := 2;
      silence := null;
    else
      delete from public.session_threshold_queue
      where client_id = rec.client_id and plan_id = rec.plan_id;
      continue;
    end if;

    if silence is not null then
      insert into public.client_event_alerts (kind, ref, recipient_id, caller_id)
      values ('sessions-' || silence::text, ref, rec.client_id, rec.client_id)
      on conflict (kind, ref, recipient_id) do nothing;
    end if;

    notify_client := false;
    inserted := false;
    insert into public.client_event_alerts (kind, ref, recipient_id, caller_id)
    values ('sessions-' || threshold::text, ref, rec.client_id, rec.client_id)
    on conflict (kind, ref, recipient_id) do nothing
    returning true into inserted;
    if inserted then
      notify_client := true;
    end if;

    staff := '[]'::jsonb;
    if notify_client or not exists (
      select 1 from public.client_event_alerts a
      where a.kind = 'sessions-' || threshold::text
        and a.ref = ref
        and a.caller_id = rec.client_id
        and a.recipient_id <> rec.client_id
    ) then
      for owner_id in
        select p.id from public.profiles p
        where p.role = 'owner' and p.deleted_at is null
      loop
        inserted := false;
        insert into public.client_event_alerts (kind, ref, recipient_id, caller_id)
        values ('sessions-' || threshold::text, ref, owner_id, rec.client_id)
        on conflict (kind, ref, recipient_id) do nothing
        returning true into inserted;
        if inserted then
          staff := staff || jsonb_build_array(jsonb_build_object('id', owner_id, 'role', 'owner'));
        end if;
      end loop;
      if coach is not null then
        inserted := false;
        insert into public.client_event_alerts (kind, ref, recipient_id, caller_id)
        values ('sessions-' || threshold::text, ref, coach, rec.client_id)
        on conflict (kind, ref, recipient_id) do nothing
        returning true into inserted;
        if inserted then
          staff := staff || jsonb_build_array(jsonb_build_object('id', coach, 'role', 'coach'));
        end if;
      end if;
    end if;

    if notify_client or jsonb_array_length(staff) > 0 then
      item := jsonb_build_object(
        'clientId', rec.client_id,
        'planId', rec.plan_id,
        'planName', plan_name,
        'kind', kind,
        'threshold', threshold,
        'remaining', rec.remaining,
        'cycleKey', cycle,
        'enrollmentStart', case when kind = 'membership' then month_key || '-01' else start_text end,
        'refillLabel', refill,
        'clientName', client_name,
        'clientFirst', first_name,
        'notifyClient', notify_client,
        'emailOptOut', coalesce(opt_out, false),
        'staff', staff
      );
      deliveries := deliveries || jsonb_build_array(item);
    end if;

    delete from public.session_threshold_queue
    where client_id = rec.client_id and plan_id = rec.plan_id;
  end loop;

  return jsonb_build_object('scanned', scanned, 'deliveries', deliveries);
end;
$$;

revoke all on function public.session_threshold_take(integer) from public, anon, authenticated;
grant execute on function public.session_threshold_take(integer) to service_role;

create or replace function public.session_threshold_on_booking()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  pid text;
  cid uuid;
begin
  if current_setting('ofm.session_refresh', true) = '1' then
    return coalesce(new, old);
  end if;
  begin
    if tg_op = 'DELETE' then
      cid := old.client_id;
      pid := old.plan_id;
    else
      cid := new.client_id;
      pid := new.plan_id;
    end if;
    if pid is not null and pid not like 'single:%' then
      perform public.refresh_client_plan_sessions(cid, pid);
    end if;
    if tg_op = 'UPDATE'
       and old.plan_id is not null
       and old.plan_id is distinct from new.plan_id
       and old.plan_id not like 'single:%' then
      perform public.refresh_client_plan_sessions(old.client_id, old.plan_id);
    end if;
  exception when others then
    raise warning 'session threshold refresh skipped: %', sqlerrm;
  end;
  return coalesce(new, old);
end;
$$;

revoke all on function public.session_threshold_on_booking() from public, anon, authenticated;

drop trigger if exists trg_session_threshold_booking on public.bookings;
create trigger trg_session_threshold_booking
  after insert or delete or update of attendance_status, cancelled_at, plan_id, date, slot_min
  on public.bookings
  for each row
  execute function public.session_threshold_on_booking();

create or replace function public.session_threshold_on_client()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  pid text;
begin
  if current_setting('ofm.session_refresh', true) = '1' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.plans is not distinct from old.plans
     and new.session_count_override is not distinct from old.session_count_override
     and new.session_count_override_month is not distinct from old.session_count_override_month then
    return new;
  end if;
  begin
    for pid in
      select distinct e->>'planId'
      from jsonb_array_elements(coalesce(new.plans, '[]'::jsonb)) e
      where coalesce(e->>'planId', '') <> ''
    loop
      perform public.refresh_client_plan_sessions(new.profile_id, pid);
    end loop;
    if tg_op = 'UPDATE' then
      for pid in
        select distinct e->>'planId'
        from jsonb_array_elements(coalesce(old.plans, '[]'::jsonb)) e
        where coalesce(e->>'planId', '') <> ''
          and not exists (
            select 1
            from jsonb_array_elements(coalesce(new.plans, '[]'::jsonb)) n
            where n->>'planId' = e->>'planId'
          )
      loop
        perform public.refresh_client_plan_sessions(new.profile_id, pid);
      end loop;
    end if;
  exception when others then
    raise warning 'session threshold refresh skipped: %', sqlerrm;
  end;
  return new;
end;
$$;

revoke all on function public.session_threshold_on_client() from public, anon, authenticated;

drop trigger if exists trg_session_threshold_client on public.clients;
create trigger trg_session_threshold_client
  after update of plans, session_count_override, session_count_override_month
  on public.clients
  for each row
  execute function public.session_threshold_on_client();

-- Default wording for the automation emails. The owner can edit these in
-- Customize Platform. Skipped when the table is not there yet.
do $$
begin
  if to_regclass('public.email_templates') is null then
    raise notice 'email_templates is not in this database yet, so the session emails were not added.';
    return;
  end if;
  insert into public.email_templates
    (key, name, "trigger", enabled, subject, body, variables, block_variables, sort_order)
  values
    (
      'sessions_low',
      'Sessions running low',
      'When a client has 2 sessions left on a plan',
      true,
      '{{sessions_left}} left on {{plan_name}}',
      E'Hi {{client_first_name}},\n\n{{notice}}\n\n{{business_name}}',
      '[{"key":"client_first_name","label":"First name"},{"key":"plan_name","label":"Plan name"},{"key":"sessions_left","label":"Sessions left"},{"key":"notice","label":"Message"},{"key":"business_name","label":"Business name"}]'::jsonb,
      '[]'::jsonb,
      80
    ),
    (
      'package_used_up',
      'Package used up',
      'When a client has used every session on a package',
      true,
      '{{plan_name}} is used up',
      E'Hi {{client_first_name}},\n\nYour {{plan_name}} is used up. Renew now to keep booking.\n\n{{business_name}}',
      '[{"key":"client_first_name","label":"First name"},{"key":"plan_name","label":"Plan name"},{"key":"business_name","label":"Business name"}]'::jsonb,
      '[]'::jsonb,
      81
    ),
    (
      'membership_used_up',
      'Membership sessions used up',
      'When a client has used every session on a membership this cycle',
      true,
      'Sessions used up on {{plan_name}}',
      E'Hi {{client_first_name}},\n\nYou''ve used all your sessions this cycle. They refill on {{refill_date}}.\n\n{{business_name}}',
      '[{"key":"client_first_name","label":"First name"},{"key":"plan_name","label":"Plan name"},{"key":"refill_date","label":"Refill date"},{"key":"business_name","label":"Business name"}]'::jsonb,
      '[]'::jsonb,
      82
    ),
    (
      'owner_session_alert',
      'Owner session alert',
      'When a client has 2 sessions left, or has used them all',
      true,
      '{{client_name}} — {{plan_name}}',
      E'Hi,\n\n{{notice}}\n\n{{business_name}}',
      '[{"key":"client_name","label":"Client name"},{"key":"plan_name","label":"Plan name"},{"key":"notice","label":"Message"},{"key":"business_name","label":"Business name"}]'::jsonb,
      '[]'::jsonb,
      83
    )
  on conflict (key) do nothing;
exception
  when undefined_column or undefined_table then
    raise notice 'session email templates were not added: %', sqlerrm;
end $$;

-- Hourly. The function scans, ends a package whose 48 hours are up,
-- and sends whatever was claimed. Nothing is scheduled when the timer
-- extensions are not installed. Deploy the function before applying
-- this, or the first hours of the job have nowhere to call.
do $$
declare
  existing bigint;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    select jobid into existing from cron.job where jobname = 'session-threshold-alerts';
    if existing is not null then
      perform cron.unschedule(existing);
    end if;
    perform cron.schedule(
      'session-threshold-alerts',
      '15 * * * *',
      $cron$
      select net.http_post(
        url := 'https://rivhgutksyddeckieknc.supabase.co/functions/v1/session-threshold-alerts',
        headers := jsonb_build_object(
          'Content-Type', 'application/json',
          'x-cron-secret', (select public.cron_vault_secret())
        ),
        body := '{}'::jsonb,
        timeout_milliseconds := 30000
      );
      $cron$
    );
  else
    raise notice 'pg_cron or pg_net is not enabled, so session-threshold-alerts was not scheduled.';
  end if;
end $$;

notify pgrst, 'reload schema';
