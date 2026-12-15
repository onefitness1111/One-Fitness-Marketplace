-- After a session starts, a coach may only check in or mark a no-show.
-- Do not apply this to the live database until the owner says so.
-- This does not charge anyone, refund anyone, or rewrite a fee already saved.
--
-- Before the start, the rule from 20261215020000 stays:
--   Owner Late Cancel is the late fee at any time.
--   Coach Late Cancel is the late fee when the session is more than the
--   short-notice window away (noShowCancelHours, default 4). Inside that
--   window, before the start, the mark is refused.
-- After the start:
--   A coach may set Check-in or No Show only. Late Cancel, Early Cancel,
--   clearing a mark, cancelling, and moving the session are refused.
--   The owner may still do all of those. A client cancelling their own
--   session is not this rule.
--   A no-show is still noShowFeeCents inside 48 hours after the start, and
--   nothing after that. Check-in is still no fee.
--
-- This file replaces attendance_fee_quote and the coach lock. Applying
-- 20261215010000 or 20261215020000 first is unnecessary. Applying them and
-- then this file is also safe.
--
-- Safe to run more than once. No charge, balance, or saved fee is rewritten.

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
  -- save one inside the short-notice window before the start, or at all
  -- after the start. Those refusals happen before this quote runs.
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

create or replace function public.reject_coach_late_cancel_window()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  role text;
  starts timestamptz;
  old_starts timestamptz;
  close_hours integer := 4;
  sched jsonb;
  raw text;
  after_start_message constant text := 'Only Check-in and No Show are available after the session starts. Ask the owner.';
begin
  if auth.role() = 'service_role' or auth.uid() is null then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  role := public.current_user_role();
  if role is distinct from 'coach' then
    if tg_op = 'DELETE' then
      return old;
    end if;
    return new;
  end if;

  if tg_op = 'DELETE' then
    if old.date is null then
      return old;
    end if;
    starts := public.session_fee_starts_at(old.date, old.slot_min);
    if now() >= starts then
      raise exception using message = after_start_message, hint = 'coach-after-start-locked';
    end if;
    return old;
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

  if tg_op = 'UPDATE' and old.date is not null then
    old_starts := public.session_fee_starts_at(old.date, old.slot_min);
    if now() >= old_starts then
      if new.attendance_status is distinct from old.attendance_status
         and coalesce(new.attendance_status, '') not in ('checked-in', 'attended', 'no-show') then
        raise exception using message = after_start_message, hint = 'coach-after-start-locked';
      end if;
      if new.date is distinct from old.date
         or new.slot_min is distinct from old.slot_min
         or (new.cancelled_at is not null and old.cancelled_at is null) then
        raise exception using message = after_start_message, hint = 'coach-after-start-locked';
      end if;
    end if;
  end if;

  if tg_op = 'INSERT' and now() >= starts then
    raise exception using message = after_start_message, hint = 'coach-after-start-locked';
  end if;

  if new.attendance_status = 'late-cancel'
     and (tg_op = 'INSERT' or old.attendance_status is distinct from 'late-cancel')
     and now() < starts
     and now() >= starts - make_interval(hours => close_hours) then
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
  before insert or update or delete on public.bookings
  for each row execute function public.reject_coach_late_cancel_window();
