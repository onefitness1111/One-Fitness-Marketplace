-- Additive privacy RPCs. Safe to apply while older phones still read the
-- tables directly. Does not change any policy.
--
-- booking_open_spots returns only occupancy counts. No client id, name,
-- notes, or other private booking fields.

drop function if exists public.booking_open_spots(date, date);

create or replace function public.booking_open_spots(p_from date, p_to date)
returns table (
  trainer_id uuid,
  date date,
  slot_min integer,
  session_type text,
  discipline text,
  seats integer,
  booked_count integer,
  waiting integer
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_from date;
  v_to date;
begin
  if auth.uid() is null then
    return;
  end if;
  if public.current_user_role() is null then
    return;
  end if;

  v_from := coalesce(p_from, current_date);
  v_to := coalesce(p_to, v_from + 90);
  if v_to < v_from then
    v_to := v_from;
  end if;
  if v_to > v_from + 120 then
    v_to := v_from + 120;
  end if;

  return query
  with seat_rows as (
    select
      b.trainer_id,
      b.date,
      b.slot_min,
      coalesce(b.session_type, '') as session_type,
      coalesce(b.discipline, '') as discipline,
      count(*)::integer as seats
    from public.bookings b
    where b.trainer_id is not null
      and b.date between v_from and v_to
      and b.cancelled_at is null
      and b.attendance_status is distinct from 'early-cancel'
      and b.attendance_status is distinct from 'late-cancel'
    group by b.trainer_id, b.date, b.slot_min, coalesce(b.session_type, ''), coalesce(b.discipline, '')
  ),
  wait_rows as (
    select
      w.trainer_id,
      w.date,
      w.slot as slot_min,
      count(*)::integer as waiting
    from public.waitlist w
    where w.trainer_id is not null
      and w.date between v_from and v_to
      and w.status = 'waiting'
    group by w.trainer_id, w.date, w.slot
  )
  select
    coalesce(s.trainer_id, w.trainer_id) as trainer_id,
    coalesce(s.date, w.date) as date,
    coalesce(s.slot_min, w.slot_min) as slot_min,
    coalesce(s.session_type, '') as session_type,
    coalesce(s.discipline, '') as discipline,
    coalesce(s.seats, 0) as seats,
    coalesce(s.seats, 0) as booked_count,
    coalesce(w.waiting, 0) as waiting
  from seat_rows s
  full join wait_rows w
    on w.trainer_id = s.trainer_id
   and w.date = s.date
   and w.slot_min = s.slot_min;
end;
$$;

comment on function public.booking_open_spots(date, date) is
  'Busy slots and waitlist counts for open spots. No other client name, phone, email, or id.';

revoke all on function public.booking_open_spots(date, date) from public;
revoke all on function public.booking_open_spots(date, date) from anon;
revoke all on function public.booking_open_spots(date, date) from authenticated;
grant execute on function public.booking_open_spots(date, date) to authenticated;

create or replace function public.check_coupon(p_code text)
returns table (
  id text,
  code text,
  type text,
  percent_off integer,
  flat_off_cents integer,
  duration text,
  duration_in_months integer
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  needle text := upper(btrim(coalesce(p_code, '')));
begin
  if auth.uid() is null or needle = '' then
    return;
  end if;
  if public.current_user_role() is null then
    return;
  end if;

  return query
  select
    c.id,
    c.data->>'code',
    coalesce(nullif(c.data->>'type', ''), 'percent'),
    case
      when coalesce(c.data->>'percentOff', '') ~ '^[0-9]+$'
        then (c.data->>'percentOff')::integer
      else 0
    end,
    case
      when coalesce(c.data->>'flatOffCents', '') ~ '^[0-9]+$'
        then (c.data->>'flatOffCents')::integer
      else 0
    end,
    coalesce(nullif(c.data->>'duration', ''), 'once'),
    case
      when coalesce(c.data->>'durationInMonths', '') ~ '^[0-9]+$'
        then (c.data->>'durationInMonths')::integer
      else 1
    end
  from public.coupons c
  where upper(btrim(coalesce(c.data->>'code', ''))) = needle
    and lower(coalesce(c.data->>'archived', 'false')) not in ('true', 't', '1')
  order by c.id
  limit 1;
end;
$$;

comment on function public.check_coupon(text) is
  'Checks one coupon code for the signed-in caller. Does not list other codes.';

revoke all on function public.check_coupon(text) from public;
revoke all on function public.check_coupon(text) from anon;
revoke all on function public.check_coupon(text) from authenticated;
grant execute on function public.check_coupon(text) to authenticated;

notify pgrst, 'reload schema';

-- Rollback:
--   drop function if exists public.booking_open_spots(date, date);
--   drop function if exists public.check_coupon(text);
--   Recreate the 20261214235000 versions if that file was applied.
