-- Database-level scheduling: capacity and overlap on INSERT and UPDATE,
-- a trainer-date lock, a client overlap lock, and the free physical
-- assessment prerequisite. Drafted 2026-12-25. Not applied live by this PR.

create or replace function public.lock_booking_slot()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  -- Lock the coach's whole day, not one start time. 9:00 and 9:30 overlap
  -- and must serialize, or both inserts can pass the 60-minute check.
  if new.trainer_id is not null and new.date is not null then
    perform pg_advisory_xact_lock(hashtextextended(new.trainer_id::text || new.date::text, 0));
  end if;
  if new.client_id is not null and new.date is not null then
    perform pg_advisory_xact_lock(hashtextextended('client:' || new.client_id::text || ':' || new.date::text, 0));
  end if;
  return new;
end;
$$;

revoke execute on function public.lock_booking_slot() from public, anon, authenticated;

create or replace function public.enforce_booking_limits()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  session_len constant integer := 60;
  large_group_cap constant integer := 15;
  cap integer;
  used_count integer;
  conflict_exists boolean;
  client_conflict boolean;
  semi_private_cap integer;
  settings jsonb;
  own_cap integer;
begin
  perform pg_advisory_xact_lock(hashtextextended(new.trainer_id::text || new.date::text, 0));
  if new.client_id is not null then
    perform pg_advisory_xact_lock(hashtextextended('client:' || new.client_id::text || ':' || new.date::text, 0));
  end if;

  if new.cancelled_at is not null then
    return new;
  end if;

  if new.overridden_by is not null then
    if auth.role() is distinct from 'service_role'
       and not coalesce(public.is_owner(), false) then
      raise exception 'Only the owner can override a booking capacity or scheduling conflict.';
    end if;
    return new;
  end if;

  select exists (
    select 1 from public.bookings b
    where b.trainer_id = new.trainer_id
      and b.date = new.date
      and b.cancelled_at is null
      and b.id <> new.id
      and abs(b.slot_min - new.slot_min) < session_len
      and (
        b.slot_min <> new.slot_min
        or b.session_type is distinct from new.session_type
        or b.discipline is distinct from new.discipline
      )
  ) into conflict_exists;
  if conflict_exists then
    raise exception 'This coach already has a session that overlaps this time slot.';
  end if;

  select exists (
    select 1 from public.bookings b
    where b.client_id = new.client_id
      and b.date = new.date
      and b.cancelled_at is null
      and b.id <> new.id
      and abs(b.slot_min - new.slot_min) < session_len
  ) into client_conflict;
  if client_conflict then
    raise exception 'This client already has a session that overlaps this time.';
  end if;

  select data -> 'scheduling' into settings from public.platform_settings where id = 'global';
  own_cap := nullif(settings -> 'sessionTypeCaps' ->> new.session_type, '')::integer;
  semi_private_cap := coalesce((settings ->> 'semiPrivateCap')::integer, 4);

  if new.session_type in ('one-on-one', 'assessment-call', 'assessment-in-person') then
    cap := 1;
  elsif own_cap is not null and own_cap > 0 then
    cap := own_cap;
  elsif new.session_type = 'large-group' then
    cap := large_group_cap;
  else
    cap := semi_private_cap;
  end if;

  select count(*) into used_count
    from public.bookings b
    where b.trainer_id = new.trainer_id
      and b.date = new.date
      and b.slot_min = new.slot_min
      and b.cancelled_at is null
      and b.id <> new.id;

  if used_count >= cap then
    raise exception 'This session is already at capacity (%/%).', used_count, cap;
  end if;

  return new;
end;
$$;

revoke execute on function public.enforce_booking_limits() from public, anon, authenticated;

drop trigger if exists trg_00_lock_booking_slot on public.bookings;
create trigger trg_00_lock_booking_slot
  before insert or update of date, slot_min, trainer_id, session_type, discipline, cancelled_at, client_id
  on public.bookings
  for each row
  execute function public.lock_booking_slot();

drop trigger if exists trg_enforce_booking_limits on public.bookings;
create trigger trg_enforce_booking_limits
  before insert or update of date, slot_min, trainer_id, session_type, discipline, cancelled_at, client_id
  on public.bookings
  for each row
  execute function public.enforce_booking_limits();

-- Free physical assessment: one live/completed assessment per client, and
-- a brand-new client cannot skip it. Existing clients with any booking
-- history, an active plan, or a completed assessment stay grandfathered.
create or replace function public.enforce_physical_assessment_booking()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  staff boolean;
  prior_assessment integer;
  grandfathered boolean;
begin
  if new.cancelled_at is not null then
    return new;
  end if;
  if coalesce(new.attendance_status, '') in ('early-cancel', 'late-cancel') then
    return new;
  end if;

  staff := auth.role() = 'service_role' or coalesce(public.is_staff(), false);

  if coalesce(new.is_physical_assessment, false) then
    select count(*) into prior_assessment
      from public.bookings b
     where b.client_id = new.client_id
       and b.id <> new.id
       and coalesce(b.is_physical_assessment, false)
       and b.cancelled_at is null
       and coalesce(b.attendance_status, '') not in ('early-cancel', 'late-cancel');
    if prior_assessment >= 1 and not staff then
      raise exception 'A free physical assessment can be booked only once.';
    end if;
    return new;
  end if;

  if staff then
    return new;
  end if;

  select
    exists (
      select 1 from public.bookings b
      where b.client_id = new.client_id
        and b.id <> new.id
    )
    or exists (
      select 1 from public.clients c
      where c.profile_id = new.client_id
        and (
          c.membership_plan_id is not null
          or exists (
            select 1
            from jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
            where coalesce(e->>'status', '') = 'active'
          )
        )
    )
    or exists (
      select 1 from public.client_records r
      where r.profile_id = new.client_id
        and coalesce(r.data -> 'intake' -> 'physical' ->> 'completed', '') in ('true', 't')
    )
    or exists (
      select 1 from public.bookings b
      where b.client_id = new.client_id
        and coalesce(b.is_physical_assessment, false)
        and b.cancelled_at is null
    )
  into grandfathered;

  if not grandfathered then
    raise exception 'Book the free physical assessment before a regular session.';
  end if;

  return new;
end;
$$;

revoke execute on function public.enforce_physical_assessment_booking() from public, anon, authenticated;

drop trigger if exists trg_enforce_physical_assessment_booking on public.bookings;
create trigger trg_enforce_physical_assessment_booking
  before insert or update of date, slot_min, trainer_id, client_id, cancelled_at, is_physical_assessment, attendance_status
  on public.bookings
  for each row
  execute function public.enforce_physical_assessment_booking();

notify pgrst, 'reload schema';

-- Rollback:
--   Recreate lock_booking_slot() and enforce_booking_limits() from the
--   2026-12-11 text_booking / live definitions (INSERT-only, slot lock).
--   Recreate trg_enforce_booking_limits as BEFORE INSERT.
--   Drop trg_enforce_physical_assessment_booking and the new function.
