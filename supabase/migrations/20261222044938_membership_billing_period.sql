-- Do not apply this to the live database until the owner says so.
-- Take a backup first. This does not call Stripe and does not deploy.
--
-- Membership session counts follow the paid Stripe billing period, read in
-- America/Los_Angeles, instead of the calendar month. A renewal paid on
-- Dec 21 covers Dec 21 up to Jan 20. January 1 does not reset that balance.
--
-- Failed, voided, and frozen renewals do not write a new period. The last
-- paid window stays in force, and usage keeps counting from its start, so
-- those renewals cannot refill sessions.
--
-- Existing YYYY-MM overrides, including a temporary December override, still
-- match the period they belong to. The backfill only writes the period
-- dates. It does not change overrides, rollover counts, held sessions, or
-- package balances.

create or replace function public.membership_stamp_applies(
  p_stamp text,
  p_period_key text,
  p_today date,
  p_period_start date
) returns boolean
language sql
immutable
set search_path to 'public'
as $$
  select case
    when p_stamp is null or p_stamp = '' then false
    when p_stamp = p_period_key then true
    when p_stamp ~ '^\d{4}-\d{2}$' and (
      p_period_key = p_stamp
      or p_period_key like p_stamp || '-%'
      or to_char(p_today, 'YYYY-MM') = p_stamp
      or to_char(p_period_start, 'YYYY-MM') = p_stamp
    ) then true
    else false
  end;
$$;

revoke all on function public.membership_stamp_applies(text, text, date, date) from public, anon;
grant execute on function public.membership_stamp_applies(text, text, date, date) to authenticated, service_role;

create or replace function public.membership_override_applies(
  p_stamp text,
  p_period_key text,
  p_today date,
  p_period_start date
) returns boolean
language sql
immutable
set search_path to 'public'
as $$
  select case
    when p_stamp is null or p_stamp = '' then true
    when p_stamp = p_period_key then true
    when p_stamp = to_char(p_today, 'YYYY-MM') then true
    else public.membership_stamp_applies(p_stamp, p_period_key, p_today, p_period_start)
  end;
$$;

revoke all on function public.membership_override_applies(text, text, date, date) from public, anon;
grant execute on function public.membership_override_applies(text, text, date, date) to authenticated, service_role;

-- Paid window for one membership. A stored period wins. If today is on or
-- after its end, the window stays open from the paid start until a
-- successful renewal writes the next period. With nothing stored, the
-- window is estimated from the billing anchor, then the start day, then
-- the calendar month.
create or replace function public.membership_billing_window(
  p_enrollment jsonb,
  p_anchor integer,
  p_today date,
  out period_start date,
  out period_end date,
  out open_ended boolean,
  out period_key text
)
language plpgsql
stable
set search_path to 'public'
as $$
declare
  stored_start text;
  stored_end text;
  anchor integer;
  start_day text;
  day integer;
  y integer;
  m integer;
begin
  stored_start := nullif(p_enrollment->>'billingPeriodStart', '');
  stored_end := nullif(p_enrollment->>'billingPeriodEnd', '');
  if stored_start ~ '^\d{4}-\d{2}-\d{2}$' and stored_end ~ '^\d{4}-\d{2}-\d{2}$' then
    period_start := stored_start::date;
    period_end := stored_end::date;
    open_ended := p_today >= period_end;
    period_key := stored_start;
    return;
  end if;

  anchor := p_anchor;
  if anchor is null or anchor < 1 then
    start_day := nullif(p_enrollment->>'startDate', '');
    if start_day ~ '^\d{4}-\d{2}-\d{2}' then
      anchor := extract(day from start_day::date)::int;
    end if;
  end if;
  if anchor is null or anchor < 1 then
    period_start := date_trunc('month', p_today)::date;
    period_end := (period_start + interval '1 month')::date;
    open_ended := false;
    period_key := to_char(period_start, 'YYYY-MM-DD');
    return;
  end if;
  if anchor > 28 then
    anchor := 28;
  end if;

  y := extract(year from p_today)::int;
  m := extract(month from p_today)::int;
  day := extract(day from p_today)::int;
  if day >= anchor then
    period_start := make_date(y, m, anchor);
    if m = 12 then
      period_end := make_date(y + 1, 1, anchor);
    else
      period_end := make_date(y, m + 1, anchor);
    end if;
  else
    period_end := make_date(y, m, anchor);
    if m = 1 then
      period_start := make_date(y - 1, 12, anchor);
    else
      period_start := make_date(y, m - 1, anchor);
    end if;
  end if;
  open_ended := false;
  period_key := to_char(period_start, 'YYYY-MM-DD');
end;
$$;

revoke all on function public.membership_billing_window(jsonb, integer, date) from public, anon;
grant execute on function public.membership_billing_window(jsonb, integer, date) to authenticated, service_role;

create or replace function public.membership_date_in_window(
  p_date date,
  p_start date,
  p_end date,
  p_open boolean
) returns boolean
language sql
immutable
set search_path to 'public'
as $$
  select p_date is not null
     and p_start is not null
     and p_date >= p_start
     and (p_open or p_end is null or p_date < p_end);
$$;

revoke all on function public.membership_date_in_window(date, date, date, boolean) from public, anon;
grant execute on function public.membership_date_in_window(date, date, date, boolean) to authenticated, service_role;

-- Allowance from one enrollment. p_month is kept so existing callers still
-- compile; memberships ignore the calendar month and use the paid period.
create or replace function public.enrollment_session_allowance(
  p_plan jsonb,
  p_enrollment jsonb,
  p_month text,
  p_legacy integer,
  p_legacy_month text,
  p_legacy_applies boolean
) returns integer
language plpgsql
stable
set search_path to 'public'
as $$
declare
  kind text;
  base integer;
  limited boolean;
  override integer;
  override_month text;
  rollover integer := 0;
  today date := timezone('America/Los_Angeles', now())::date;
  w_start date;
  w_end date;
  w_open boolean;
  w_key text;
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

  if kind = 'membership' then
    select b.period_start, b.period_end, b.open_ended, b.period_key
      into w_start, w_end, w_open, w_key
    from public.membership_billing_window(p_enrollment, null, today) b;
  else
    w_key := coalesce(nullif(p_month, ''), to_char(today, 'YYYY-MM'));
    w_start := today;
  end if;

  if kind = 'membership'
     and p_enrollment is not null
     and public.membership_stamp_applies(p_enrollment->>'rolloverMonth', w_key, today, w_start) then
    rollover := greatest(coalesce((p_enrollment->>'rolloverSessions')::int, 0), 0);
  end if;
  if p_enrollment is not null and nullif(p_enrollment->>'maxSessionsOverride', '') is not null then
    override := (p_enrollment->>'maxSessionsOverride')::int;
    override_month := nullif(p_enrollment->>'maxSessionsOverrideMonth', '');
    if kind <> 'membership' or public.membership_override_applies(override_month, w_key, today, w_start) then
      base := greatest(override, 0);
      limited := true;
    end if;
  elsif coalesce(p_legacy_applies, false) and p_legacy is not null then
    if kind <> 'membership' or public.membership_override_applies(p_legacy_month, w_key, today, w_start) then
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
  anchor integer;
  today date := timezone('America/Los_Angeles', now())::date;
  rollover integer := 0;
  h_held integer;
  h_from date;
  h_until date;
  n_active integer := 0;
  total integer := 0;
  saw_unlimited boolean := false;
  entry jsonb;
  entry_base integer;
  entry_limited boolean;
  entry_roll integer;
  w_start date;
  w_end date;
  w_open boolean;
  w_key text;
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

  select c.billing_anchor_day into anchor
  from public.clients c
  where c.profile_id = p_client;

  select count(*) into n_active
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active';

  if coalesce(n_active, 0) <= 1 then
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

    if kind = 'membership' then
      select b.period_start, b.period_end, b.open_ended, b.period_key
        into w_start, w_end, w_open, w_key
      from public.membership_billing_window(enrollment, anchor, today) b;
    else
      w_key := to_char(today, 'YYYY-MM');
      w_start := today;
    end if;

    if kind = 'membership'
       and enrollment is not null
       and public.membership_stamp_applies(enrollment->>'rolloverMonth', w_key, today, w_start) then
      rollover := greatest(coalesce((enrollment->>'rolloverSessions')::int, 0), 0);
    end if;

    if enrollment is not null
       and nullif(enrollment->>'maxSessionsOverride', '') is not null then
      override := (enrollment->>'maxSessionsOverride')::int;
      override_month := nullif(enrollment->>'maxSessionsOverrideMonth', '');
      if kind <> 'membership' or public.membership_override_applies(override_month, w_key, today, w_start) then
        base := greatest(override, 0);
        limited := true;
      end if;
    else
      select c.session_count_override, nullif(c.session_count_override_month, ''), c.membership_plan_id
        into override, override_month, slot
      from public.clients c
      where c.profile_id = p_client;
      if override is not null and slot = p_plan then
        if kind <> 'membership' or public.membership_override_applies(override_month, w_key, today, w_start) then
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
  end if;

  for entry in
    select e
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = p_client
      and e->>'planId' = p_plan
      and coalesce(e->>'status', '') = 'active'
  loop
    entry_base := coalesce((plan->>'maxSessions')::int, 0);
    entry_limited := entry_base > 0;
    entry_roll := 0;
    if kind = 'membership' then
      select b.period_start, b.period_end, b.open_ended, b.period_key
        into w_start, w_end, w_open, w_key
      from public.membership_billing_window(entry, anchor, today) b;
    else
      w_key := to_char(today, 'YYYY-MM');
      w_start := today;
    end if;
    if kind = 'membership'
       and public.membership_stamp_applies(entry->>'rolloverMonth', w_key, today, w_start) then
      entry_roll := greatest(coalesce((entry->>'rolloverSessions')::int, 0), 0);
    end if;
    if nullif(entry->>'maxSessionsOverride', '') is not null then
      override := (entry->>'maxSessionsOverride')::int;
      override_month := nullif(entry->>'maxSessionsOverrideMonth', '');
      if kind <> 'membership' or public.membership_override_applies(override_month, w_key, today, w_start) then
        entry_base := greatest(override, 0);
        entry_limited := true;
      end if;
    end if;
    if kind = 'membership'
       and nullif(entry->>'heldFrom', '') is not null
       and nullif(entry->>'heldUntil', '') is not null
       and today >= (entry->>'heldFrom')::date
       and today < (entry->>'heldUntil')::date then
      total := total + greatest(coalesce((entry->>'heldSessions')::int, 0), 0) + entry_roll;
      continue;
    end if;
    if not entry_limited and entry_roll = 0 then
      saw_unlimited := true;
      continue;
    end if;
    total := total + greatest(entry_base, 0) + entry_roll;
  end loop;

  if saw_unlimited then
    return null;
  end if;
  return greatest(total, 0);
end;
$$;

revoke all on function public.client_plan_allowance(uuid, text) from public, anon, authenticated;
grant execute on function public.client_plan_allowance(uuid, text) to authenticated, service_role;

create or replace function public.sessions_toward_booking_limit(
  p_client uuid,
  p_plan text,
  p_except uuid
)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  kind text;
  today date := timezone('America/Los_Angeles', now())::date;
  anchor integer;
  enrollment jsonb;
  h_from date;
  h_until date;
  in_hold boolean := false;
  w_start date;
  w_end date;
  w_open boolean;
  w_key text;
  n integer;
begin
  select coalesce(data->>'kind', '') into kind
  from public.membership_plans where id = p_plan;

  if kind = 'membership' then
    select h.held_from, h.held_until into h_from, h_until
    from public.client_plan_hold(p_client, p_plan) h;
    in_hold := h_from is not null and today >= h_from and today < h_until;

    select c.billing_anchor_day into anchor from public.clients c where c.profile_id = p_client;
    select e into enrollment
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = p_client
      and e->>'planId' = p_plan
      and coalesce(e->>'status', '') = 'active'
    limit 1;
    select b.period_start, b.period_end, b.open_ended, b.period_key
      into w_start, w_end, w_open, w_key
    from public.membership_billing_window(enrollment, anchor, today) b;
  end if;

  select count(*) into n
  from public.bookings b
  where b.client_id = p_client
    and (p_except is null or b.id is distinct from p_except)
    and b.cancelled_at is null
    and coalesce(b.is_physical_assessment, false) = false
    and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
    and coalesce(b.plan_id, '') not like 'single:%'
    and b.plan_id = p_plan
    and (
      kind is distinct from 'membership'
      or (in_hold and b.date >= h_from and b.date < h_until)
      or (
        not in_hold
        and public.membership_date_in_window(b.date, w_start, w_end, w_open)
        and not (h_from is not null and b.date >= h_from and b.date < h_until)
      )
    );
  return coalesce(n, 0);
end;
$$;

revoke all on function public.sessions_toward_booking_limit(uuid, text, uuid) from public, anon;
grant execute on function public.sessions_toward_booking_limit(uuid, text, uuid) to authenticated, service_role;

create or replace function public.sessions_consumed(p_client uuid, p_plan text)
returns integer
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  kind text;
  today date := timezone('America/Los_Angeles', now())::date;
  anchor integer;
  enrollment jsonb;
  h_from date;
  h_until date;
  in_hold boolean := false;
  w_start date;
  w_end date;
  w_open boolean;
  w_key text;
  n integer;
begin
  select coalesce(data->>'kind', '') into kind
  from public.membership_plans where id = p_plan;

  if kind = 'membership' then
    select h.held_from, h.held_until into h_from, h_until
    from public.client_plan_hold(p_client, p_plan) h;
    in_hold := h_from is not null and today >= h_from and today < h_until;

    select c.billing_anchor_day into anchor from public.clients c where c.profile_id = p_client;
    select e into enrollment
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = p_client
      and e->>'planId' = p_plan
      and coalesce(e->>'status', '') = 'active'
    limit 1;
    select b.period_start, b.period_end, b.open_ended, b.period_key
      into w_start, w_end, w_open, w_key
    from public.membership_billing_window(enrollment, anchor, today) b;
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
        and public.membership_date_in_window(b.date, w_start, w_end, w_open)
        and not (h_from is not null and b.date >= h_from and b.date < h_until)
      )
    );
  return coalesce(n, 0);
end;
$$;

revoke all on function public.sessions_consumed(uuid, text) from public, anon, authenticated;
grant execute on function public.sessions_consumed(uuid, text) to service_role;

-- Estimate a paid window for active memberships that do not have one yet.
-- Overrides, rollover, held sessions, and packages are left as they are.
-- A later successful invoice replaces the estimate with the Stripe period.
do $$
declare
  r record;
  plans jsonb;
  next jsonb;
  entry jsonb;
  plan jsonb;
  kind text;
  w_start date;
  w_end date;
  w_open boolean;
  w_key text;
  today date := timezone('America/Los_Angeles', now())::date;
  changed boolean;
begin
  for r in
    select c.profile_id, c.plans, c.billing_anchor_day
    from public.clients c
    where c.plans is not null and jsonb_typeof(c.plans) = 'array'
  loop
    next := '[]'::jsonb;
    changed := false;
    for entry in select value from jsonb_array_elements(r.plans)
    loop
      if coalesce(entry->>'status', '') = 'active'
         and nullif(entry->>'billingPeriodStart', '') is null
         and nullif(entry->>'planId', '') is not null then
        select data into plan from public.membership_plans where id = entry->>'planId';
        kind := coalesce(plan->>'kind', '');
        if kind = 'membership' then
          select b.period_start, b.period_end, b.open_ended, b.period_key
            into w_start, w_end, w_open, w_key
          from public.membership_billing_window(entry, r.billing_anchor_day, today) b;
          entry := entry || jsonb_build_object(
            'billingPeriodStart', to_char(w_start, 'YYYY-MM-DD'),
            'billingPeriodEnd', to_char(w_end, 'YYYY-MM-DD')
          );
          changed := true;
        end if;
      end if;
      next := next || jsonb_build_array(entry);
    end loop;
    if changed then
      update public.clients set plans = next where profile_id = r.profile_id;
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';
