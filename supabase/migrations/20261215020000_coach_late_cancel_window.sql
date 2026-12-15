-- Coach Late Cancel is locked in the last few hours before the session starts.
-- Do not apply this to the live database until the owner says so.
-- This does not charge anyone, refund anyone, or rewrite a fee already saved.
--
-- Who can mark Late Cancel, and what it costs:
--   Owner: the late fee (lateCancellationFeeCents, default $15) at any time,
--   including inside the short-notice window and after the session starts.
--   Coach: the same late fee when the session is more than the short-notice
--   window away (noShowCancelHours, default 4). Inside that window, before
--   the start, the mark is refused. Once the session has started, a coach
--   may mark Late Cancel again, and it is still the late fee. That is the
--   same amount a staff Late Cancel already used after the start.
--   Client cancelling their own session is unchanged: 12 hours or more is
--   free, 4 to 12 hours is the late fee, under 4 hours is the no-show amount.
--   A no-show is still noShowFeeCents, and only inside 48 hours after the start.
--
-- This replaces attendance_fee_quote from 20261215010000. Applying that
-- file first and then this one is safe. Applying only this one is enough,
-- because it installs the same fee quote and adds the coach lock.
--
-- Safe to run more than once. Nothing is dropped. No charge, balance,
-- or saved fee decision is rewritten.

create or replace function public.attendance_fee_quote(
  p_booking uuid,
  p_status text,
  p_at timestamptz
)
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
  sched jsonb;
  blocked text;
  effective timestamptz := public.attendance_fee_effective_from();
  returns_session boolean := p_status is distinct from 'no-show';
begin
  if p_booking is null or p_status is null or p_status = '' then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;

  select date, slot_min, client_id
    into b
  from public.bookings
  where id = p_booking;

  if not found or b.date is null then
    return jsonb_build_object('cents', 0, 'kind', 'missing', 'returnsSession', returns_session,
      'clientId', b.client_id);
  end if;

  if effective is null or p_at is null or p_at < effective then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', 'before-fee-effective',
      'returnsSession', returns_session, 'clientId', b.client_id);
  end if;

  if p_status = 'early-cancel' then
    return jsonb_build_object('cents', 0, 'kind', 'free', 'returnsSession', true,
      'clientId', b.client_id);
  end if;

  if p_status not in ('late-cancel', 'no-show') then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true,
      'clientId', b.client_id);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', returns_session, 'clientId', b.client_id);
  end if;

  select data -> 'scheduling' into sched from public.platform_settings where id = 'global';
  if sched is not null then
    late_cents := coalesce((sched ->> 'lateCancellationFeeCents')::integer, 1500);
    noshow_cents := coalesce((sched ->> 'noShowFeeCents')::integer, 2500);
  end if;

  -- A Late Cancel that was allowed to save is the late fee. A coach cannot
  -- save one inside the short-notice window before the start; that refusal
  -- happens before this quote runs. A client cancel does not use this quote.
  if p_status = 'late-cancel' then
    if late_cents > 0 then
      return jsonb_build_object('cents', late_cents, 'kind', 'late', 'returnsSession', true,
        'clientId', b.client_id);
    end if;
    return jsonb_build_object('cents', 0, 'kind', 'free', 'returnsSession', true,
      'clientId', b.client_id);
  end if;

  starts := public.session_fee_starts_at(b.date, b.slot_min);
  window_open := p_at < starts + interval '48 hours';

  if b.date > public.session_fee_today() then
    return jsonb_build_object('cents', 0, 'kind', 'future', 'reason', 'future',
      'returnsSession', false, 'clientId', b.client_id);
  end if;
  if window_open then
    return jsonb_build_object('cents', noshow_cents, 'kind', 'noshow', 'returnsSession', false,
      'clientId', b.client_id);
  end if;
  return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'after-48h',
    'returnsSession', false, 'clientId', b.client_id);
end;
$$;

revoke all on function public.attendance_fee_quote(uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.attendance_fee_quote(uuid, text, timestamptz) to service_role;

-- Refuses a coach Late Cancel in the short-notice window before the start.
-- The owner, the server, and a coach marking after the start are not refused.
create or replace function public.reject_coach_late_cancel_window()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  starts timestamptz;
  close_hours integer := 4;
  sched jsonb;
  raw text;
  role text;
begin
  if tg_op = 'UPDATE' and new.attendance_status is not distinct from old.attendance_status then
    return new;
  end if;
  if new.attendance_status is distinct from 'late-cancel' then
    return new;
  end if;
  if auth.role() = 'service_role' or auth.uid() is null then
    return new;
  end if;

  role := public.current_user_role();
  if role = 'owner' or role is distinct from 'coach' then
    return new;
  end if;
  if new.date is null then
    return new;
  end if;

  select data -> 'scheduling' into sched
  from public.platform_settings
  where id = 'global';
  if sched is not null and sched ? 'noShowCancelHours' then
    raw := sched ->> 'noShowCancelHours';
    if raw ~ '^[0-9]+$' then
      close_hours := raw::integer;
    end if;
  end if;

  starts := public.session_fee_starts_at(new.date, new.slot_min);
  if now() < starts and now() >= starts - make_interval(hours => close_hours) then
    raise exception using
      message = 'Late Cancel isn''t available within ' || close_hours::text || ' hours of the session. Ask the owner.',
      hint = 'coach-late-cancel-locked';
  end if;
  return new;
end;
$$;

revoke all on function public.reject_coach_late_cancel_window() from public, anon, authenticated;

drop trigger if exists reject_coach_late_cancel_window on public.bookings;
create trigger reject_coach_late_cancel_window
  before insert or update of attendance_status on public.bookings
  for each row execute function public.reject_coach_late_cancel_window();
