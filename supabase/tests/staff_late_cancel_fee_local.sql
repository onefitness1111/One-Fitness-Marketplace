-- Local check for 20261215010000_staff_late_cancel_is_late_fee.sql.
-- Never run against the live project.
--   createdb staff_late_cancel_fee_test
--   psql -d staff_late_cancel_fee_test -f supabase/tests/staff_late_cancel_fee_local.sql
-- A mark saved before this migration keeps its old amount. A new coach or
-- owner Late Cancel is the late fee whenever it is marked. A client
-- cancelling their own session is unchanged.
\set ON_ERROR_STOP 1
create schema if not exists auth;
create or replace function auth.role() returns text language sql stable as $$ select coalesce(nullif(current_setting('test.role', true), ''), 'service_role') $$;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
do $$ begin create role authenticated; create role anon; create role service_role; exception when others then null; end $$;
create table public.profiles (id uuid primary key, role text, name text, first_name text, email text, phone text, deleted_at timestamptz);
create table public.trainers (profile_id uuid primary key);
create table public.membership_plans (id text primary key, data jsonb);
create table public.platform_settings (id text primary key, data jsonb);
create table public.clients (profile_id uuid primary key, membership_paused boolean default false, membership_paused_at date, membership_freeze_ends_at date, balance_cents integer default 0, stripe_customer_id text);
create table public.coach_requests (id uuid primary key default gen_random_uuid(), client_id uuid, kind text, status text, payload jsonb, applied_at timestamptz);
create table public.bookings (
  id uuid primary key default gen_random_uuid(), client_id uuid, trainer_id uuid, date date, slot_min int,
  session_type text, plan_id text, attendance_status text, cancelled_at timestamptz, attendance_marked_at timestamptz,
  client_started_at timestamptz, is_staff boolean default false, is_physical_assessment boolean default false
);
create table public.charges (
  id uuid primary key default gen_random_uuid(), client_id uuid, client_name text, type text, date date, at text,
  amount numeric, category text, description text, plan_id text, plan_name text, trainer_id uuid, trainer_name text,
  slot int, created_at timestamptz default now(), stripe_payment_intent_id text, waived_at timestamptz, waived_by text,
  booking_id uuid, payment_method_id text
);
create unique index charges_one_fee_per_booking on public.charges (booking_id) where booking_id is not null and type in ('late','noshow');
create table public.client_balance_ledger (
  id uuid primary key default gen_random_uuid(), client_id uuid, fee_type text, amount_cents int, booking_id uuid,
  created_by uuid, status text, stripe_payment_intent_id text, stripe_payment_method_id text, stripe_charge_id text,
  created_at timestamptz default now(), paid_at timestamptz, waived_by uuid, waived_at timestamptz, delta_cents int,
  plan_id text, plan_name text, related_at timestamptz, description text, source_ref text, session_label text
);
create unique index client_balance_ledger_one_booking on public.client_balance_ledger (booking_id)
  where booking_id is not null and status <> 'waived' and fee_type in ('late','close','noshow');
create unique index client_balance_ledger_source_ref on public.client_balance_ledger (client_id, source_ref) where source_ref is not null;
create table public.client_notices (id uuid primary key default gen_random_uuid(), client_id uuid, kind text, plan_id text, title text, body text);
insert into platform_settings values (
  'global',
  '{"scheduling":{"lateCancellationHours":12,"noShowCancelHours":4,"lateCancellationFeeCents":1500,"noShowFeeCents":2500}}'
);

create or replace function public.client_frozen_until(p_client uuid, p_day date)
returns date language plpgsql stable as $$
declare paused boolean; from_day date; until_day date;
begin
  if p_client is null or p_day is null then return null; end if;
  select coalesce(c.membership_paused, false), c.membership_paused_at, c.membership_freeze_ends_at
    into paused, from_day, until_day
  from public.clients c where c.profile_id = p_client;
  if found and (paused or from_day is not null) then
    if (from_day is null or p_day >= from_day) and (until_day is null or p_day < until_day) then
      return coalesce(until_day, 'infinity'::date);
    end if;
  end if;
  return null;
end $$;

create or replace function public.current_user_role() returns text
language sql stable as $$ select 'owner' $$;

\ir ../migrations/20261130160000_session_fee_guards.sql
\ir ../migrations/20261201014000_session_fee_48h_rules.sql
\ir ../migrations/20261204120000_attendance_fee_saved_status.sql

\set c  '00000000-0000-0000-0000-0000000000c1'
\set fz '00000000-0000-0000-0000-0000000000f1'
\set t  '00000000-0000-0000-0000-0000000000aa'
insert into profiles(id, role, name, first_name, email, phone) values
  (:'c','client','Violet Lane','Violet','violet.lane@example.com','555-010-0199'),
  (:'fz','client','Fran Stone','Fran','fran.stone@example.com','555-010-0177'),
  (:'t','coach','Coach Chris',null,null,null);
insert into trainers values (:'t');
insert into clients(profile_id) values (:'c');
insert into clients(profile_id, membership_paused, membership_paused_at) values (:'fz', true, (now() at time zone 'America/Los_Angeles')::date - 30);

create or replace function pg_temp.book(p_client uuid, p_start timestamptz) returns uuid language plpgsql as $f$
declare pt timestamp := p_start at time zone 'America/Los_Angeles'; bid uuid;
begin
  insert into bookings(client_id, trainer_id, date, slot_min)
  values (p_client, '00000000-0000-0000-0000-0000000000aa', pt::date,
          extract(hour from pt)::int * 60 + extract(minute from pt)::int)
  returning id into bid;
  return bid;
end $f$;

create or replace function pg_temp.note(p_booking uuid) returns text language sql as $$
  select body from public.coach_fee_notes where booking_id = p_booking order by created_at desc limit 1
$$;

-- Marks saved under the old quote. Applying the new migration must not
-- rewrite them.
create temp table old_marks(label text primary key, bid uuid, cents int, kind text, amount numeric, charge_type text, description text);
do $$
declare
  close_id uuid;
  free_id uuid;
  claim jsonb;
begin
  close_id := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '3 hours');
  update bookings set attendance_status = 'late-cancel' where id = close_id;
  claim := public.claim_session_fee(close_id, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' then
    raise exception 'old 3h late cancel should still be the $25 short-notice fee before the migration: %', claim;
  end if;
  insert into old_marks
  select 'close-3h', close_id, (claim->>'cents')::int, claim->>'kind', ch.amount, ch.type, ch.description
  from charges ch where ch.booking_id = close_id;

  free_id := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '13 hours');
  update bookings set attendance_status = 'late-cancel' where id = free_id;
  claim := public.claim_session_fee(free_id, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'old 13h late cancel should be free before the migration: %', claim;
  end if;
  insert into old_marks(label, bid, cents, kind) values ('free-13h', free_id, 0, claim->>'kind');
end $$;

\ir ../migrations/20261215010000_staff_late_cancel_is_late_fee.sql
\ir ../migrations/20261215010000_staff_late_cancel_is_late_fee.sql

do $$
declare
  claim jsonb;
  row old_marks%rowtype;
  ch record;
  fresh uuid;
  note text;
  client_cancel uuid;
begin
  select * into row from old_marks where label = 'close-3h';
  claim := public.claim_session_fee(row.bid, 'attendance');
  if (claim->>'cents')::int <> row.cents or claim->>'kind' <> row.kind then
    raise exception 'migration rewrote a saved short-notice late cancel: %', claim;
  end if;
  select amount, type, description into ch from charges where booking_id = row.bid;
  if ch.amount is distinct from row.amount or ch.type is distinct from row.charge_type or ch.description is distinct from row.description then
    raise exception 'migration changed the old charge row';
  end if;

  select * into row from old_marks where label = 'free-13h';
  claim := public.claim_session_fee(row.bid, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'migration filled in an old free late cancel: %', claim;
  end if;
  if exists (select 1 from charges where booking_id = row.bid) then
    raise exception 'old free late cancel gained a charge';
  end if;

  -- New staff marks are the late fee at every time.
  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '3 hours');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' or claim->>'claimed' <> 'true' then
    raise exception 'new 3h late cancel: %', claim;
  end if;
  note := pg_temp.note(fresh);
  if note not like 'A $15.00 late%fee was added for Violet. The session is back on their plan.'
     or note like '%short-notice%' or note like '%$25%' then
    raise exception 'new 3h note: %', note;
  end if;
  if note like '%@%' or note like '%555%' or note like '%Lane%' then
    raise exception 'note leaked contact details: %', note;
  end if;
  if (select type from charges where booking_id = fresh) <> 'late'
     or (select description from charges where booking_id = fresh) <> 'Late cancellation fee'
     or (select amount from charges where booking_id = fresh) <> 15.00 then
    raise exception 'new 3h charge was not the late fee';
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '13 hours');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' then
    raise exception 'new 13h late cancel should be $15, not free: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '5 hours');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'new 5h late cancel: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '6 hours');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'late cancel after the start: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '3 days');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' then
    raise exception 'late cancel after 48 hours should still be the late fee: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000f1', now() + interval '1 hour');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'frozen' or claim->>'claimed' = 'true' then
    raise exception 'frozen late cancel charged: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '1 hour');
  update bookings set attendance_status = 'early-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'early cancel charged: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'noshow' or claim->>'returnsSession' <> 'false' then
    raise exception 'no-show inside 48h changed: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '3 days');
  update bookings set attendance_status = 'no-show' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'after-48h' then
    raise exception 'no-show after 48h changed: %', claim;
  end if;

  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '2 days');
  update bookings set attendance_status = 'no-show' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'future' then
    raise exception 'future no-show changed: %', claim;
  end if;

  -- Client self-cancel keeps 12h free, 4–12h $15, under 4h $25.
  client_cancel := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '13 hours');
  claim := public.claim_session_fee(client_cancel, 'cancel');
  if (claim->>'cents')::int <> 0 then
    raise exception 'client cancel 13h ahead should be free: %', claim;
  end if;
  client_cancel := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '5 hours');
  claim := public.claim_session_fee(client_cancel, 'cancel');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'client cancel 5h ahead should be $15: %', claim;
  end if;
  client_cancel := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '3 hours');
  claim := public.claim_session_fee(client_cancel, 'cancel');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' then
    raise exception 'client cancel 3h ahead should stay $25: %', claim;
  end if;

  -- The saved late fee is what staff Late Cancel uses. The client short window stays $25.
  update platform_settings
     set data = '{"scheduling":{"lateCancellationHours":12,"noShowCancelHours":4,"lateCancellationFeeCents":1800,"noShowFeeCents":2500}}'
   where id = 'global';
  fresh := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '30 minutes');
  update bookings set attendance_status = 'late-cancel' where id = fresh;
  claim := public.claim_session_fee(fresh, 'attendance');
  if (claim->>'cents')::int <> 1800 or claim->>'kind' <> 'late' then
    raise exception 'staff late cancel did not use the saved late fee: %', claim;
  end if;
  note := pg_temp.note(fresh);
  if note not like 'A $18.00 late%fee was added for Violet.%' or note like '%short-notice%' then
    raise exception 'custom late fee note: %', note;
  end if;
  client_cancel := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '3 hours');
  claim := public.claim_session_fee(client_cancel, 'cancel');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' then
    raise exception 'client short-notice cancel followed the late fee: %', claim;
  end if;
  client_cancel := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '5 hours');
  claim := public.claim_session_fee(client_cancel, 'cancel');
  if (claim->>'cents')::int <> 1800 or claim->>'kind' <> 'late' then
    raise exception 'client 5h cancel should use the saved late fee: %', claim;
  end if;

  if has_function_privilege('anon', 'public.attendance_fee_quote(uuid, text, timestamptz)', 'execute')
     or has_function_privilege('authenticated', 'public.attendance_fee_quote(uuid, text, timestamptz)', 'execute')
     or has_function_privilege('public', 'public.attendance_fee_quote(uuid, text, timestamptz)', 'execute') then
    raise exception 'attendance_fee_quote is callable by a public role';
  end if;
  if not has_function_privilege('service_role', 'public.attendance_fee_quote(uuid, text, timestamptz)', 'execute') then
    raise exception 'service_role cannot execute attendance_fee_quote';
  end if;
end $$;

\echo ALL CHECKS PASSED
