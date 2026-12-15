-- Staff Late Cancel is the late fee, whenever it is marked.
-- Do not apply this to the live database until the owner says so.
-- This does not charge anyone, refund anyone, or rewrite a fee already saved.
--
-- A coach or owner marking Late Cancel is lateCancellationFeeCents
-- (default $15), at any time: days ahead, inside 4 hours, after the start,
-- or days later. The session still goes back on the plan.
-- A freeze, a missing booking, and a mark from before fees went live
-- are still no fee.
--
-- Unchanged:
--   A client cancelling their own session (cancel_fee_for and
--   session_fee_clock): 12 hours or more out is free, 4 to 12 hours is the
--   late fee, under 4 hours is the no-show amount ($25 by default).
--   A no-show is still noShowFeeCents, and only inside 48 hours after the start.
--   Early cancel is still free.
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

  -- Coach or owner Late Cancel: the late fee, whenever it is marked.
  -- Do not use the client clock. Under 4 hours is not the no-show amount,
  -- and a mark far ahead or after 48 hours is not free.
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
