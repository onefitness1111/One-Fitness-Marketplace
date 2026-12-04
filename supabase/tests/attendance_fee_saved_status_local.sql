-- Local check for 20261204120000_attendance_fee_saved_status.sql.
-- Never run against the live project.
--   createdb attendance_fee_saved_test
--   psql -d attendance_fee_saved_test -f supabase/tests/attendance_fee_saved_status_local.sql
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
insert into platform_settings values ('global', '{"scheduling":{"lateCancellationHours":12,"lateCancellationFeeCents":1500,"noShowFeeCents":2500}}');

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
\ir ../migrations/20261204120000_attendance_fee_saved_status.sql

\set c  '00000000-0000-0000-0000-0000000000c1'
\set ex '5ac0e6b7-0000-0000-0000-000000000001'
\set fz '00000000-0000-0000-0000-0000000000f1'
\set t  '00000000-0000-0000-0000-0000000000aa'
insert into profiles(id, role, name, first_name, email, phone) values
  (:'c','client','Alex Morgan','Alex','alex.morgan@example.com','555-010-0199'),
  (:'ex','client','Sam Rivera','Sam','sam.rivera@example.com','555-010-0188'),
  (:'fz','client','Fran Stone','Fran','fran.stone@example.com','555-010-0177'),
  (:'t','coach','Coach Chris',null,null,null);
insert into trainers values (:'t');
insert into clients(profile_id) values (:'c'),(:'ex');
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

do $$
declare
  ex uuid := '5ac0e6b7-0000-0000-0000-000000000001';
  noshow uuid;
  flipped uuid;
  early uuid;
  late15 uuid;
  late0 uuid;
  late_after uuid;
  late_old uuid;
  old_mark uuid;
  future uuid;
  frozen uuid;
  ledger_id uuid;
  claim jsonb;
  direct jsonb;
  balance integer;
  note text;
begin
  if public.session_fee_exempt(ex) then
    raise exception 'prefix client is still exempt';
  end if;
  if public.attendance_fee_effective_from() is null then
    raise exception 'go-live timestamp was not set';
  end if;

  noshow := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = noshow;
  claim := public.claim_session_fee(noshow, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'noshow' or claim->>'claimed' <> 'true' then
    raise exception 'no-show quote was not saved: %', claim;
  end if;
  if claim->>'savedStatus' <> 'no-show' then
    raise exception 'saved status missing: %', claim;
  end if;
  note := pg_temp.note(noshow);
  if note is distinct from 'A $25.00 no-show fee was added for Alex.' then
    raise exception 'coach note %', note;
  end if;
  if note like '%Morgan%' or note like '%@%' or note like '%555%' then
    raise exception 'coach note leaked contact details: %', note;
  end if;
  if (select client_name from charges where booking_id = noshow) <> 'Alex' then
    raise exception 'charge row used more than a first name';
  end if;

  -- The live status changes. The saved quote does not, until the recorder runs.
  alter table public.bookings disable trigger attendance_fee_record;
  update bookings set attendance_status = 'checked-in' where id = noshow;
  direct := public.attendance_fee_for(noshow);
  claim := public.claim_session_fee(noshow, 'attendance');
  if direct->>'kind' <> 'none' then
    raise exception 'a direct read should see checked-in, got %', direct;
  end if;
  if (claim->>'cents')::int <> 2500 or claim->>'claimed' <> 'true' or claim->>'savedStatus' <> 'no-show' then
    raise exception 'claim re-read the status: %', claim;
  end if;
  alter table public.bookings enable trigger attendance_fee_record;

  flipped := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '2 hours');
  update bookings set attendance_status = 'no-show' where id = flipped;
  update bookings set attendance_status = 'checked-in' where id = flipped;
  claim := public.claim_session_fee(flipped, 'attendance');
  if claim->>'reason' <> 'waived' or (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'check-in did not waive the pending fee: %', claim;
  end if;
  if (select waived_at from charges where booking_id = flipped) is null then
    raise exception 'pending charge was not waived';
  end if;
  note := pg_temp.note(flipped);
  if note is distinct from 'Alex checked in. The pending fee was waived.' then
    raise exception 'waiver note %', note;
  end if;

  early := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '3 hours');
  update bookings set attendance_status = 'no-show' where id = early;
  update bookings set attendance_status = 'early-cancel' where id = early;
  claim := public.claim_session_fee(early, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'early cancel still charged: %', claim;
  end if;
  if (select returns_session from attendance_fee_decisions where booking_id = early) is not true then
    raise exception 'early cancel did not give the session back';
  end if;
  note := pg_temp.note(early);
  if note is distinct from 'No fee for Alex. The session is back on their plan.' then
    raise exception 'early-cancel note %', note;
  end if;
  if (select waived_at from charges where booking_id = early) is null then
    raise exception 'early cancel left the no-show charge pending';
  end if;

  ledger_id := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '30 minutes');
  update bookings set attendance_status = 'no-show' where id = ledger_id;
  perform public.record_unpaid_fee('00000000-0000-0000-0000-0000000000c1', 'noshow', 2500, ledger_id, null, null, null);
  select balance_cents into balance from clients where profile_id = '00000000-0000-0000-0000-0000000000c1';
  if balance <> -2500 then raise exception 'ledger did not post, balance %', balance; end if;
  update bookings set attendance_status = 'attended' where id = ledger_id;
  select balance_cents into balance from clients where profile_id = '00000000-0000-0000-0000-0000000000c1';
  if balance <> 0 then raise exception 'attended did not reverse the balance, %', balance; end if;
  if exists (select 1 from client_balance_ledger where booking_id = ledger_id and status = 'unpaid' and fee_type = 'noshow') then
    raise exception 'unpaid no-show ledger survived check-in';
  end if;

  late15 := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '5 hours');
  update bookings set attendance_status = 'late-cancel' where id = late15;
  claim := public.claim_session_fee(late15, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' or claim->>'returnsSession' <> 'true' then
    raise exception '5h late cancel: %', claim;
  end if;

  late0 := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '13 hours');
  update bookings set attendance_status = 'late-cancel' where id = late0;
  claim := public.claim_session_fee(late0, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception '13h late cancel charged: %', claim;
  end if;

  late_after := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '6 hours');
  update bookings set attendance_status = 'late-cancel' where id = late_after;
  claim := public.claim_session_fee(late_after, 'attendance');
  if (claim->>'cents')::int <> 1500 or claim->>'kind' <> 'late' then
    raise exception 'late cancel inside 48h should be $15, got %', claim;
  end if;

  late_old := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '3 days');
  update bookings set attendance_status = 'no-show' where id = late_old;
  claim := public.claim_session_fee(late_old, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'after-48h' then
    raise exception 'no-show outside 48h charged: %', claim;
  end if;
  if exists (select 1 from charges where booking_id = late_old and waived_at is null) then
    raise exception 'outside-window no-show created a charge';
  end if;

  future := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() + interval '2 days');
  update bookings set attendance_status = 'no-show' where id = future;
  claim := public.claim_session_fee(future, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'future' then
    raise exception 'future no-show charged: %', claim;
  end if;

  frozen := pg_temp.book('00000000-0000-0000-0000-0000000000f1', now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = frozen;
  claim := public.claim_session_fee(frozen, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'reason' <> 'frozen' or claim->>'claimed' = 'true' then
    raise exception 'frozen client charged: %', claim;
  end if;

  -- A status written while the recorder is off is not backfilled.
  alter table public.bookings disable trigger attendance_fee_record;
  old_mark := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = old_mark;
  alter table public.bookings enable trigger attendance_fee_record;
  claim := public.claim_session_fee(old_mark, 'attendance');
  if claim->>'reason' <> 'before-fee-effective' or (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'old mark was backfilled: %', claim;
  end if;
  if exists (select 1 from charges where booking_id = old_mark) then
    raise exception 'old mark created a charge';
  end if;

  -- The former exempt client follows the same rule after go-live.
  noshow := pg_temp.book(ex, now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = noshow;
  claim := public.claim_session_fee(noshow, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'claimed' <> 'true' then
    raise exception 'prefix client was not charged after go-live: %', claim;
  end if;
  note := pg_temp.note(noshow);
  if note is distinct from 'A $25.00 no-show fee was added for Sam.' then
    raise exception 'prefix note %', note;
  end if;
  if (public.record_unpaid_fee(ex, 'late', 1500, null, null, null, null))->>'skipped' = 'true' then
    raise exception 'manual fee still skipped the prefix client';
  end if;

  late15 := pg_temp.book(ex, now() + interval '3 hours');
  claim := public.claim_session_fee(late15, 'cancel');
  if (claim->>'cents')::int <> 2500 or claim->>'kind' <> 'close' or claim->>'claimed' <> 'true' then
    raise exception 'prefix cancel was not charged: %', claim;
  end if;

  -- Moving go-live forward does not charge a mark, and moving it back does not backfill.
  update public.session_fee_rule_dates set starts_at = now() + interval '2 days' where rule = 'attendance_fee_effective';
  future := pg_temp.book('00000000-0000-0000-0000-0000000000c1', now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = future;
  claim := public.claim_session_fee(future, 'attendance');
  if claim->>'reason' <> 'before-fee-effective' or exists (select 1 from charges where booking_id = future and waived_at is null and amount > 0) then
    raise exception 'mark before go-live created a fee: %', claim;
  end if;
  update public.session_fee_rule_dates set starts_at = now() - interval '1 minute' where rule = 'attendance_fee_effective';
  claim := public.claim_session_fee(future, 'attendance');
  if (claim->>'cents')::int <> 0 or claim->>'claimed' = 'true' then
    raise exception 'moving go-live back filled in an old mark: %', claim;
  end if;
  update bookings set attendance_status = 'checked-in' where id = future;
  update bookings set attendance_status = 'no-show' where id = future;
  claim := public.claim_session_fee(future, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'claimed' <> 'true' then
    raise exception 'a new mark after go-live was not charged: %', claim;
  end if;

  if exists (
    select 1 from pg_proc
    where pronamespace = 'public'::regnamespace
      and proname in ('claim_session_fee','attendance_fee_quote','attendance_fee_record','session_fee_exempt','coach_fee_note_text')
      and pg_get_functiondef(oid) ilike '%primary_trainer_id%'
  ) then
    raise exception 'a fee function reads primary_trainer_id';
  end if;
end $$;

\echo ALL CHECKS PASSED
