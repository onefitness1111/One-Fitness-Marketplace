-- Booking by text.
--
-- Not applied to the live database by this change. Do not run it until the
-- owner says to. Safe to run more than once.
--
-- text_booking_enabled stays false, so nothing books until that switch is
-- turned on. text_booking_mode is 'live' (or 'watch', which only logs).
--
-- book_by_text is the only writer. service_role alone can call it. The
-- in-app triggers that skip service_role (allowance, waiver, restricted,
-- unpaid balance) are enforced inside this function. It never charges a
-- card and never looks at which coach a client is assigned to.
--
-- The same slot lock book_single_session uses is taken here, and again on
-- every booking insert, so an in-app insert and a text booking wait on
-- each other. enforce_booking_limits gets that lock too when the function
-- is already in the database.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

alter table public.app_config
  add column if not exists text_booking_enabled boolean not null default false;

alter table public.app_config
  add column if not exists text_booking_mode text not null default 'live';

alter table public.app_config
  drop constraint if exists app_config_text_booking_mode_chk;

alter table public.app_config
  add constraint app_config_text_booking_mode_chk
  check (text_booking_mode in ('watch', 'live'));

comment on column public.app_config.text_booking_enabled is
  'Master switch for booking by text. False until the owner turns it on.';

comment on column public.app_config.text_booking_mode is
  'watch logs the read of a text and does not reply or book. live replies and books.';

create table if not exists public.text_booking_offers (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.profiles (id) on delete cascade,
  message_id uuid references public.messages (id) on delete set null,
  channel text not null check (channel in ('sms', 'app')),
  status text not null check (status in ('open', 'accepted', 'declined', 'expired', 'superseded', 'refused', 'forwarded')),
  request jsonb not null default '{}'::jsonb,
  options jsonb not null default '[]'::jsonb,
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  booking_id uuid references public.bookings (id) on delete set null,
  outcome text
);

comment on table public.text_booking_offers is
  'One open booking-by-text offer per client, and the owner-only log of every attempt.';

create unique index if not exists text_booking_offers_one_open
  on public.text_booking_offers (client_id)
  where status = 'open';

create index if not exists text_booking_offers_client_recent
  on public.text_booking_offers (client_id, created_at desc);

alter table public.text_booking_offers enable row level security;

revoke all on table public.text_booking_offers from public, anon, authenticated;
grant select on table public.text_booking_offers to authenticated;
grant all on table public.text_booking_offers to service_role;

drop policy if exists text_booking_offers_owner_select on public.text_booking_offers;
create policy text_booking_offers_owner_select
  on public.text_booking_offers
  for select
  to authenticated
  using ((select public.is_owner()));

-- Same key as book_single_session. Named so it runs before
-- trg_enforce_booking_limits (BEFORE triggers fire in name order).
create or replace function public.lock_booking_slot()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.trainer_id is not null and new.date is not null and new.slot_min is not null then
    perform pg_advisory_xact_lock(hashtextextended(new.trainer_id::text || new.date::text || new.slot_min::text, 0));
  end if;
  return new;
end;
$$;

revoke all on function public.lock_booking_slot() from public, anon, authenticated;
grant execute on function public.lock_booking_slot() to service_role;

drop trigger if exists trg_00_lock_booking_slot on public.bookings;
create trigger trg_00_lock_booking_slot
  before insert on public.bookings
  for each row
  execute function public.lock_booking_slot();

-- If the live capacity trigger is present, take the same lock at its start
-- so the count and the insert stay in one critical section.
do $mig$
declare
  def text;
  newdef text;
begin
  select pg_get_functiondef(p.oid) into def
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname = 'enforce_booking_limits'
  order by p.oid
  limit 1;
  if def is null then
    raise notice 'enforce_booking_limits is not in this database; trg_00_lock_booking_slot still serializes inserts';
    return;
  end if;
  if def like '%text-booking-slot-lock%' then
    return;
  end if;
  newdef := regexp_replace(
    def,
    'begin',
    E'begin\n  -- text-booking-slot-lock\n  perform pg_advisory_xact_lock(hashtextextended(new.trainer_id::text || new.date::text || new.slot_min::text, 0));',
    'i'
  );
  if newdef is distinct from def then
    execute newdef;
  end if;
end
$mig$;

create or replace function public.book_by_text(
  p_client uuid,
  p_trainer uuid,
  p_date date,
  p_slot integer,
  p_session_type text,
  p_discipline text default '',
  p_location_name text default null,
  p_action text default 'book',
  p_now timestamptz default now()
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_action text := case when lower(coalesce(p_action, 'book')) = 'waitlist' then 'waitlist' else 'book' end;
  v_settings jsonb;
  v_types jsonb;
  v_discs jsonb;
  v_caps jsonb;
  v_semi integer := 4;
  v_gym text;
  v_avail jsonb;
  v_unavail jsonb;
  v_block jsonb;
  v_dow integer;
  v_dayname text;
  v_type text;
  v_disc text;
  v_dur integer := 60;
  v_loc text;
  v_found boolean := false;
  v_oneoff boolean := false;
  v_slots jsonb;
  v_slot integer;
  v_entry jsonb;
  v_start_min integer;
  v_end_min integer;
  v_all boolean;
  v_seats integer := 0;
  v_cap integer;
  v_hours numeric;
  v_start timestamptz;
  v_cut numeric;
  v_today date;
  v_restricted boolean := false;
  v_cancels date;
  v_plan_slot text;
  v_plans jsonb;
  v_ordered text[] := array[]::text[];
  v_memberships text[] := array[]::text[];
  v_packages text[] := array[]::text[];
  v_pid text;
  v_kind text;
  v_allowed jsonb;
  v_ends text;
  v_allowance integer;
  v_used integer;
  v_pick text;
  v_left integer;
  v_saw_ended boolean := false;
  v_covering integer := 0;
  v_waiver_ok boolean := true;
  v_doc jsonb;
  v_body text;
  v_hash text;
  v_held text[];
  v_allowed_balance boolean;
  v_frozen date;
  v_id uuid;
  v_coach text;
  v_client_name text;
  v_pos integer;
  v_existing uuid;
begin
  if p_client is null or p_trainer is null or p_date is null or p_slot is null then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_client and p.role = 'client' and p.deleted_at is null) then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;

  -- Slot lock (same key as book_single_session), then a per-client lock.
  perform pg_advisory_xact_lock(hashtextextended(p_trainer::text || p_date::text || p_slot::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('text-book-client:' || p_client::text, 0));
  perform 1 from public.clients c where c.profile_id = p_client for update;

  select coalesce(t.availability, '[]'::jsonb),
         coalesce(t.unavailability, '[]'::jsonb),
         nullif(btrim(t.coach_name), '')
    into v_avail, v_unavail, v_coach
  from public.trainers t
  where t.profile_id = p_trainer;
  if not found then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;
  v_coach := coalesce(v_coach, 'your coach');

  select s.data into v_settings from public.platform_settings s where s.id = 'global';
  v_types := v_settings #> '{services,offeredSessionTypes}';
  v_discs := v_settings #> '{services,offeredDisciplines}';
  v_caps := v_settings #> '{scheduling,sessionTypeCaps}';
  v_semi := coalesce((v_settings #>> '{scheduling,semiPrivateCap}')::integer, 4);
  v_gym := nullif(btrim(v_settings #>> '{location,name}'), '');

  if p_session_type in ('assessment-call', 'assessment-in-person') then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;
  if v_types is not null and jsonb_typeof(v_types) = 'array' and not (v_types ? p_session_type) then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;
  if coalesce(btrim(p_discipline), '') <> ''
     and p_discipline is distinct from 'assessment'
     and v_discs is not null
     and jsonb_typeof(v_discs) = 'array'
     and not (v_discs ? p_discipline) then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;

  v_dow := extract(dow from p_date)::integer;
  for v_block in select value from jsonb_array_elements(v_avail) loop
    v_type := coalesce(v_block->>'sessionType', '');
    v_disc := coalesce(v_block->>'discipline', '');
    if v_type is distinct from p_session_type then
      continue;
    end if;
    if coalesce(btrim(p_discipline), '') <> '' and v_disc is distinct from p_discipline then
      continue;
    end if;
    if v_type in ('assessment-call', 'assessment-in-person') then
      continue;
    end if;
    v_dur := coalesce(nullif(v_block->>'durationMin', '')::integer, 60);
    v_loc := nullif(btrim(v_block->>'locationName'), '');
    v_oneoff := false;
    if v_block->'dates' ? to_char(p_date, 'YYYY-MM-DD') then
      for v_slot in
        select (jsonb_array_elements_text(v_block->'dates'->to_char(p_date, 'YYYY-MM-DD')))::integer
      loop
        if v_slot = p_slot then
          v_found := true;
          v_oneoff := true;
        end if;
      end loop;
    end if;
    if v_found and v_oneoff then
      exit;
    end if;
    v_dayname := (array['sun','mon','tue','wed','thu','fri','sat'])[v_dow + 1];
    v_slots := coalesce(v_block->'byDay'->v_dow::text, v_block->'byDay'->v_dayname);
    if v_slots is not null then
      for v_slot in select (jsonb_array_elements_text(v_slots))::integer loop
        if v_slot = p_slot then
          v_found := true;
        end if;
      end loop;
    end if;
    if v_found then
      exit;
    end if;
  end loop;

  if not v_found then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
  end if;

  for v_entry in select value from jsonb_array_elements(v_unavail) loop
    if to_char(p_date, 'YYYY-MM-DD') < coalesce(v_entry->>'startDate', '') then
      continue;
    end if;
    if to_char(p_date, 'YYYY-MM-DD') > coalesce(v_entry->>'endDate', v_entry->>'startDate', '') then
      continue;
    end if;
    v_all := coalesce((v_entry->>'allDay')::boolean, false)
      or (v_entry->>'startMin' is null and v_entry->>'endMin' is null);
    if v_all
       or (
         coalesce(nullif(v_entry->>'startMin', '')::integer, 0) < p_slot + v_dur
         and coalesce(nullif(v_entry->>'endMin', '')::integer, 1440) > p_slot
       ) then
      return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
    end if;
  end loop;

  if to_regclass('public.blocked_time') is not null then
    if exists (
      select 1
      from public.blocked_time b
      where b.trainer_id = p_trainer
        and b.date = p_date
        and (
          coalesce(b.full_day, false)
          or (
            coalesce(b.start_min, 0) < p_slot + v_dur
            and coalesce(b.end_min, 1440) > p_slot
          )
        )
    ) then
      return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'not_offered');
    end if;
  end if;

  v_loc := coalesce(v_loc, nullif(btrim(p_location_name), ''), v_gym);
  v_today := (timezone('America/Los_Angeles', p_now))::date;
  v_start := (p_date::timestamp + make_interval(mins => p_slot)) at time zone 'America/Los_Angeles';
  v_hours := extract(epoch from (v_start - p_now)) / 3600.0;

  select count(*) into v_seats
  from public.bookings b
  where b.trainer_id = p_trainer
    and b.date = p_date
    and b.slot_min = p_slot
    and b.cancelled_at is null
    and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel');

  v_cut := case when v_seats >= 1 then 2 else 4 end;
  if v_hours > 30 * 24 then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'horizon');
  end if;
  if v_hours < v_cut then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'cutoff', 'coach_name', v_coach);
  end if;

  select coalesce(c.booking_restricted, false),
         c.membership_cancels_at,
         c.membership_plan_id,
         coalesce(c.plans, '[]'::jsonb)
    into v_restricted, v_cancels, v_plan_slot, v_plans
  from public.clients c
  where c.profile_id = p_client;

  if v_restricted then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'restricted');
  end if;

  v_frozen := public.client_frozen_until(p_client, p_date);
  if v_frozen is not null then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'frozen');
  end if;

  select b.allowed into v_allowed_balance
  from public.check_booking_balance(
    p_client,
    case when v_action = 'waitlist' then 'waitlist' else 'booking' end,
    p_client,
    'client'
  ) b
  limit 1;
  if coalesce(v_allowed_balance, false) is distinct from true then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'balance');
  end if;

  if exists (
    select 1
    from public.bookings b
    where b.client_id = p_client
      and b.date = p_date
      and b.slot_min = p_slot
      and b.cancelled_at is null
      and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
  ) then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'duplicate');
  end if;

  -- Held plans, memberships before packages, the way the app draws them.
  if v_plan_slot is not null then
    select e->>'endsAt' into v_ends
    from jsonb_array_elements(v_plans) e
    where e->>'planId' = v_plan_slot
      and coalesce(e->>'status', '') = 'active'
    limit 1;
    if v_ends is null or btrim(v_ends) = '' or v_ends::date >= v_today then
      v_ordered := v_ordered || v_plan_slot;
    end if;
  end if;
  for v_pid in
    select e->>'planId'
    from jsonb_array_elements(v_plans) e
    where coalesce(e->>'status', '') = 'active'
      and (coalesce(e->>'endsAt', '') = '' or (e->>'endsAt')::date >= v_today)
    order by coalesce(e->>'startDate', '')
  loop
    if v_pid is not null and not (v_pid = any (v_ordered)) then
      v_ordered := v_ordered || v_pid;
    end if;
  end loop;

  v_held := v_ordered;
  foreach v_pid in array v_ordered loop
    select coalesce(m.data->>'kind', '') into v_kind
    from public.membership_plans m
    where m.id = v_pid;
    if v_kind in ('program', 'nutritionProgram') or v_kind is null then
      continue;
    end if;
    if v_kind = 'membership' then
      v_memberships := v_memberships || v_pid;
    else
      v_packages := v_packages || v_pid;
    end if;
  end loop;
  v_ordered := v_memberships || v_packages;

  if to_regclass('public.waiver_docs') is not null then
    for v_doc in
      select jsonb_build_object('id', w.id, 'data', w.data)
      from public.waiver_docs w
      where coalesce((w.data->>'archived')::boolean, false) = false
        and coalesce((w.data->>'required')::boolean, true) = true
    loop
      if coalesce(v_doc->'data'->>'scope', 'general') = 'plan'
         and not (coalesce(v_doc->'data'->>'planId', '') = any (v_held)) then
        continue;
      end if;
      v_body := coalesce(v_doc->'data'->>'body', '');
      v_hash := encode(extensions.digest(convert_to(v_body, 'UTF8'), 'sha256'), 'hex');
      if not exists (
        select 1
        from public.waiver_signatures s
        where s.client_id = p_client
          and s.doc_id in (v_doc->>'id', coalesce(v_doc->'data'->>'id', ''))
          and s.document_version_hash = v_hash
      ) then
        v_waiver_ok := false;
      end if;
    end loop;
  end if;
  if not v_waiver_ok then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'waiver');
  end if;

  if coalesce(array_length(v_ordered, 1), 0) = 0 then
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'no_plan');
  end if;

  foreach v_pid in array v_ordered loop
    select m.data->'allowedTypes', coalesce(m.data->>'kind', '')
      into v_allowed, v_kind
    from public.membership_plans m
    where m.id = v_pid;
    if p_session_type is distinct from 'large-group'
       and not coalesce(v_allowed, '[]'::jsonb) ? p_session_type then
      continue;
    end if;
    v_covering := v_covering + 1;
    if v_kind = 'membership' and v_cancels is not null and p_date > v_cancels then
      v_saw_ended := true;
      continue;
    end if;
    v_allowance := public.client_plan_allowance(p_client, v_pid);
    v_used := public.sessions_toward_booking_limit(p_client, v_pid, null);
    if v_allowance is null or v_used < v_allowance then
      v_pick := v_pid;
      if v_allowance is null then
        v_left := null;
      else
        v_left := greatest(v_allowance - v_used - 1, 0);
      end if;
      exit;
    end if;
  end loop;

  if v_pick is null then
    if v_covering = 0 then
      return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'wrong_type');
    end if;
    if v_saw_ended then
      return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'membership_ending');
    end if;
    return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'no_sessions');
  end if;

  if v_action = 'book' then
    if exists (
      select 1
      from public.waitlist w
      where w.trainer_id = p_trainer
        and w.date = p_date
        and w.slot = p_slot
        and w.status in ('waiting', 'offered')
    ) then
      return jsonb_build_object('status', 'full', 'booking_id', null, 'reason', 'waitlist');
    end if;

    if v_caps is not null and (v_caps->>p_session_type) ~ '^[0-9]+$' and (v_caps->>p_session_type)::integer > 0 then
      v_cap := (v_caps->>p_session_type)::integer;
    elsif p_session_type in ('one-on-one', 'intake') then
      v_cap := 1;
    elsif p_session_type = 'large-group' then
      v_cap := 15;
    else
      v_cap := v_semi;
    end if;
    if v_seats >= v_cap then
      return jsonb_build_object('status', 'full', 'booking_id', null, 'reason', 'capacity');
    end if;

    if exists (
      select 1
      from public.bookings b
      where b.trainer_id = p_trainer
        and b.date = p_date
        and b.cancelled_at is null
        and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel')
        and abs(b.slot_min - p_slot) < 60
        and not (
          b.slot_min = p_slot
          and b.session_type = p_session_type
          and coalesce(b.discipline, '') = coalesce(p_discipline, '')
        )
    ) then
      return jsonb_build_object('status', 'full', 'booking_id', null, 'reason', 'overlap');
    end if;

    begin
      insert into public.bookings (
        client_id, trainer_id, date, slot_min, session_type, discipline, location, plan_id, duration_min
      ) values (
        p_client,
        p_trainer,
        p_date,
        p_slot,
        p_session_type,
        nullif(btrim(p_discipline), ''),
        case when v_loc is null then null else jsonb_build_object('name', v_loc) end,
        v_pick,
        v_dur
      )
      returning id into v_id;
    exception
      when others then
        if sqlerrm ilike '%capacity%' or sqlerrm ilike '%overlaps%' then
          return jsonb_build_object('status', 'full', 'booking_id', null, 'reason', 'full');
        end if;
        if sqlerrm ilike '%frozen%' then
          return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'frozen');
        end if;
        if sqlerrm ilike '%restricted%' then
          return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'restricted');
        end if;
        if sqlerrm ilike '%BALANCE%' then
          return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'balance');
        end if;
        if sqlerrm ilike '%booking-limit%' or sqlerrm ilike '%waiver%' then
          return jsonb_build_object('status', 'refused', 'booking_id', null, 'reason', 'no_sessions');
        end if;
        return jsonb_build_object('status', 'error', 'booking_id', null, 'reason', 'error');
    end;

    return jsonb_build_object(
      'status', 'booked',
      'booking_id', v_id,
      'reason', null,
      'plan_id', v_pick,
      'sessions_left', v_left,
      'coach_name', v_coach,
      'location', v_loc,
      'date', to_char(p_date, 'YYYY-MM-DD'),
      'slot', p_slot
    );
  end if;

  select w.id into v_existing
  from public.waitlist w
  where w.client_id = p_client
    and w.trainer_id = p_trainer
    and w.date = p_date
    and w.slot = p_slot
    and w.status in ('waiting', 'offered')
  limit 1;
  if v_existing is not null then
    return jsonb_build_object('status', 'waitlisted', 'booking_id', null, 'reason', 'already', 'coach_name', v_coach);
  end if;

  select coalesce(nullif(btrim(p.name), ''), 'Client') into v_client_name
  from public.profiles p
  where p.id = p_client;

  select coalesce(max(w.position), 0) + 1 into v_pos
  from public.waitlist w
  where w.trainer_id = p_trainer
    and w.date = p_date
    and w.slot = p_slot;

  insert into public.waitlist (
    client_id, client_name, trainer_id, trainer_name, date, slot,
    session_type, discipline, status, position, added_at, requested_at
  ) values (
    p_client, v_client_name, p_trainer, v_coach, p_date, p_slot,
    p_session_type, nullif(btrim(p_discipline), ''), 'waiting', v_pos,
    p_now,
    p_now
  );

  return jsonb_build_object(
    'status', 'waitlisted',
    'booking_id', null,
    'reason', null,
    'coach_name', v_coach,
    'location', v_loc,
    'date', to_char(p_date, 'YYYY-MM-DD'),
    'slot', p_slot
  );
end;
$$;

revoke all on function public.book_by_text(uuid, uuid, date, integer, text, text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.book_by_text(uuid, uuid, date, integer, text, text, text, text, timestamptz) to service_role;

comment on function public.book_by_text(uuid, uuid, date, integer, text, text, text, text, timestamptz) is
  'Books one session from a text or an in-app chat, or joins the waitlist. service_role only. No card charge.';

notify pgrst, 'reload schema';
