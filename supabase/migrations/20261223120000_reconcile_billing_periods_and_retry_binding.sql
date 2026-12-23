-- Forward-only reconciliation after the already-applied production migrations
-- 20261222044938 (membership_billing_period) and 20261222044950
-- (invoice_payment_retry_audit). Safe to run more than once. Does not call
-- Stripe and does not rewrite those earlier files.
--
-- Session counts keep using each membership's stored paid Stripe period.
-- Overrides bind to that period key, not the calendar month. An unpaid,
-- skipped, or frozen renewal cannot open a new fallback window. Held
-- freeze sessions stay in force from the freeze start through the resume
-- window. Older app builds cannot strip billingPeriodStart / End /
-- InvoiceId from clients.plans. Retry audit rows can record the confirmed
-- payment method and amount.

-- Overrides belong to the active billing period. A legacy YYYY-MM stamp
-- still matches the period that started in that month, so a December
-- override stays in force on January 1 of a Dec 21–Jan 20 period. Matching
-- today's calendar month is intentionally gone: that is what dropped or
-- leaked overrides across January 1.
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
    else public.membership_stamp_applies(p_stamp, p_period_key, p_today, p_period_start)
  end;
$$;

revoke all on function public.membership_override_applies(text, text, date, date) from public, anon;
grant execute on function public.membership_override_applies(text, text, date, date) to authenticated, service_role;

-- Stamp matching no longer treats "today is in this calendar month" as a
-- hit. A December stamp matches a period that started in December, even
-- after January 1. A January stamp does not apply until the January
-- period actually opens.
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
      or to_char(p_period_start, 'YYYY-MM') = p_stamp
    ) then true
    else false
  end;
$$;

revoke all on function public.membership_stamp_applies(text, text, date, date) from public, anon;
grant execute on function public.membership_stamp_applies(text, text, date, date) to authenticated, service_role;

-- Paid window for one membership. A stored Stripe period wins. If today is
-- on or after its end, the window stays open from the paid start until a
-- successful renewal writes the next period.
--
-- With nothing stored, the window is estimated from the billing anchor,
-- then the start day, then the calendar month. When the renewal is unpaid
-- (p_unpaid), that estimate does not advance onto the next anchor day:
-- the previous window stays open so a failed payment cannot look like a
-- refill.
drop function if exists public.membership_billing_window(jsonb, integer, date);

create or replace function public.membership_billing_window(
  p_enrollment jsonb,
  p_anchor integer,
  p_today date,
  p_unpaid boolean default false,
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
  fallback_today date;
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

  fallback_today := p_today;
  anchor := p_anchor;
  if anchor is null or anchor < 1 then
    start_day := nullif(p_enrollment->>'startDate', '');
    if start_day ~ '^\d{4}-\d{2}-\d{2}' then
      anchor := extract(day from start_day::date)::int;
    end if;
  end if;
  if anchor is null or anchor < 1 then
    period_start := date_trunc('month', fallback_today)::date;
    period_end := (period_start + interval '1 month')::date;
    open_ended := false;
    period_key := to_char(period_start, 'YYYY-MM-DD');
  else
    if anchor > 28 then
      anchor := 28;
    end if;
    y := extract(year from fallback_today)::int;
    m := extract(month from fallback_today)::int;
    day := extract(day from fallback_today)::int;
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
  end if;

  if coalesce(p_unpaid, false) then
    -- Keep the window that was already in force. Do not open the next
    -- anchor-day or calendar-month allowance while the renewal is unpaid.
    fallback_today := period_start - 1;
    if anchor is null or anchor < 1 then
      period_start := date_trunc('month', fallback_today)::date;
      period_end := (period_start + interval '1 month')::date;
    else
      y := extract(year from fallback_today)::int;
      m := extract(month from fallback_today)::int;
      day := extract(day from fallback_today)::int;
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
    end if;
    open_ended := true;
    period_key := to_char(period_start, 'YYYY-MM-DD');
  end if;
end;
$$;

revoke all on function public.membership_billing_window(jsonb, integer, date, boolean) from public, anon;
grant execute on function public.membership_billing_window(jsonb, integer, date, boolean) to authenticated, service_role;

-- Hold window covers the freeze itself and the resume days. heldFrom is
-- the first bookable day; frozenFrom is the first frozen day. Allowance
-- stays at heldSessions from frozenFrom (or heldFrom) until heldUntil.
drop function if exists public.client_plan_hold(uuid, text);

create or replace function public.client_plan_hold(
  p_client uuid,
  p_plan text,
  out held integer,
  out held_from date,
  out held_until date,
  out frozen_from date
)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  enrollment jsonb;
begin
  select e into enrollment
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active'
  limit 1;

  if enrollment is null
     or coalesce(enrollment->>'heldFrom', '') !~ '^\d{4}-\d{2}-\d{2}$'
     or coalesce(enrollment->>'heldUntil', '') !~ '^\d{4}-\d{2}-\d{2}$' then
    return;
  end if;
  held := greatest(coalesce(nullif(enrollment->>'heldSessions', '')::int, 0), 0);
  held_from := (enrollment->>'heldFrom')::date;
  held_until := (enrollment->>'heldUntil')::date;
  if coalesce(enrollment->>'frozenFrom', '') ~ '^\d{4}-\d{2}-\d{2}$' then
    frozen_from := (enrollment->>'frozenFrom')::date;
  else
    frozen_from := held_from;
  end if;
end;
$$;

revoke all on function public.client_plan_hold(uuid, text) from public, anon;
grant execute on function public.client_plan_hold(uuid, text) to authenticated, service_role;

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
    from public.membership_billing_window(p_enrollment, null, today, false) b;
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
  unpaid boolean := false;
  today date := timezone('America/Los_Angeles', now())::date;
  rollover integer := 0;
  h_held integer;
  h_from date;
  h_until date;
  h_frozen date;
  hold_start date;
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

  select c.billing_anchor_day, coalesce(c.has_outstanding_balance, false)
    into anchor, unpaid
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
      from public.membership_billing_window(enrollment, anchor, today, unpaid) b;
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
      select h.held, h.held_from, h.held_until, h.frozen_from
        into h_held, h_from, h_until, h_frozen
      from public.client_plan_hold(p_client, p_plan) h;
      hold_start := coalesce(h_frozen, h_from);
      if hold_start is not null and today >= hold_start and today < h_until then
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
      from public.membership_billing_window(entry, anchor, today, unpaid) b;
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
       and today < (entry->>'heldUntil')::date
       and today >= coalesce(
         nullif(entry->>'frozenFrom', '')::date,
         (entry->>'heldFrom')::date
       ) then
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
  unpaid boolean := false;
  enrollment jsonb;
  h_from date;
  h_until date;
  h_frozen date;
  hold_start date;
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
    select h.held_from, h.held_until, h.frozen_from
      into h_from, h_until, h_frozen
    from public.client_plan_hold(p_client, p_plan) h;
    hold_start := coalesce(h_frozen, h_from);
    in_hold := hold_start is not null and today >= hold_start and today < h_until;

    select c.billing_anchor_day, coalesce(c.has_outstanding_balance, false)
      into anchor, unpaid
    from public.clients c where c.profile_id = p_client;
    select e into enrollment
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = p_client
      and e->>'planId' = p_plan
      and coalesce(e->>'status', '') = 'active'
    limit 1;
    select b.period_start, b.period_end, b.open_ended, b.period_key
      into w_start, w_end, w_open, w_key
    from public.membership_billing_window(enrollment, anchor, today, unpaid) b;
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
      or (in_hold and b.date >= coalesce(h_from, hold_start) and b.date < h_until)
      or (
        not in_hold
        and public.membership_date_in_window(b.date, w_start, w_end, w_open)
        and not (hold_start is not null and b.date >= hold_start and b.date < h_until)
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
  unpaid boolean := false;
  enrollment jsonb;
  h_from date;
  h_until date;
  h_frozen date;
  hold_start date;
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
    select h.held_from, h.held_until, h.frozen_from
      into h_from, h_until, h_frozen
    from public.client_plan_hold(p_client, p_plan) h;
    hold_start := coalesce(h_frozen, h_from);
    in_hold := hold_start is not null and today >= hold_start and today < h_until;

    select c.billing_anchor_day, coalesce(c.has_outstanding_balance, false)
      into anchor, unpaid
    from public.clients c where c.profile_id = p_client;
    select e into enrollment
    from public.clients c
    cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
    where c.profile_id = p_client
      and e->>'planId' = p_plan
      and coalesce(e->>'status', '') = 'active'
    limit 1;
    select b.period_start, b.period_end, b.open_ended, b.period_key
      into w_start, w_end, w_open, w_key
    from public.membership_billing_window(enrollment, anchor, today, unpaid) b;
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
      or (in_hold and b.date >= coalesce(h_from, hold_start) and b.date < h_until)
      or (
        not in_hold
        and public.membership_date_in_window(b.date, w_start, w_end, w_open)
        and not (hold_start is not null and b.date >= hold_start and b.date < h_until)
      )
    );
  return coalesce(n, 0);
end;
$$;

revoke all on function public.sessions_consumed(uuid, text) from public, anon, authenticated;
grant execute on function public.sessions_consumed(uuid, text) to service_role;

-- Older app builds rewrite clients.plans without the billing-period keys.
-- Keep the stored keys per planId + subscriptionId unless the incoming
-- JSON intentionally writes a new value or an explicit empty clear.
create or replace function public.preserve_membership_billing_period_on_plans_update()
returns trigger
language plpgsql
set search_path to 'public'
as $$
declare
  next jsonb := '[]'::jsonb;
  incoming jsonb;
  prior jsonb;
  merged jsonb;
  match jsonb;
begin
  if new.plans is null or jsonb_typeof(new.plans) <> 'array' then
    return new;
  end if;
  if old.plans is null or jsonb_typeof(old.plans) <> 'array' then
    return new;
  end if;

  for incoming in select value from jsonb_array_elements(new.plans)
  loop
    merged := incoming;
    match := null;
    select e into match
    from jsonb_array_elements(old.plans) e
    where e->>'planId' is not distinct from incoming->>'planId'
      and coalesce(e->>'subscriptionId', '') = coalesce(incoming->>'subscriptionId', '')
      and coalesce(e->>'entryId', '') = coalesce(incoming->>'entryId', '')
    limit 1;
    if match is null then
      select e into match
      from jsonb_array_elements(old.plans) e
      where e->>'planId' is not distinct from incoming->>'planId'
        and coalesce(e->>'subscriptionId', '') = coalesce(incoming->>'subscriptionId', '')
      limit 1;
    end if;
    if match is not null then
      if not (incoming ? 'billingPeriodStart')
         and nullif(match->>'billingPeriodStart', '') is not null then
        merged := merged || jsonb_build_object('billingPeriodStart', match->>'billingPeriodStart');
      end if;
      if not (incoming ? 'billingPeriodEnd')
         and nullif(match->>'billingPeriodEnd', '') is not null then
        merged := merged || jsonb_build_object('billingPeriodEnd', match->>'billingPeriodEnd');
      end if;
      if not (incoming ? 'billingPeriodInvoiceId')
         and nullif(match->>'billingPeriodInvoiceId', '') is not null then
        merged := merged || jsonb_build_object('billingPeriodInvoiceId', match->>'billingPeriodInvoiceId');
      end if;
    end if;
    next := next || jsonb_build_array(merged);
  end loop;

  new.plans := next;
  return new;
end;
$$;

drop trigger if exists preserve_membership_billing_period_on_plans_update on public.clients;
create trigger preserve_membership_billing_period_on_plans_update
  before update of plans on public.clients
  for each row
  execute function public.preserve_membership_billing_period_on_plans_update();

alter table public.invoice_payment_retry_audit
  add column if not exists confirmed_payment_method_id text,
  add column if not exists confirmed_amount_cents integer;

comment on column public.invoice_payment_retry_audit.confirmed_payment_method_id is
  'Stripe payment method id the owner or admin confirmed before the retry.';

comment on column public.invoice_payment_retry_audit.confirmed_amount_cents is
  'Amount due in cents that the owner or admin confirmed before the retry.';

notify pgrst, 'reload schema';
