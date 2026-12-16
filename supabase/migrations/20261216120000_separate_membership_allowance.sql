-- Do not apply this to the live database until the owner says so.
-- Take a backup first. This does not call Stripe and does not change a
-- client's plans by itself.
--
-- A client can hold two purchases of the same plan. Each one has its own
-- sessions. Booking is allowed while any of them still has sessions left,
-- so the allowance for a plan is the sum of those memberships. One
-- membership is unchanged: the count is that membership's own allowance.
--
-- This replaces client_plan_allowance. It does not grant select on
-- profiles, and it does not read email or phone. Default privileges on a
-- replaced function are revoked below.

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
  n_active integer := 0;
  total integer := 0;
  saw_unlimited boolean := false;
  entry jsonb;
  entry_base integer;
  entry_limited boolean;
  entry_roll integer;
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

  select count(*) into n_active
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client
    and e->>'planId' = p_plan
    and coalesce(e->>'status', '') = 'active';

  -- One membership (or none) keeps the allowance this function had before
  -- two purchases of the same plan could be held together.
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
  end if;

  -- Several purchases of this plan. Each one's sessions are its own.
  -- The client can book while any of them still has sessions left.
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
    if kind = 'membership' and entry->>'rolloverMonth' = month then
      entry_roll := greatest(coalesce((entry->>'rolloverSessions')::int, 0), 0);
    end if;
    if nullif(entry->>'maxSessionsOverride', '') is not null then
      override := (entry->>'maxSessionsOverride')::int;
      override_month := nullif(entry->>'maxSessionsOverrideMonth', '');
      if not (kind = 'membership' and override_month is not null and override_month <> month) then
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

notify pgrst, 'reload schema';
