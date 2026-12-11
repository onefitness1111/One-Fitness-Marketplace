-- Local check for 20261211120000_text_booking.sql. Never run against the live project.
--   createdb text_booking_test
--   psql -d text_booking_test -f supabase/tests/text_booking_local.sql
-- Stops on the first wrong result.
\set ON_ERROR_STOP 1

create schema if not exists auth;
create or replace function auth.role() returns text
language sql stable as $$ select coalesce(current_setting('test.role', true), 'service_role') $$;
create or replace function auth.uid() returns uuid
language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;

do $$ begin
  create role anon;
  create role authenticated;
  create role service_role;
exception when duplicate_object then null;
end $$;

create table public.profiles (
  id uuid primary key,
  role text,
  name text,
  deleted_at timestamptz
);
create table public.messages (
  id uuid primary key default gen_random_uuid(),
  body text
);
create table public.bookings (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  trainer_id uuid,
  date date,
  slot_min integer,
  session_type text,
  discipline text,
  location jsonb,
  plan_id text,
  duration_min integer,
  attendance_status text,
  cancelled_at timestamptz,
  is_physical_assessment boolean default false
);
create table public.clients (
  profile_id uuid primary key,
  booking_restricted boolean default false,
  balance_cents integer default 0,
  grace_booking_used boolean default false,
  membership_cancels_at date,
  membership_paused boolean default false,
  membership_paused_at date,
  membership_freeze_ends_at date,
  membership_plan_id text,
  plans jsonb default '[]'::jsonb,
  session_count_override integer,
  session_count_override_month text
);
create table public.trainers (
  profile_id uuid primary key,
  coach_name text,
  availability jsonb,
  unavailability jsonb
);
create table public.blocked_time (
  id uuid primary key default gen_random_uuid(),
  trainer_id uuid,
  date date,
  start_min integer,
  end_min integer,
  full_day boolean default false
);
create table public.platform_settings (
  id text primary key,
  data jsonb
);
create table public.membership_plans (
  id text primary key,
  data jsonb
);
create table public.waiver_docs (
  id text primary key,
  data jsonb
);
create table public.waiver_signatures (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  doc_id text,
  document_version_hash text
);
create table public.waitlist (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  client_name text,
  trainer_id uuid,
  trainer_name text,
  date date,
  slot integer,
  session_type text,
  discipline text,
  status text,
  position integer,
  added_at timestamptz,
  requested_at timestamptz
);
create table public.app_config (
  id text primary key,
  min_supported_version text,
  latest_version text,
  update_message text,
  force_update boolean default false,
  app_store_url text
);
create table public.coach_requests (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  kind text,
  status text,
  payload jsonb,
  applied_at timestamptz
);

create or replace function public.is_owner() returns boolean
language sql stable as $$ select coalesce(current_setting('test.owner', true), '') = 'yes' $$;

create or replace function public.client_frozen_until(p_client uuid, p_day date)
returns date
language plpgsql stable as $$
declare
  paused boolean;
  until_day date;
begin
  select coalesce(c.membership_paused, false), c.membership_freeze_ends_at
    into paused, until_day
  from public.clients c
  where c.profile_id = p_client;
  if found and paused then
    return coalesce(until_day, 'infinity'::date);
  end if;
  return null;
end;
$$;

create or replace function public.check_booking_balance(
  p_client uuid,
  p_target text default 'booking',
  p_actor_id uuid default null,
  p_actor_role text default null
)
returns table (
  allowed boolean,
  code text,
  message text,
  balance_cents integer,
  grace_booking_used boolean,
  consume_grace boolean,
  can_override boolean
)
language plpgsql stable as $$
declare
  owed integer := 0;
begin
  select coalesce(c.balance_cents, 0) into owed from public.clients c where c.profile_id = p_client;
  if coalesce(owed, 0) < 0 and coalesce(p_actor_role, 'client') = 'client' then
    return query select false, 'BALANCE_DUE'::text, 'balance'::text, owed, false, false, false;
    return;
  end if;
  return query select true, 'OK'::text, null::text, owed, false, false, false;
end;
$$;

create or replace function public.client_plan_allowance(p_client uuid, p_plan text)
returns integer
language plpgsql stable as $$
declare
  n integer;
begin
  select (e->>'allowance')::integer into n
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client and e->>'planId' = p_plan
  limit 1;
  return n;
end;
$$;

create or replace function public.sessions_toward_booking_limit(p_client uuid, p_plan text, p_except uuid)
returns integer
language plpgsql stable as $$
declare
  n integer;
begin
  select coalesce((e->>'used')::integer, 0) into n
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = p_client and e->>'planId' = p_plan
  limit 1;
  return coalesce(n, 0);
end;
$$;

-- Live capacity trigger, simplified. The migration adds the slot lock to it.
create or replace function public.enforce_booking_limits()
returns trigger
language plpgsql as $$
declare
  n integer;
  cap integer := 4;
begin
  if new.session_type = 'one-on-one' then
    cap := 1;
  end if;
  select count(*) into n
  from public.bookings b
  where b.trainer_id = new.trainer_id
    and b.date = new.date
    and b.slot_min = new.slot_min
    and b.cancelled_at is null
    and b.id is distinct from new.id;
  if n >= cap then
    raise exception 'This session is already at capacity (%/%).', n, cap;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_enforce_booking_limits on public.bookings;
create trigger trg_enforce_booking_limits
  before insert on public.bookings
  for each row execute function public.enforce_booking_limits();

\ir ../migrations/20261211120000_text_booking.sql

-- The capacity trigger now takes the same advisory lock.
do $$
begin
  if position('text-booking-slot-lock' in pg_get_functiondef('public.enforce_booking_limits()'::regprocedure)) = 0 then
    raise exception 'enforce_booking_limits is missing the slot lock';
  end if;
  if position('hashtextextended' in pg_get_functiondef('public.book_by_text(uuid,uuid,date,integer,text,text,text,text,timestamptz)'::regprocedure)) = 0 then
    raise exception 'book_by_text is missing the advisory lock';
  end if;
end $$;

\set client  '00000000-0000-0000-0000-0000000000c1'
\set client2 '00000000-0000-0000-0000-0000000000c2'
\set coach   '00000000-0000-0000-0000-0000000000a1'

insert into public.profiles (id, role, name) values
  (:'client', 'client', 'Jordan Lee'),
  (:'client2', 'client', 'Sam Lee'),
  (:'coach', 'coach', 'Chris Legal');
insert into public.trainers (profile_id, coach_name, availability, unavailability) values (
  :'coach',
  'Coach Chris',
  '[{"sessionType":"semi-private","discipline":"boxing","durationMin":60,"locationName":"Burbank","byDay":{"6":[1020]},"dates":{}}]'::jsonb,
  '[]'::jsonb
);
insert into public.clients (profile_id, membership_plan_id, plans) values (
  :'client',
  'mem',
  '[{"planId":"mem","status":"active","startDate":"2026-01-01","kind":"membership","allowance":8,"used":1}]'::jsonb
);
insert into public.clients (profile_id, membership_plan_id, plans) values (
  :'client2',
  'mem',
  '[{"planId":"mem","status":"active","startDate":"2026-01-01","allowance":8,"used":0}]'::jsonb
);
insert into public.membership_plans (id, data) values
  ('mem', '{"kind":"membership","name":"Monthly","allowedTypes":["semi-private","one-on-one"],"maxSessions":8}'::jsonb),
  ('pkg', '{"kind":"package","name":"Pack","allowedTypes":["semi-private"],"maxSessions":4}'::jsonb);
insert into public.platform_settings (id, data) values (
  'global',
  '{"services":{"offeredSessionTypes":["semi-private","one-on-one","large-group"],"offeredDisciplines":["boxing"]},"scheduling":{"semiPrivateCap":4,"sessionTypeCaps":{"semi-private":4}},"location":{"name":"Burbank"}}'::jsonb
);
insert into public.app_config (id, min_supported_version, latest_version, update_message, app_store_url)
values ('mobile', '1.0.0', '1.0.0', 'hi', 'https://example.com');

-- Saturday 2026-12-12 is outside the cutoff when "now" is the morning of Dec 1.
-- 5:00 PM = 1020. Dec 12 2026 is a Saturday (dow 6).
-- Assertions stay in SQL so they do not depend on psql variable substitution.

create or replace function pg_temp.expect(r jsonb, want_status text, want_reason text)
returns void
language plpgsql as $$
begin
  if r->>'status' is distinct from want_status then
    raise exception 'expected status %, got %', want_status, r;
  end if;
  if want_reason is not null and r->>'reason' is distinct from want_reason then
    raise exception 'expected reason %, got %', want_reason, r;
  end if;
end $$;

select pg_temp.expect(public.book_by_text(
  :'client', :'coach', '2026-12-12', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'booked', null);

select pg_temp.expect(public.book_by_text(
  :'client', :'coach', '2026-12-12', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'duplicate');

-- Restricted.
update public.clients set booking_restricted = true where profile_id = :'client2';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'restricted');
update public.clients set booking_restricted = false where profile_id = :'client2';

-- Frozen.
update public.clients set membership_paused = true, membership_freeze_ends_at = '2026-12-20' where profile_id = :'client2';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'frozen');
update public.clients set membership_paused = false, membership_freeze_ends_at = null where profile_id = :'client2';

-- Unpaid balance, client mode, no grace.
update public.clients set balance_cents = -500 where profile_id = :'client2';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'balance');
update public.clients set balance_cents = 0 where profile_id = :'client2';

-- Waiver required and unsigned.
insert into public.waiver_docs (id, data) values (
  'w1',
  '{"id":"w1","title":"Waiver","body":"I agree","scope":"general","required":true,"archived":false}'::jsonb
);
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'waiver');
insert into public.waiver_signatures (client_id, doc_id, document_version_hash)
select p.id, 'w1', encode(extensions.digest(convert_to('I agree', 'UTF8'), 'sha256'), 'hex')
from public.profiles p
where p.role = 'client';

-- Allowance used up.
update public.clients set plans = '[{"planId":"mem","status":"active","startDate":"2026-01-01","allowance":1,"used":1}]'::jsonb
where profile_id = :'client2';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'no_sessions');
update public.clients set plans = '[{"planId":"mem","status":"active","startDate":"2026-01-01","allowance":8,"used":0}]'::jsonb
where profile_id = :'client2';

-- Horizon: Jan 2 2027 is a Saturday more than 30 days after Dec 1.
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2027-01-02', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'refused', 'horizon');

-- DST, spring forward 2026-03-08. A 5:00 PM PDT session judged from 12:00 PDT
-- is 5 real hours away, so an empty session (4h cutoff) can be booked.
-- Saturday pattern is dow 6; March 14 2026 is a Saturday.
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-03-14', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-03-14 19:00:00+00'::timestamptz
), 'booked', null);

-- 1:00 AM PST on 2026-03-08 is 09:00 UTC. 5:00 AM PDT is 12:00 UTC. 3 real hours,
-- inside the 4h empty cutoff (a wall-clock subtraction would say 4 hours).
update public.trainers set availability = availability || '[{"sessionType":"semi-private","discipline":"boxing","durationMin":60,"locationName":"Burbank","byDay":{},"dates":{"2026-03-08":[300]}}]'::jsonb
where profile_id = :'coach';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-03-08', 300, 'semi-private', 'boxing', null, 'book',
  '2026-03-08 09:00:00+00'::timestamptz
), 'refused', 'cutoff');

-- Occupied session uses the 2h cutoff. 22:30 UTC is 3:30 PM PDT, 90 minutes
-- before the 5:00 PM session client2 just booked.
select pg_temp.expect(public.book_by_text(
  :'client', :'coach', '2026-03-14', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-03-14 22:30:00+00'::timestamptz
), 'refused', 'cutoff');

-- Waitlist makes the slot full. Dec 26 2026 is a Saturday.
insert into public.waitlist (client_id, client_name, trainer_id, trainer_name, date, slot, session_type, discipline, status, position)
values (:'client', 'Jordan Lee', :'coach', 'Coach Chris', '2026-12-26', 1020, 'semi-private', 'boxing', 'waiting', 1);
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-26', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'full', 'waitlist');

select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-26', 1020, 'semi-private', 'boxing', null, 'waitlist',
  '2026-12-01 18:00:00+00'::timestamptz
), 'waitlisted', null);

-- Capacity: one-on-one cap is 1. The second insert is full.
update public.trainers set availability = availability || '[{"sessionType":"one-on-one","discipline":"boxing","durationMin":60,"locationName":"Burbank","byDay":{},"dates":{"2026-12-15":[600]}}]'::jsonb
where profile_id = :'coach';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-12-15', 600, 'one-on-one', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'booked', null);
select pg_temp.expect(public.book_by_text(
  :'client', :'coach', '2026-12-15', 600, 'one-on-one', 'boxing', null, 'book',
  '2026-12-01 18:00:00+00'::timestamptz
), 'full', 'capacity');

-- Fall back, Nov 1 2026. Noon Pacific (after the clock goes back) to 5:00 PM
-- is 5 real hours, so an empty session is still outside the 4h cutoff.
update public.trainers set availability = availability || '[{"sessionType":"semi-private","discipline":"boxing","durationMin":60,"locationName":"Burbank","byDay":{},"dates":{"2026-11-01":[1020]}}]'::jsonb
where profile_id = :'coach';
select pg_temp.expect(public.book_by_text(
  :'client2', :'coach', '2026-11-01', 1020, 'semi-private', 'boxing', null, 'book',
  '2026-11-01 20:00:00+00'::timestamptz
), 'booked', null);

-- anon cannot call the function.
do $$
begin
  begin
    execute 'set role anon';
    perform public.book_by_text(
      '00000000-0000-0000-0000-0000000000c1',
      '00000000-0000-0000-0000-0000000000a1',
      '2026-12-19', 1020, 'semi-private', 'boxing', null, 'book', now()
    );
    raise exception 'anon was able to call book_by_text';
  exception
    when insufficient_privilege then
      null;
  end;
  reset role;
end $$;

-- The switch defaults off.
do $$
declare
  enabled boolean;
  mode text;
begin
  select text_booking_enabled, text_booking_mode into enabled, mode
  from public.app_config where id = 'mobile';
  if enabled is distinct from false then
    raise exception 'text_booking_enabled should default false';
  end if;
  if mode is distinct from 'live' then
    raise exception 'text_booking_mode should default live, got %', mode;
  end if;
end $$;

select 'text_booking_local ok' as result;
