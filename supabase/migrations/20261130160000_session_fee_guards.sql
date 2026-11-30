-- Session fee guards: no fee on past sessions, none during a freeze, never
-- for the exempt client, and one fee per booking locked in before any card
-- is charged.
--
-- What stays the same for a normal upcoming session: 12+ hours before the
-- start is free, 4-12 hours is the late fee ($15 from settings), under 4
-- hours is the short-notice fee ($25 code default while noShowCancelHours is
-- unset), and a no-show is noShowFeeCents ($25 from settings).
--
-- What changes:
--   1. Past sessions. A cancel after the session's start time (Pacific) is
--      free. A fee from marking attendance (late cancel or no-show) is only
--      taken for a session dated today in Pacific time. A late-cancel mark
--      may also be for an upcoming day. Nothing is taken for a session from
--      an earlier day, so marking an old booking can't bring back an old fee.
--   2. Freeze. No session fee while the client is frozen today or on the
--      session's day (the same client_frozen_until rule that blocks
--      booking).
--   3. The exempt client (id starting 5ac0e6b7) is never given a session
--      fee: no card charge, no charges row, no unpaid balance.
--   4. claim_session_fee writes the one charges row for the booking under a
--      lock before the server tries the card, so a second tap or a retry
--      finds it and never creates a second payment.
--
-- Safe to run more than once. No column is dropped. No existing charge,
-- ledger row or balance is changed. Nothing is charged or refunded here.
-- Never reads clients.primary_trainer_id.

-- The client who is never charged. A prefix match on the id; exactly one
-- profile has it.
create or replace function public.session_fee_exempt(p_client uuid)
returns boolean
language sql
immutable
set search_path to 'public'
as $$
  select p_client is not null and p_client::text like '5ac0e6b7%';
$$;

revoke all on function public.session_fee_exempt(uuid) from public, anon, authenticated;
grant execute on function public.session_fee_exempt(uuid) to service_role;

-- Today's date in Pacific time.
create or replace function public.session_fee_today()
returns date
language sql
stable
set search_path to 'public'
as $$
  select (now() at time zone 'America/Los_Angeles')::date;
$$;

revoke all on function public.session_fee_today() from public, anon, authenticated;
grant execute on function public.session_fee_today() to service_role;

-- The cancel clock: the fee for cancelling at p_at a session that starts at
-- p_starts. Same settings and defaults as before.
create or replace function public.session_fee_clock(p_starts timestamptz, p_at timestamptz)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  hours numeric;
  late_hours integer := 12;
  close_hours integer := 4;
  late_cents integer := 1500;
  close_cents integer := 2500;
  sched jsonb;
begin
  select data -> 'scheduling' into sched
  from public.platform_settings
  where id = 'global';

  -- A saved 24-hour / $25 row with no short window is the old default.
  if sched is not null and sched ? 'noShowCancelHours' then
    late_hours := coalesce((sched ->> 'lateCancellationHours')::integer, 12);
    close_hours := coalesce((sched ->> 'noShowCancelHours')::integer, 4);
    late_cents := coalesce((sched ->> 'lateCancellationFeeCents')::integer, 1500);
    close_cents := coalesce((sched ->> 'noShowFeeCents')::integer, 2500);
  end if;

  hours := extract(epoch from (p_starts - p_at)) / 3600.0;
  if hours >= late_hours then
    return jsonb_build_object('cents', 0, 'kind', 'free');
  elsif hours >= close_hours then
    return jsonb_build_object('cents', late_cents, 'kind', 'late');
  end if;
  return jsonb_build_object('cents', close_cents, 'kind', 'close');
end;
$$;

revoke all on function public.session_fee_clock(timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.session_fee_clock(timestamptz, timestamptz) to service_role;

-- Why no fee may be taken for this client on this day, or null.
create or replace function public.session_fee_block(p_client uuid, p_day date)
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if p_client is null then
    return 'missing';
  end if;
  if public.session_fee_exempt(p_client) then
    return 'exempt';
  end if;
  if public.client_frozen_until(p_client, public.session_fee_today()) is not null
     or (p_day is not null and public.client_frozen_until(p_client, p_day) is not null) then
    return 'frozen';
  end if;
  return null;
end;
$$;

revoke all on function public.session_fee_block(uuid, date) from public, anon, authenticated;
grant execute on function public.session_fee_block(uuid, date) to service_role;

-- Fee for a client cancelling now. A session whose start has passed is free.
create or replace function public.cancel_fee_for(p_booking uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  b record;
  starts timestamptz;
  blocked text;
begin
  select date, slot_min, client_id
    into b
  from public.bookings
  where id = p_booking;
  if not found then
    return jsonb_build_object('cents', 0, 'kind', 'missing', 'returnsSession', true);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  starts := (b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0))) at time zone 'America/Los_Angeles';
  if starts <= now() then
    return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'past',
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  return public.session_fee_clock(starts, now())
    || jsonb_build_object('returnsSession', true, 'clientId', b.client_id);
end;
$$;

revoke all on function public.cancel_fee_for(uuid) from public, anon, authenticated;
grant execute on function public.cancel_fee_for(uuid) to service_role;

-- Fee for a coach's attendance mark.
--   early-cancel: free.
--   late-cancel: the cancel clock, measured at the booking's cancelled_at
--     when it has one, otherwise now. Only for a session dated today or
--     later (Pacific). Marked after the start on the same day, it is the
--     short-notice fee, as before.
--   no-show: noShowFeeCents, only for a session dated today (Pacific).
--   A session from an earlier day: nothing.
create or replace function public.attendance_fee_for(p_booking uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  b record;
  starts timestamptz;
  close_cents integer := 2500;
  sched jsonb;
  blocked text;
  today date := public.session_fee_today();
begin
  select date, slot_min, client_id, attendance_status, cancelled_at
    into b
  from public.bookings
  where id = p_booking;
  if not found or b.attendance_status is null then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;
  if b.attendance_status = 'early-cancel' then
    return jsonb_build_object('cents', 0, 'kind', 'free', 'returnsSession', true);
  end if;
  if b.attendance_status not in ('late-cancel', 'no-show') then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', b.attendance_status <> 'no-show', 'clientId', b.client_id);
  end if;

  if b.date is null or b.date < today
     or (b.attendance_status = 'no-show' and b.date <> today) then
    return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'past',
      'returnsSession', b.attendance_status <> 'no-show', 'clientId', b.client_id);
  end if;

  if b.attendance_status = 'late-cancel' then
    starts := (b.date::timestamp + make_interval(mins => coalesce(b.slot_min, 0))) at time zone 'America/Los_Angeles';
    return public.session_fee_clock(starts, coalesce(b.cancelled_at, now()))
      || jsonb_build_object('returnsSession', true, 'clientId', b.client_id);
  end if;

  select data -> 'scheduling' into sched from public.platform_settings where id = 'global';
  if sched is not null and sched ? 'noShowFeeCents' then
    close_cents := coalesce((sched ->> 'noShowFeeCents')::integer, 2500);
  end if;
  return jsonb_build_object('cents', close_cents, 'kind', 'noshow', 'returnsSession', false,
    'clientId', b.client_id);
end;
$$;

revoke all on function public.attendance_fee_for(uuid) from public, anon, authenticated;
grant execute on function public.attendance_fee_for(uuid) to service_role;

-- Locks in the one fee for a booking before any card is tried.
-- Under a per-booking lock: works out the fee, stops if the booking already
-- has a late or no-show charge or an open ledger fee, and otherwise writes
-- the charges row. Returns claimed=true with the row id only to the one
-- caller that wrote it.
create or replace function public.claim_session_fee(p_booking uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  fee jsonb;
  cents integer;
  kind text;
  b record;
  v_name text;
  v_type text;
  v_desc text;
  existing uuid;
  new_id uuid;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee.';
  end if;
  if p_booking is null then
    raise exception 'bookingId is required';
  end if;
  if p_mode not in ('cancel', 'attendance') then
    raise exception 'That is not a session fee.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('session_fee:' || p_booking::text, 0));

  fee := case when p_mode = 'cancel'
    then public.cancel_fee_for(p_booking)
    else public.attendance_fee_for(p_booking) end;
  cents := coalesce((fee ->> 'cents')::integer, 0);
  kind := coalesce(fee ->> 'kind', 'free');
  if cents <= 0 then
    return fee || jsonb_build_object('claimed', false, 'cents', 0);
  end if;

  select id into existing
  from public.charges
  where booking_id = p_booking and type in ('late', 'noshow')
  limit 1;
  if existing is null then
    select id into existing
    from public.client_balance_ledger
    where booking_id = p_booking
      and status <> 'waived'
      and fee_type in ('late', 'close', 'noshow')
    limit 1;
  end if;
  if existing is not null then
    return fee || jsonb_build_object('claimed', false, 'alreadyCharged', true);
  end if;

  select client_id, trainer_id into b from public.bookings where id = p_booking;
  if b.client_id is null then
    raise exception 'That booking has no client.';
  end if;
  select name into v_name from public.profiles where id = b.client_id;
  v_type := case when kind = 'late' then 'late' else 'noshow' end;
  v_desc := case kind
    when 'noshow' then 'No-show fee'
    when 'close' then 'Short-notice cancellation fee'
    else 'Late cancellation fee' end;

  insert into public.charges (
    client_id, client_name, type, date, at, amount, category, description, trainer_id, booking_id
  ) values (
    b.client_id, coalesce(v_name, ''), v_type,
    (now() at time zone 'utc')::date,
    to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    cents::numeric / 100, 'fee', v_desc, b.trainer_id, p_booking
  )
  on conflict do nothing
  returning id into new_id;

  if new_id is null then
    return fee || jsonb_build_object('claimed', false, 'alreadyCharged', true);
  end if;

  return fee || jsonb_build_object(
    'claimed', true,
    'chargeId', new_id,
    'clientId', b.client_id,
    'trainerId', b.trainer_id,
    'description', v_desc
  );
end;
$$;

revoke all on function public.claim_session_fee(uuid, text) from public, anon, authenticated;
grant execute on function public.claim_session_fee(uuid, text) to service_role;

-- Unpaid session fee onto the balance. Unchanged, except it never records a
-- fee for the exempt client, and never records a booking's fee while the
-- client is frozen today or on the session's day. Only session fee types
-- (late, close, noshow) are accepted, as before, so a failed membership or
-- package charge still can't land on balance_cents through here.
create or replace function public.record_unpaid_fee(
  p_client uuid,
  p_type text,
  p_amount_cents integer,
  p_booking uuid,
  p_created_by uuid,
  p_stripe_payment_intent text,
  p_stripe_payment_method text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  existing uuid;
  new_id uuid;
  new_balance integer;
  dollars text;
  v_related_at timestamptz;
  v_session_label text;
  v_plan_id text;
  v_plan_name text;
  v_day date;
  blocked text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee.';
  end if;
  if p_client is null then
    raise exception 'Choose a client.';
  end if;
  if p_type not in ('late', 'close', 'noshow') then
    raise exception 'That is not a session fee.';
  end if;
  if p_amount_cents is null or p_amount_cents <= 0 then
    raise exception 'The fee amount is missing.';
  end if;

  -- A booking fee follows the session rules. A fee with no booking (the
  -- manual charge) only skips the exempt client.
  if p_booking is not null then
    select b.date into v_day from public.bookings b where b.id = p_booking;
    blocked := public.session_fee_block(p_client, v_day);
  elsif public.session_fee_exempt(p_client) then
    blocked := 'exempt';
  end if;
  if blocked is not null then
    select coalesce(balance_cents, 0) into new_balance
    from public.clients where profile_id = p_client;
    return jsonb_build_object(
      'ledgerId', null,
      'balanceCents', coalesce(new_balance, 0),
      'amountCents', 0,
      'alreadyRecorded', true,
      'skipped', true,
      'reason', blocked
    );
  end if;

  if p_booking is not null then
    select id into existing
    from public.client_balance_ledger
    where booking_id = p_booking
      and status <> 'waived'
      and fee_type in ('late', 'close', 'noshow')
    limit 1;
    if existing is not null then
      select coalesce(balance_cents, 0) into new_balance
      from public.clients where profile_id = p_client;
      return jsonb_build_object(
        'ledgerId', existing,
        'balanceCents', coalesce(new_balance, 0),
        'amountCents', p_amount_cents,
        'alreadyRecorded', true
      );
    end if;

    select
      (b.date::timestamp at time zone 'America/Los_Angeles'),
      nullif(b.session_type, ''),
      nullif(b.plan_id, '')
    into v_related_at, v_session_label, v_plan_id
    from public.bookings b
    where b.id = p_booking;
  end if;

  if v_plan_id is not null then
    select nullif(mp.data->>'name', '') into v_plan_name
    from public.membership_plans mp
    where mp.id = v_plan_id;
  end if;

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, booking_id, created_by, status,
    stripe_payment_intent_id, stripe_payment_method_id,
    related_at, session_label, plan_id, plan_name
  ) values (
    p_client, p_type, p_amount_cents, -p_amount_cents, p_booking, p_created_by, 'unpaid',
    nullif(p_stripe_payment_intent, ''), nullif(p_stripe_payment_method, ''),
    v_related_at, v_session_label, v_plan_id, v_plan_name
  )
  returning id into new_id;

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) - p_amount_cents
   where profile_id = p_client
  returning balance_cents into new_balance;

  dollars := to_char((abs(coalesce(new_balance, 0)))::numeric / 100, 'FM999990.00');
  insert into public.client_notices (client_id, kind, plan_id, title, body)
  values (
    p_client,
    'balance_due',
    new_id::text,
    'Outstanding balance',
    'You have an outstanding balance of $' || dollars || '. Please pay your balance to book sessions.'
  );

  return jsonb_build_object(
    'ledgerId', new_id,
    'balanceCents', coalesce(new_balance, 0),
    'amountCents', p_amount_cents,
    'alreadyRecorded', false
  );
end;
$$;

revoke all on function public.record_unpaid_fee(uuid, text, integer, uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.record_unpaid_fee(uuid, text, integer, uuid, uuid, text, text) to service_role;

notify pgrst, 'reload schema';
