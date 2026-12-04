-- Local check for 20261201014000_session_fee_48h_rules.sql and
-- 20261201014100_auto_noshow_cron.sql, on top of the already-live
-- 20261130160000_session_fee_guards.sql. Section 6 checks
-- 20261201040000_unmarked_session_warning.sql (and that the warning timer
-- file does not move go-live). Never run against the live project.
-- Uses a throwaway database with stub tables:
--   createdb fee_48h_test
--   psql -d fee_48h_test -f supabase/tests/session_fee_48h_rules_local.sql
-- Stops with an error if any amount, mark, skip or permission is wrong.
\set ON_ERROR_STOP 1
create schema if not exists auth;
create or replace function auth.role() returns text language sql stable as $$ select coalesce(nullif(current_setting('test.role', true), ''), 'service_role') $$;
create or replace function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
do $$ begin create role authenticated; create role anon; create role service_role; exception when others then null; end $$;
create table public.profiles (id uuid primary key, role text, name text, deleted_at timestamptz);
create table public.trainers (profile_id uuid primary key);
create table public.membership_plans (id text primary key, data jsonb);
create table public.platform_settings (id text primary key, data jsonb);
create table public.clients (profile_id uuid primary key, membership_paused boolean default false, membership_paused_at date, membership_freeze_ends_at date, balance_cents integer default 0, stripe_customer_id text);
create table public.coach_requests (id uuid primary key default gen_random_uuid(), client_id uuid, kind text, status text, payload jsonb, applied_at timestamptz);
create table public.bookings (id uuid primary key default gen_random_uuid(), client_id uuid, trainer_id uuid, date date, slot_min int, session_type text, plan_id text, attendance_status text, cancelled_at timestamptz, attendance_marked_at timestamptz, client_started_at timestamptz, is_staff boolean default false, is_physical_assessment boolean default false);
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

-- current_user_role, same shape as live (profiles.role for auth.uid(), not deleted)
create or replace function public.current_user_role() returns text language sql stable security definer set search_path to 'public' as $$
  select p.role from public.profiles p where p.id = auth.uid() and p.deleted_at is null $$;

\ir ../migrations/20261130160000_session_fee_guards.sql
\ir ../migrations/20261201014000_session_fee_48h_rules.sql
-- twice: safe to rerun
\ir ../migrations/20261201014000_session_fee_48h_rules.sql

\set c  '00000000-0000-0000-0000-0000000000c1'
\set c2 '00000000-0000-0000-0000-0000000000c2'
\set fz '00000000-0000-0000-0000-0000000000f1'
\set fs '00000000-0000-0000-0000-0000000000f2'
\set ex '5ac0e6b7-0000-0000-0000-000000000001'
\set t  '00000000-0000-0000-0000-0000000000aa'
\set o  '00000000-0000-0000-0000-0000000000bb'
insert into profiles(id, role, name) values (:'c','client','A'),(:'c2','client','A2'),(:'fz','client','B'),(:'fs','client','C'),(:'ex','client','D'),(:'t','coach','E'),(:'o','owner','F');
insert into trainers values (:'t');
insert into clients(profile_id) values (:'c'),(:'c2'),(:'ex');
insert into clients(profile_id, membership_paused, membership_paused_at) values (:'fz', true, (now() at time zone 'America/Los_Angeles')::date - 30);
insert into clients(profile_id, membership_paused, membership_paused_at, membership_freeze_ends_at) values (:'fs', false, (now() at time zone 'America/Los_Angeles')::date + 3, (now() at time zone 'America/Los_Angeles')::date + 10);

create temp table k as select
  (date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles') as midnight,
  greatest(now() - interval '10 minutes', date_trunc('day', now() at time zone 'America/Los_Angeles') at time zone 'America/Los_Angeles') as started;

-- Books one session for a client starting at p_start (rounded to the minute).
create or replace function pg_temp.book(p_client uuid, p_start timestamptz, p_status text default null, p_extra text default null) returns uuid language plpgsql as $f$
declare pt timestamp := p_start at time zone 'America/Los_Angeles'; bid uuid;
begin
  insert into bookings(client_id, trainer_id, date, slot_min, attendance_status, cancelled_at, is_physical_assessment)
  values (p_client, '00000000-0000-0000-0000-0000000000aa', pt::date, extract(hour from pt)::int*60 + extract(minute from pt)::int, p_status,
          case when p_extra = 'cancelled' then now() end, p_extra = 'assessment')
  returning id into bid;
  return bid;
end $f$;

\echo === 1. before the automatic no-show is switched on (no go-live row)
create temp table pre as select pg_temp.book(:'c', now() - interval '3 days', 'no-show') bid, pg_temp.book(:'c2', now() - interval '50 hours') unmarked;
do $$ declare r record; begin
  select * into r from pre;
  if (public.attendance_fee_for(r.bid)->>'cents')::int <> 0 then raise exception 'old no-show charged before go-live'; end if;
  if exists (select 1 from public.auto_noshow_due(100)) then raise exception 'something due before go-live'; end if;
  raise notice 'PRE ok: no go-live row -> old no-show $0, nothing due';
end $$;

\echo === 2. go-live: apply the cron migration (twice), then move go-live 5 days back for the test
\ir ../migrations/20261201014100_auto_noshow_cron.sql
select starts_at as first_go_live from session_fee_rule_dates where rule = 'auto_noshow' \gset
\ir ../migrations/20261201014100_auto_noshow_cron.sql
do $$ begin
  if (select count(*) from session_fee_rule_dates) <> 1 then raise exception 'go-live row duplicated'; end if;
end $$;
select (starts_at = :'first_go_live'::timestamptz) as rerun_kept_first_go_live from session_fee_rule_dates;
-- TEST ONLY: pretend it went live 5 days ago, so sessions 3 days old are "after go-live" and 6+ days old are "before".
update session_fee_rule_dates set starts_at = now() - interval '5 days' where rule = 'auto_noshow';

\echo === 3. client cancel and coach/owner marks (fee claimed right after the mark)
create temp table cases(label text, client uuid, start_at timestamptz, status text, mode text, cancelled timestamptz);
insert into cases
 select 'C1 client cancel 13h ahead -> free', :'c'::uuid, now() + interval '13 hours', null, 'cancel', null::timestamptz
 union all select 'C2 client cancel 5h ahead -> $15 late', :'c', now() + interval '5 hours', null, 'cancel', null
 union all select 'C3 client cancel 3h ahead -> $25 close', :'c', now() + interval '3 hours', null, 'cancel', null
 union all select 'C4 client cancel after start today -> $25 close', :'c', started, null, 'cancel', null from k
 union all select 'C5 client cancel booking from 5 days ago -> $0 past', :'c', now() - interval '5 days', null, 'cancel', null
 union all select 'C6 frozen client cancel after start -> $0', :'fz', started, null, 'cancel', null from k
 union all select 'C7 exempt client cancel 3h ahead -> $0', :'ex', now() + interval '3 hours', null, 'cancel', null
 union all select 'C8 session inside scheduled freeze, cancel -> $0', :'fs', now() + interval '4 days', null, 'cancel', null
 union all select 'A1 coach no-show today -> $25 noshow', :'c', midnight + interval '1 minute', 'no-show', 'attendance', null from k
 union all select 'A2 coach no-show 30h after start -> $25 noshow', :'c', now() - interval '30 hours', 'no-show', 'attendance', null
 union all select 'A3 coach no-show 20 days ago, before go-live -> $0 past', :'c', now() - interval '20 days', 'no-show', 'attendance', null
 union all select 'A3b coach no-show 3 days ago, after go-live -> $25 noshow', :'c', now() - interval '3 days', 'no-show', 'attendance', null
 -- A4's cancelled_at is 14h before the start (the clock would say free). The mark is after the start, so it is $15.
 union all select 'A4 coach late-cancel 6h after start, cancel time ignored -> $15 late', :'c', now() - interval '6 hours', 'late-cancel', 'attendance', now() - interval '20 hours'
 union all select 'A4b coach late-cancel 13h ahead -> free', :'c', now() + interval '13 hours', 'late-cancel', 'attendance', null
 union all select 'A4c coach late-cancel 5h ahead -> $15 late', :'c', now() + interval '5 hours', 'late-cancel', 'attendance', null
 union all select 'A4d coach late-cancel 3h ahead -> $25 close', :'c', now() + interval '3 hours', 'late-cancel', 'attendance', null
 -- cancelled_at would be a $25 clock reading. The fee is asked for now, 13h ahead, so it is free.
 union all select 'A4e coach late-cancel 13h ahead, old cancel time ignored -> free', :'c', now() + interval '13 hours', 'late-cancel', 'attendance', now() + interval '10 hours'
 -- cancelled_at would be a free clock reading. The fee is asked for now, 3h ahead, so it is $25.
 union all select 'A4f coach late-cancel 3h ahead, old cancel time ignored -> $25 close', :'c', now() + interval '3 hours', 'late-cancel', 'attendance', now() - interval '10 hours'
 union all select 'A5 coach late-cancel after start today -> $15 late', :'c', started, 'late-cancel', 'attendance', null from k
 union all select 'A6 coach late-cancel 47h after start -> $15 late', :'c', now() - interval '47 hours', 'late-cancel', 'attendance', null
 union all select 'A7 coach late-cancel 3 days after start -> $0 past', :'c', now() - interval '3 days', 'late-cancel', 'attendance', null
 union all select 'A8 frozen client no-show today -> $0', :'fz', midnight + interval '1 minute', 'no-show', 'attendance', null from k
 union all select 'A8b exempt client late-cancel 30h after start -> $0', :'ex', now() - interval '30 hours', 'late-cancel', 'attendance', null
 union all select 'A8c frozen client late-cancel 3h ahead -> $0', :'fz', now() + interval '3 hours', 'late-cancel', 'attendance', null
 union all select 'A8d exempt client late-cancel 13h ahead -> $0', :'ex', now() + interval '13 hours', 'late-cancel', 'attendance', null
 union all select 'A9 early-cancel -> free', :'c', now() - interval '20 hours', 'early-cancel', 'attendance', null
 union all select 'A9b check-in -> $0 none', :'c', now() - interval '20 hours', 'checked-in', 'attendance', null
 union all select 'A10 no-show marked for a future day -> $0', :'c', now() + interval '2 days', 'no-show', 'attendance', null;

create temp table res(label text, bid uuid, out jsonb);
do $$ declare r record; bid uuid; begin
  for r in select * from cases loop
    bid := pg_temp.book(r.client, r.start_at, r.status);
    update bookings set cancelled_at = r.cancelled where id = bid;
    insert into res values (r.label, bid, public.claim_session_fee(bid, r.mode));
  end loop; end $$;
select label, out->>'cents' cents, out->>'kind' kind, coalesce(out->>'reason','') reason, out->>'returnsSession' returns_session, out->>'claimed' claimed from res order by label;

do $$ declare bad text; begin
  select string_agg(label || ' got ' || coalesce(out->>'cents','?'), '; ') into bad from res
  where (out->>'cents')::int <> case when label ~ '-> free' then 0 else (regexp_match(label, '-> \$(\d+)'))[1]::int * 100 end;
  if bad is not null then raise exception 'amount mismatch: %', bad; end if;
  select string_agg(label, '; ') into bad from res
  where label ~ '-> \$\d+ (late|close|noshow)' and out->>'kind' <> (regexp_match(label, '-> \$\d+ (\w+)'))[1];
  if bad is not null then raise exception 'kind mismatch: %', bad; end if;
  if exists (select 1 from res where label ~ '(frozen|exempt|-> free|-> \$0)' and out->>'claimed' = 'true') then raise exception 'a $0 case was claimed'; end if;
  if exists (select 1 from res where label !~ '(frozen|exempt|-> free|-> \$0)' and out->>'claimed' is distinct from 'true') then raise exception 'a fee case was not claimed'; end if;
  -- session use: late cancel and a short-notice cancel give the session back, no-show uses it
  if exists (select 1 from res where out->>'kind' = 'late' and out->>'returnsSession' <> 'true') then raise exception 'late cancel used the session'; end if;
  if exists (select 1 from res where out->>'kind' = 'close' and out->>'returnsSession' <> 'true') then raise exception 'short-notice fee used the session'; end if;
  if exists (select 1 from res where out->>'kind' = 'free' and out->>'returnsSession' <> 'true') then raise exception 'free cancel used the session'; end if;
  if exists (select 1 from res where out->>'kind' = 'noshow' and out->>'returnsSession' <> 'false') then raise exception 'no-show gave the session back'; end if;
end $$;

\echo === 4. automatic 48-hour no-show
create temp table auto(label text, bid uuid, expect_due boolean, expect_status text);
insert into auto values
 ('N1 unmarked, started 50h ago, after go-live', pg_temp.book(:'c2', now() - interval '50 hours'), true, 'no-show'),
 ('N2 unmarked, started 6 days ago, before go-live', pg_temp.book(:'c2', now() - interval '6 days'), false, null),
 ('N3 unmarked, started 30h ago (inside 48h)', pg_temp.book(:'c2', now() - interval '30 hours'), false, null),
 ('N4 coach late-cancel 3 days ago, no fee', pg_temp.book(:'c2', now() - interval '3 days', 'late-cancel'), false, 'late-cancel'),
 ('N5 old-app sweep no-show, no fee, 50h ago, after go-live', pg_temp.book(:'c2', now() - interval '50 hours' - interval '1 minute', 'no-show'), true, 'no-show'),
 ('N6 checked-in 50h ago', pg_temp.book(:'c2', now() - interval '50 hours', 'checked-in'), false, 'checked-in'),
 ('N7 frozen client unmarked 50h ago', pg_temp.book(:'fz', now() - interval '50 hours'), false, null),
 ('N8 exempt client unmarked 50h ago', pg_temp.book(:'ex', now() - interval '50 hours'), false, null),
 ('N9 coach-cancelled session 50h ago', pg_temp.book(:'c2', now() - interval '50 hours', null, 'cancelled'), false, null),
 ('N10 physical assessment 50h ago', pg_temp.book(:'c2', now() - interval '50 hours', null, 'assessment'), false, null),
 ('N11 sweep no-show 6 days ago, before go-live', pg_temp.book(:'c2', now() - interval '6 days', 'no-show'), false, 'no-show'),
 ('N12 early-cancel 50h ago', pg_temp.book(:'c2', now() - interval '50 hours', 'early-cancel'), false, 'early-cancel');
insert into auto select 'N13 coach no-show already charged (A3b)', bid, false, 'no-show' from res where label like 'A3b%';

create temp table due1 as select booking_id from public.auto_noshow_due(100);
-- what the auto-noshow-48h function does for each due booking
create temp table autores(bid uuid, mark jsonb, claim jsonb);
do $$ declare d record; m jsonb; begin
  for d in select booking_id from due1 loop
    m := public.auto_noshow_mark(d.booking_id);
    insert into autores values (d.booking_id, m, case when m->>'due' = 'true' then public.claim_session_fee(d.booking_id, 'attendance') end);
  end loop; end $$;
select a.label, (d.booking_id is not null) due, ar.mark->>'marked' newly_marked, ar.claim->>'cents' cents, ar.claim->>'claimed' claimed, b.attendance_status status_now
from auto a join bookings b on b.id = a.bid left join due1 d on d.booking_id = a.bid left join autores ar on ar.bid = a.bid order by a.label;

do $$ declare bad text; begin
  select string_agg(a.label, '; ') into bad from auto a left join due1 d on d.booking_id = a.bid where (d.booking_id is not null) <> a.expect_due;
  if bad is not null then raise exception 'due mismatch: %', bad; end if;
  select string_agg(a.label, '; ') into bad from auto a join bookings b on b.id = a.bid where b.attendance_status is distinct from a.expect_status;
  if bad is not null then raise exception 'status mismatch: %', bad; end if;
  select string_agg(a.label, '; ') into bad from auto a join autores r on r.bid = a.bid
   where (r.claim->>'cents')::int <> 2500 or r.claim->>'claimed' <> 'true' or r.claim->>'returnsSession' <> 'false';
  if bad is not null then raise exception 'auto no-show not $25 / not claimed / session not used: %', bad; end if;
  if (select mark->>'marked' from autores r join auto a on a.bid = r.bid where a.label like 'N5%') <> 'false' then raise exception 'auto re-marked an existing mark'; end if;
  if exists (select 1 from charges ch join auto a on a.bid = ch.booking_id where not a.expect_due and a.label not like 'N13%') then raise exception 'a not-due booking got a charge'; end if;
  if exists (select 1 from public.auto_noshow_due(100)) then raise exception 'second pass still finds something due'; end if;
  if (select count(*) from charges ch join auto a on a.bid = ch.booking_id where a.label like 'N13%') <> 1 then raise exception 'N13 not exactly one charge'; end if;
end $$;
\echo --- second pass: mark + claim again on every due booking must do nothing
select count(*) filter (where (public.auto_noshow_mark(bid))->>'due' = 'true') as due_again,
       count(*) filter (where (public.claim_session_fee(bid, 'attendance'))->>'claimed' = 'true') as claimed_again from autores;
\echo --- a coach changing the auto no-show to late cancel afterwards: no second fee
update bookings set attendance_status = 'late-cancel' where id = (select a.bid from auto a where a.label like 'N1 %');
do $$ declare o jsonb; begin
  o := public.claim_session_fee((select a.bid from auto a where a.label like 'N1 %'), 'attendance');
  if o->>'claimed' = 'true' then raise exception 'second fee after changing the auto no-show'; end if;
  if (select count(*) from charges where booking_id = (select a.bid from auto a where a.label like 'N1 %')) <> 1 then raise exception 'N1 not exactly one charge'; end if;
  raise notice 'X1 ok: changed to late cancel after the auto no-show -> claimed=%, still one charge', coalesce(o->>'claimed','false');
end $$;
\echo --- double tap on every coach/client case never claims twice
select count(*) filter (where (public.claim_session_fee(bid, case when label like 'C%' then 'cancel' else 'attendance' end))->>'claimed' = 'true') as reclaimed from res;
select count(*) exempt_charge_rows, coalesce(sum(amount),0) exempt_amount from charges where client_id = :'ex';
select count(*) frozen_charge_rows from charges where client_id = :'fz';

\echo === 5. who can change bookings (trigger block_client_past_day_change)
create temp table perm(label text, expect text, got text);
grant all on perm to authenticated;
create or replace function pg_temp.try(p_label text, p_expect text, p_uid uuid, p_sql text) returns void language plpgsql as $f$
declare got text;
begin
  perform set_config('test.role', case when p_uid is null then 'service_role' else 'authenticated' end, true);
  perform set_config('test.uid', coalesce(p_uid::text, ''), true);
  begin
    execute p_sql;
    got := 'allowed';
  exception when others then
    got := 'refused: ' || sqlerrm;
  end;
  perform set_config('test.role', '', true);
  perform set_config('test.uid', '', true);
  insert into perm values (p_label, p_expect, got);
end $f$;

do $$
declare
  c uuid := '00000000-0000-0000-0000-0000000000c1';
  t uuid := '00000000-0000-0000-0000-0000000000aa';
  o uuid := '00000000-0000-0000-0000-0000000000bb';
  today date := (now() at time zone 'America/Los_Angeles')::date;
  past1 uuid; past2 uuid; past3 uuid; past4 uuid; tod1 uuid; tod2 uuid; tod3 uuid; fut1 uuid; marked uuid;
begin
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today - 2, 600) returning id into past1;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today - 2, 660) returning id into past2;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today - 3, 600) returning id into past3;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today - 4, 600) returning id into past4;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today, 0) returning id into tod1;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today, 1) returning id into tod2;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today, 2) returning id into tod3;
  insert into bookings(client_id, trainer_id, date, slot_min) values (c, t, today + 3, 600) returning id into fut1;
  insert into bookings(client_id, trainer_id, date, slot_min, attendance_status) values (c, t, today, 3, 'no-show') returning id into marked;

  perform pg_temp.try('P01 client deletes own past-day booking', 'refused', c, format('delete from bookings where id = %L', past1));
  perform pg_temp.try('P02 client sets attendance on own past-day booking', 'refused', c, format('update bookings set attendance_status = %L where id = %L', 'checked-in', past1));
  perform pg_temp.try('P03 client moves past-day booking to a future day', 'refused', c, format('update bookings set date = %L where id = %L', today + 5, past2));
  perform pg_temp.try('P04 client moves a future booking onto yesterday', 'refused', c, format('update bookings set date = %L where id = %L', today - 1, fut1));
  perform pg_temp.try('P05 client inserts a booking on an earlier day', 'refused', c, format('insert into bookings(client_id, trainer_id, date, slot_min) values (%L, %L, %L, 600)', c, t, today - 1));
  perform pg_temp.try('P06 client marks own today booking no-show', 'refused', c, format('update bookings set attendance_status = %L where id = %L', 'no-show', tod1));
  perform pg_temp.try('P07 client marks own today booking early-cancel', 'refused', c, format('update bookings set attendance_status = %L where id = %L', 'early-cancel', tod1));
  perform pg_temp.try('P08 client deletes a booking the coach marked no-show', 'refused', c, format('delete from bookings where id = %L', marked));
  perform pg_temp.try('P09 client checks in to own today booking', 'allowed', c, format('update bookings set attendance_status = %L, client_started_at = now() where id = %L', 'checked-in', tod2));
  perform pg_temp.try('P10 client cancels (deletes) own started today booking', 'allowed', c, format('delete from bookings where id = %L', tod3));
  perform pg_temp.try('P11 client deletes own future booking', 'allowed', c, format('delete from bookings where id = %L', fut1));
  perform pg_temp.try('P12 coach marks past-day booking late-cancel', 'allowed', t, format('update bookings set attendance_status = %L where id = %L', 'late-cancel', past2));
  perform pg_temp.try('P13 owner marks past-day booking no-show', 'allowed', o, format('update bookings set attendance_status = %L where id = %L', 'no-show', past3));
  perform pg_temp.try('P14 owner deletes a past-day booking', 'allowed', o, format('delete from bookings where id = %L', past4));
  perform pg_temp.try('P15 server (service role) edits a past-day booking', 'allowed', null, format('update bookings set attendance_status = %L where id = %L', 'no-show', past1));
  perform pg_temp.try('P16 client calls auto_noshow_mark', 'refused', c, format('select public.auto_noshow_mark(%L)', past1));
  perform pg_temp.try('P17 client calls claim_session_fee', 'refused', c, format('select public.claim_session_fee(%L, %L)', past1, 'attendance'));
end $$;
select label, got from perm order by label;
do $$ declare bad text; begin
  select string_agg(label || ' => ' || got, '; ') into bad from perm where got not like expect || '%';
  if bad is not null then raise exception 'permission mismatch: %', bad; end if;
end $$;
\echo === 6. warning 36 hours after the start, once, to the client and the coach of that session
alter table public.bookings add column if not exists discipline text;
alter table public.trainers add column if not exists coach_name text;
update public.trainers set coach_name = 'Coach Chris' where profile_id = :'t';
create or replace function public.coach_public_name(p_id uuid)
returns text language sql stable security definer set search_path to 'public' as $$
  select coalesce(nullif(btrim(t.coach_name), ''), 'your coach')
  from public.profiles p
  left join public.trainers t on t.profile_id = p.id
  where p.id = p_id and p.role = 'coach';
$$;
create table if not exists public.scheduled_notices (
  kind text not null,
  ref text not null,
  profile_id uuid not null,
  sent_at timestamptz not null default now(),
  primary key (kind, ref, profile_id)
);
alter table public.client_notices add column if not exists enrollment_start date;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'client_notices_one') then
    alter table public.client_notices
      add constraint client_notices_one unique (client_id, kind, plan_id, enrollment_start);
  end if;
end $$;
\ir ../migrations/20261201040000_unmarked_session_warning.sql
\ir ../migrations/20261201040000_unmarked_session_warning.sql

do $$
declare
  c2 uuid := '00000000-0000-0000-0000-0000000000c2';
  coach uuid := '00000000-0000-0000-0000-0000000000aa';
  fz uuid := '00000000-0000-0000-0000-0000000000f1';
  ex uuid := '5ac0e6b7-0000-0000-0000-000000000001';
  saved timestamptz;
  w1 uuid;
  skip_id uuid;
  blank_id uuid;
  empty_id uuid;
  late_id uuid;
  late_after uuid;
  noshow_id uuid;
  got jsonb;
  fee jsonb;
  mark jsonb;
  day text;
  client_body text;
  coach_body text;
  tail text := ' has not had its status marked yet. You still have 12 more hours to mark a status. After 48 hours, if it is still unmarked, it will automatically become a no-show, ';
begin
  if public.unmarked_session_day_label('2026-12-01') is distinct from 'Tuesday, Dec 1' then
    raise exception 'day label %', public.unmarked_session_day_label('2026-12-01');
  end if;

  select starts_at into saved from session_fee_rule_dates where rule = 'auto_noshow';
  update profiles set name = 'Alex Morgan' where id = c2;

  w1 := pg_temp.book(c2, now() - interval '36 hours 30 minutes');
  update bookings set discipline = 'Boxing' where id = w1;
  if not public.unmarked_session_warning_eligible(w1) then
    raise exception 'unmarked at 36.5h was not due';
  end if;
  if (select count(*) from public.unmarked_session_warning_due(100)) <> 1 then
    raise exception 'expected one session due for a warning';
  end if;

  delete from session_fee_rule_dates where rule = 'auto_noshow';
  if public.unmarked_session_warning_eligible(w1) then
    raise exception 'a warning was due with no go-live time';
  end if;
  insert into session_fee_rule_dates (rule, starts_at) values ('auto_noshow', saved);

  update session_fee_rule_dates set starts_at = now() + interval '1 day' where rule = 'auto_noshow';
  if public.unmarked_session_warning_eligible(w1) then
    raise exception 'a session from before go-live was warned';
  end if;
  update session_fee_rule_dates set starts_at = saved where rule = 'auto_noshow';

  got := public.unmarked_session_warning_claim(w1);
  day := public.unmarked_session_day_label((select date from bookings where id = w1));
  client_body := 'Your “Boxing” Session on “' || day || '” with “Coach Chris”' || tail || 'charging you the no-show fee';
  coach_body := 'Your “Boxing” Session on “' || day || '” with “Coach Chris”' || tail || 'charging Alex the no-show fee';
  if got->>'claimed' is distinct from 'true' then raise exception 'warning was not claimed'; end if;
  if got->>'title' is distinct from 'Session not marked yet' then raise exception 'title %', got->>'title'; end if;
  if got->>'clientBody' is distinct from client_body then raise exception 'client text: %', got->>'clientBody'; end if;
  if got->>'coachBody' is distinct from coach_body then raise exception 'coach text: %', got->>'coachBody'; end if;
  if position('Morgan' in got->>'coachBody') > 0 then raise exception 'coach saw a last name'; end if;
  if position('Alex' in got->>'clientBody') > 0 then raise exception 'client notice included the client name'; end if;
  if got->>'clientId' is distinct from c2::text then raise exception 'wrong client'; end if;
  if got->>'trainerId' is distinct from coach::text then raise exception 'wrong coach'; end if;
  if (select attendance_status from bookings where id = w1) is not null then raise exception 'warning marked attendance'; end if;
  if exists (select 1 from charges where booking_id = w1) then raise exception 'warning created a charge'; end if;
  if exists (select 1 from client_balance_ledger where booking_id = w1) then raise exception 'warning wrote a balance'; end if;
  if (select count(*) from scheduled_notices where kind = 'unmarked-36h' and ref = w1::text) <> 2 then
    raise exception 'warning was not recorded once for the client and the coach';
  end if;
  if (select body from client_notices where kind = 'unmarked_36h' and client_id = c2 and plan_id = w1::text) is distinct from client_body then
    raise exception 'in-app notice for the client did not match';
  end if;
  if (select body from client_notices where kind = 'unmarked_36h' and client_id = coach and plan_id = w1::text) is distinct from coach_body then
    raise exception 'in-app notice for the coach did not match';
  end if;

  got := public.unmarked_session_warning_claim(w1);
  if got->>'claimed' is distinct from 'false' then raise exception 'a later run claimed the warning again'; end if;
  if (select count(*) from scheduled_notices where kind = 'unmarked-36h' and ref = w1::text) <> 2 then
    raise exception 'a later run wrote another warning';
  end if;
  if (select count(*) from client_notices where kind = 'unmarked_36h' and plan_id = w1::text) <> 2 then
    raise exception 'a later run wrote another in-app notice';
  end if;
  if exists (select 1 from public.unmarked_session_warning_due(100) d where d.booking_id = w1) then
    raise exception 'a later run still listed the warned session';
  end if;

  foreach skip_id in array array[
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', 'checked-in'),
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', 'early-cancel'),
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', 'late-cancel'),
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', 'no-show'),
    pg_temp.book(c2, now() - interval '35 hours 30 minutes'),
    pg_temp.book(c2, now() - interval '37 hours 10 minutes'),
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', null, 'cancelled'),
    pg_temp.book(c2, now() - interval '36 hours 25 minutes', null, 'assessment'),
    pg_temp.book(fz, now() - interval '36 hours 25 minutes'),
    pg_temp.book(ex, now() - interval '36 hours 25 minutes')
  ] loop
    if public.unmarked_session_warning_eligible(skip_id) then
      raise exception 'a skipped session was due: %', skip_id;
    end if;
    if (public.unmarked_session_warning_claim(skip_id))->>'claimed' = 'true' then
      raise exception 'a skipped session was warned: %', skip_id;
    end if;
  end loop;

  skip_id := pg_temp.book(c2, now() - interval '36 hours 25 minutes');
  update bookings set is_staff = true where id = skip_id;
  if public.unmarked_session_warning_eligible(skip_id) then raise exception 'a staff session was warned'; end if;

  late_id := pg_temp.book(c2, now() - interval '36 hours 30 minutes', 'late-cancel');
  fee := public.attendance_fee_for(late_id);
  if (fee->>'cents')::int <> 1500 or fee->>'kind' <> 'late' or fee->>'returnsSession' <> 'true' then
    raise exception 'late cancel inside 48h changed: %', fee;
  end if;
  late_after := pg_temp.book(c2, now() - interval '50 hours', 'late-cancel');
  fee := public.attendance_fee_for(late_after);
  if (fee->>'cents')::int <> 0 or fee->>'reason' <> 'after-48h' or fee->>'returnsSession' <> 'true' then
    raise exception 'late cancel after 48h changed: %', fee;
  end if;
  if public.auto_noshow_eligible(late_after) then raise exception 'a late cancel was treated as an automatic no-show'; end if;
  if public.unmarked_session_warning_eligible(late_id) or public.unmarked_session_warning_eligible(late_after) then
    raise exception 'a late cancel was warned';
  end if;

  update trainers set coach_name = '' where profile_id = coach;
  blank_id := pg_temp.book(c2, now() - interval '36 hours 20 minutes');
  update bookings set discipline = '   ' where id = blank_id;
  got := public.unmarked_session_warning_claim(blank_id);
  day := public.unmarked_session_day_label((select date from bookings where id = blank_id));
  client_body := 'Your Session on “' || day || '” with “your coach”' || tail || 'charging you the no-show fee';
  if got->>'claimed' is distinct from 'true' then raise exception 'blank coach name was not warned'; end if;
  if got->>'clientBody' is distinct from client_body then raise exception 'blank discipline or coach: %', got->>'clientBody'; end if;
  if position('“”' in got->>'clientBody') > 0 or position('Coach Chris' in got->>'clientBody') > 0
     or position(' E ' in ' ' || (got->>'clientBody') || ' ') > 0 then
    raise exception 'a legal or stale coach name was used: %', got->>'clientBody';
  end if;
  update trainers set coach_name = 'Coach Chris' where profile_id = coach;

  update profiles set name = '   ' where id = c2;
  empty_id := pg_temp.book(c2, now() - interval '36 hours 15 minutes');
  got := public.unmarked_session_warning_claim(empty_id);
  day := public.unmarked_session_day_label((select date from bookings where id = empty_id));
  coach_body := 'Your Session on “' || day || '” with “Coach Chris”' || tail || 'charging the client the no-show fee';
  client_body := 'Your Session on “' || day || '” with “Coach Chris”' || tail || 'charging you the no-show fee';
  if got->>'coachBody' is distinct from coach_body then raise exception 'empty client name: %', got->>'coachBody'; end if;
  if got->>'clientBody' is distinct from client_body then raise exception 'empty name client text: %', got->>'clientBody'; end if;
  if position('Alex' in got->>'clientBody') > 0 or position('Morgan' in got->>'coachBody') > 0 then
    raise exception 'an empty name leaked a client name';
  end if;
  update profiles set name = 'A2' where id = c2;

  noshow_id := pg_temp.book(c2, now() - interval '50 hours');
  if public.unmarked_session_warning_eligible(noshow_id) then raise exception 'a 50h session got the 36h warning'; end if;
  if not public.auto_noshow_eligible(noshow_id) then raise exception 'an unmarked session at 50h was not an automatic no-show'; end if;
  mark := public.auto_noshow_mark(noshow_id);
  if mark->>'due' is distinct from 'true' or mark->>'marked' is distinct from 'true' then
    raise exception '48h mark failed: %', mark;
  end if;
  if (select attendance_status from bookings where id = noshow_id) is distinct from 'no-show' then
    raise exception '48h did not mark no-show';
  end if;
  fee := public.attendance_fee_for(noshow_id);
  if (fee->>'cents')::int <> 2500 or fee->>'kind' <> 'noshow' or fee->>'returnsSession' <> 'false' then
    raise exception '48h no-show fee changed: %', fee;
  end if;

  raise notice 'W36 ok: one warning to client and coach, skips held, 48h no-show unchanged';
end $$;

do $$
declare got text;
begin
  perform set_config('test.role', 'authenticated', true);
  perform set_config('test.uid', '00000000-0000-0000-0000-0000000000c1', true);
  begin
    perform public.unmarked_session_warning_claim('00000000-0000-0000-0000-0000000000c1');
    got := 'allowed';
  exception when others then
    got := 'refused';
  end;
  if got <> 'refused' then
    perform set_config('test.role', '', true);
    raise exception 'a client could send the warning';
  end if;
  begin
    perform 1 from public.unmarked_session_warning_due(10);
    got := 'allowed';
  exception when others then
    got := 'refused';
  end;
  perform set_config('test.role', '', true);
  perform set_config('test.uid', '', true);
  if got <> 'refused' then raise exception 'a client could list warnings'; end if;
end $$;

create temp table go_live_hold as select starts_at from session_fee_rule_dates where rule = 'auto_noshow';
\ir ../migrations/20261201040100_unmarked_session_warning_cron.sql
\ir ../migrations/20261201040100_unmarked_session_warning_cron.sql
do $$ begin
  if (select count(*) from session_fee_rule_dates) <> 1 then raise exception 'warning timer added a rule row'; end if;
  if (select starts_at from session_fee_rule_dates where rule = 'auto_noshow')
     is distinct from (select starts_at from go_live_hold) then
    raise exception 'warning timer moved the go-live time';
  end if;
end $$;

\echo === exemption removed for marks after attendance-fee go-live
\ir ../migrations/20261204120000_attendance_fee_saved_status.sql
do $$
declare
  ex uuid := '5ac0e6b7-0000-0000-0000-000000000001';
  bid uuid;
  claim jsonb;
  note text;
begin
  if public.session_fee_exempt(ex) then
    raise exception 'prefix client is still exempt';
  end if;
  update profiles set name = 'Sam Rivera', first_name = 'Sam' where id = ex;
  bid := pg_temp.book(ex, now() - interval '1 hour');
  update bookings set attendance_status = 'no-show' where id = bid;
  claim := public.claim_session_fee(bid, 'attendance');
  if (claim->>'cents')::int <> 2500 or claim->>'claimed' <> 'true' then
    raise exception 'prefix client was not charged after go-live: %', claim;
  end if;
  select body into note from coach_fee_notes where booking_id = bid order by created_at desc limit 1;
  if note is distinct from 'A $25.00 no-show fee was added for Sam.' or note like '%@%' then
    raise exception 'prefix note %', note;
  end if;
end $$;

\echo ALL CHECKS PASSED
