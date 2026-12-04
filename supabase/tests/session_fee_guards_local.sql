-- Local check for 20261130160000_session_fee_guards.sql. Never run against
-- the live project. Uses a throwaway database with stub tables:
--   createdb fee_guards_test
--   psql -d fee_guards_test -f supabase/tests/session_fee_guards_local.sql
-- Stops with an error if any amount or skip is wrong.
\set ON_ERROR_STOP 1
create schema if not exists auth;
create or replace function auth.role() returns text language sql stable as $$ select coalesce(current_setting('test.role', true), 'service_role') $$;
do $$ begin create role authenticated; create role anon; create role service_role; exception when others then null; end $$;
create table public.profiles (id uuid primary key, role text, name text);
create table public.trainers (profile_id uuid primary key);
create table public.membership_plans (id text primary key, data jsonb);
create table public.platform_settings (id text primary key, data jsonb);
create table public.clients (profile_id uuid primary key, membership_paused boolean default false, membership_paused_at date, membership_freeze_ends_at date, balance_cents integer default 0, stripe_customer_id text);
create table public.coach_requests (id uuid primary key default gen_random_uuid(), client_id uuid, kind text, status text, payload jsonb, applied_at timestamptz);
create table public.bookings (id uuid primary key default gen_random_uuid(), client_id uuid, trainer_id uuid, date date, slot_min int, session_type text, plan_id text, attendance_status text, cancelled_at timestamptz);
create table public.charges (id uuid primary key default gen_random_uuid(), client_id uuid, client_name text, type text, date date, at text, amount numeric, category text, description text, plan_id text, plan_name text, trainer_id uuid, trainer_name text, slot int, created_at timestamptz default now(), stripe_payment_intent_id text, waived_at timestamptz, waived_by text, booking_id uuid, payment_method_id text);
create unique index charges_one_fee_per_booking on public.charges (booking_id, type) where booking_id is not null and type in ('late','noshow');
create table public.client_balance_ledger (id uuid primary key default gen_random_uuid(), client_id uuid, fee_type text, amount_cents int, booking_id uuid, created_by uuid, status text, stripe_payment_intent_id text, stripe_payment_method_id text, stripe_charge_id text, created_at timestamptz default now(), paid_at timestamptz, waived_by uuid, waived_at timestamptz, delta_cents int, plan_id text, plan_name text, related_at timestamptz, description text, source_ref text, session_label text);
create unique index client_balance_ledger_one_booking on public.client_balance_ledger (booking_id) where booking_id is not null and status <> 'waived' and fee_type in ('late','close','noshow');
create table public.client_notices (id uuid primary key default gen_random_uuid(), client_id uuid, kind text, plan_id text, title text, body text);
-- live settings keys (no noShowCancelHours)
insert into platform_settings values ('global', '{"scheduling":{"lateCancellationHours":12,"lateCancellationFeeCents":1500,"noShowFeeCents":2500}}');

-- client_frozen_until, copied from 20261125120000_freeze_booking_block_and_held_sessions.sql
create or replace function public.client_frozen_until(p_client uuid, p_day date)
returns date
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  paused boolean;
  from_day date;
  until_day date;
  req_until date;
begin
  if p_client is null or p_day is null then
    return null;
  end if;

  select coalesce(c.membership_paused, false),
         nullif(c.membership_paused_at::text, '')::date,
         nullif(c.membership_freeze_ends_at::text, '')::date
    into paused, from_day, until_day
  from public.clients c
  where c.profile_id = p_client;

  if found and (paused or from_day is not null) then
    if (from_day is null or p_day >= from_day)
       and (until_day is null or p_day < until_day) then
      return coalesce(until_day, 'infinity'::date);
    end if;
  end if;

  select max((r.payload->>'to')::date)
    into req_until
  from public.coach_requests r
  where r.client_id = p_client
    and r.kind = 'freeze_membership'
    and r.status = 'approved'
    and r.applied_at is null
    and coalesce(r.payload->>'from', '') ~ '^\d{4}-\d{2}-\d{2}$'
    and coalesce(r.payload->>'to', '') ~ '^\d{4}-\d{2}-\d{2}$'
    and p_day >= (r.payload->>'from')::date
    and p_day < (r.payload->>'to')::date;

  return req_until;
end;
$$;

\ir ../migrations/20261130160000_session_fee_guards.sql
-- twice: safe to rerun
\ir ../migrations/20261130160000_session_fee_guards.sql
\set c  '00000000-0000-0000-0000-0000000000c1'
\set fz '00000000-0000-0000-0000-0000000000f1'
\set fs '00000000-0000-0000-0000-0000000000f2'
\set ex '5ac0e6b7-0000-0000-0000-000000000001'
\set t  '00000000-0000-0000-0000-0000000000aa'
insert into profiles values (:'c','client','A'),(:'fz','client','B'),(:'fs','client','C'),(:'ex','client','D'),(:'t','coach','E');
insert into trainers values (:'t');
insert into clients(profile_id) values (:'c'),(:'ex');
-- frozen now (open-ended) / freeze scheduled to start in 3 days
insert into clients(profile_id, membership_paused, membership_paused_at) values (:'fz', true, (now() at time zone 'America/Los_Angeles')::date - 1);
insert into clients(profile_id, membership_paused, membership_paused_at, membership_freeze_ends_at) values (:'fs', false, (now() at time zone 'America/Los_Angeles')::date + 3, (now() at time zone 'America/Los_Angeles')::date + 10);
create temp table cases(label text, client uuid, start_at timestamptz, status text, mode text, cancelled timestamptz);
insert into cases values
 ('C1 cancel 13h ahead -> free', :'c', now() + interval '13 hours', null, 'cancel', null),
 ('C2 cancel 8h ahead -> $15 late', :'c', now() + interval '8 hours', null, 'cancel', null),
 ('C3 cancel 2h ahead -> $25 close', :'c', now() + interval '2 hours', null, 'cancel', null),
 ('C4 cancel 10 min after start -> $0 past', :'c', now() - interval '10 minutes', null, 'cancel', null),
 ('C5 cancel booking 5 days ago -> $0 past', :'c', now() - interval '5 days', null, 'cancel', null),
 ('C6 frozen client cancel 2h ahead -> $0', :'fz', now() + interval '2 hours', null, 'cancel', null),
 ('C7 exempt client cancel 2h ahead -> $0', :'ex', now() + interval '2 hours', null, 'cancel', null),
 ('C8 session inside scheduled freeze, 4 days out, cancel -> $0', :'fs', now() + interval '4 days', null, 'cancel', null),
 ('C9 freeze starts in 3 days, session in 2h -> $25 close', :'fs', now() + interval '2 hours', null, 'cancel', null),
 ('A1 no-show today -> $25', :'c', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute', 'no-show', 'attendance', null),
 ('A2 no-show booking yesterday -> $0 past', :'c', now() - interval '1 day', 'no-show', 'attendance', null),
 ('A3 no-show old booking -> $0 past', :'c', now() - interval '20 days', 'no-show', 'attendance', null),
 ('A4 late-cancel today, cancelled 6h before start -> $15', :'c', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute', 'late-cancel', 'attendance', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute' - interval '6 hours'),
 ('A5 late-cancel today marked after start, no cancel time -> $25 close', :'c', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute', 'late-cancel', 'attendance', null),
 ('A6 late-cancel old booking -> $0 past', :'c', now() - interval '3 days', 'late-cancel', 'attendance', null),
 ('A7 no-show frozen client today -> $0', :'fz', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute', 'no-show', 'attendance', null),
 ('A8 no-show exempt client today -> $0', :'ex', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles' + interval '1 minute', 'no-show', 'attendance', null),
 ('A9 early-cancel -> free', :'c', now() + interval '1 day', 'early-cancel', 'attendance', null),
 ('A10 no-show marked for a future day -> $0', :'c', now() + interval '2 days', 'no-show', 'attendance', null);
create temp table res(label text, bid uuid, out jsonb);
do $$ declare r record; bid uuid; pt timestamp; begin
  for r in select * from cases loop
    pt := r.start_at at time zone 'America/Los_Angeles';
    insert into bookings(client_id, trainer_id, date, slot_min, attendance_status, cancelled_at)
      values (r.client, '00000000-0000-0000-0000-0000000000aa', pt::date, extract(hour from pt)::int*60 + extract(minute from pt)::int, r.status, r.cancelled)
      returning id into bid;
    insert into res values (r.label, bid, public.claim_session_fee(bid, r.mode));
  end loop; end $$;
do $$ declare bad text; begin
  select string_agg(label, '; ') into bad from res
  where (out->>'cents')::int <> (regexp_match(label, '-> \$?(\d+)'))[1]::int * case when label ~ '-> \$' then 100 else 1 end
    and label ~ '-> \$?\d';
  if bad is not null then raise exception 'amount mismatch: %', bad; end if;
  if exists (select 1 from res where label ~ '(frozen|exempt|past|-> free|-> \$0)' and out->>'claimed' = 'true') then
    raise exception 'a skipped case was claimed';
  end if;
end $$;
select label, out->>'cents' cents, out->>'kind' kind, coalesce(out->>'reason','') reason, out->>'claimed' claimed from res order by label;
\echo --- second claim on every booking (double tap) must never claim again
select count(*) filter (where (public.claim_session_fee(bid, case when label like 'C%' then 'cancel' else 'attendance' end))->>'claimed' = 'true') as reclaimed from res;
\echo --- cancel then attendance on the same booking (cross-type) must not claim twice
do $$ declare bid uuid; a jsonb; b jsonb; begin
  insert into bookings(client_id, trainer_id, date, slot_min) values ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000aa',(now() at time zone 'America/Los_Angeles')::date, 23*60+59) returning id into bid;
  a := public.claim_session_fee(bid, 'cancel');
  update bookings set attendance_status='no-show' where id=bid;
  b := public.claim_session_fee(bid, 'attendance');
  raise notice 'X1 first claimed=% second claimed=% already=%', a->>'claimed', b->>'claimed', b->>'alreadyCharged';
end $$;
\echo --- charges rows: exempt/frozen/past must have none
select c.label, count(ch.id) rows from res c left join charges ch on ch.booking_id=c.bid group by c.label order by c.label;
\echo --- record_unpaid_fee guards
select (public.record_unpaid_fee(:'ex','late',1500,null,null,null,null))->>'skipped' exempt_manual_skipped;
select (public.record_unpaid_fee(:'fz','late',1500,(select bid from res where label like 'A7%'),null,null,null))->>'skipped' frozen_booking_skipped;
select (public.record_unpaid_fee(:'fz','late',1500,null,null,null,null))->>'alreadyRecorded' frozen_manual_records_false_means_recorded;
select (public.record_unpaid_fee(:'c','noshow',2500,(select bid from res where label like 'A1 %'),null,null,null))->>'alreadyRecorded' normal_records;
select count(*) exempt_ledger_rows from client_balance_ledger where client_id=:'ex';
select balance_cents exempt_balance from clients where profile_id=:'ex';
\echo --- non service role is refused
set test.role = 'authenticated';
do $$ begin perform public.claim_session_fee(gen_random_uuid(), 'cancel'); raise notice 'R1 NOT refused'; exception when others then raise notice 'R1 refused: %', sqlerrm; end $$;

\echo === exemption removed: a mark after go-live charges the old prefix
set test.role = 'service_role';
create or replace function public.current_user_role() returns text language sql stable as $$ select 'owner' $$;
\ir ../migrations/20261204120000_attendance_fee_saved_status.sql
do $$
declare
  ex uuid := '5ac0e6b7-0000-0000-0000-000000000001';
  bid uuid;
  pt timestamp := (now() - interval '1 hour') at time zone 'America/Los_Angeles';
  claim jsonb;
begin
  if public.session_fee_exempt(ex) then
    raise exception 'prefix client is still exempt';
  end if;
  insert into bookings(client_id, trainer_id, date, slot_min)
  values (ex, '00000000-0000-0000-0000-0000000000aa', pt::date,
          extract(hour from pt)::int * 60 + extract(minute from pt)::int)
  returning id into bid;
  update bookings set attendance_status = 'no-show' where id = bid;
  claim := public.claim_session_fee(bid, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'claimed' <> 'true' then
    raise exception 'prefix client was not charged after go-live: %', claim;
  end if;
  if (public.record_unpaid_fee(ex, 'late', 1500, null, null, null, null))->>'skipped' = 'true' then
    raise exception 'manual fee still skipped the prefix client';
  end if;
end $$;
