-- Proves the two booking-privacy migrations apply, and that the new
-- functions do not hand a client another client's name or id.
--
-- Builds a tiny stand-in for the live tables, applies
-- 20261214235000_booking_privacy_rpcs.sql, then
-- 20261214235500_tighten_booking_privacy_AFTER_APP_UPDATE.sql.
-- Not the live database.

\set ON_ERROR_STOP on

create schema if not exists auth;

create or replace function auth.uid() returns uuid
language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

create or replace function auth.role() returns text
language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), 'anon')
$$;

create table if not exists public.profiles (
  id uuid primary key,
  role text,
  deleted_at timestamptz
);

create table if not exists public.clients (
  profile_id uuid primary key
);

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  trainer_id uuid,
  date date,
  slot_min integer,
  session_type text,
  discipline text,
  attendance_status text,
  cancelled_at timestamptz
);

create table if not exists public.waitlist (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  client_name text,
  trainer_id uuid,
  date date,
  slot integer,
  status text
);

create table if not exists public.coupons (
  id text primary key,
  data jsonb
);

create table if not exists public.challenges (
  id text primary key,
  participants jsonb
);

create table if not exists public.coach_permissions (
  profile_id uuid primary key,
  manage_other_schedules boolean not null default false
);

create or replace function public.current_user_role() returns text
language sql stable security definer set search_path = public as $$
  select p.role from public.profiles p
  where p.id = auth.uid() and p.deleted_at is null
$$;

create or replace function public.has_coach_permission(p_uid uuid, p_perm text) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when p_perm = 'manage_other_schedules' then coalesce(
      (select c.manage_other_schedules from public.coach_permissions c where c.profile_id = p_uid),
      false
    )
    else false
  end
$$;

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
end $$;

grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;

alter table public.bookings enable row level security;
alter table public.bookings force row level security;
alter table public.waitlist enable row level security;
alter table public.waitlist force row level security;
alter table public.coupons enable row level security;
alter table public.coupons force row level security;
alter table public.challenges enable row level security;
alter table public.challenges force row level security;
alter table public.clients enable row level security;
alter table public.clients force row level security;
alter table public.profiles enable row level security;
alter table public.profiles force row level security;
alter table public.coach_permissions enable row level security;
alter table public.coach_permissions force row level security;

drop policy if exists bookings_select_authenticated on public.bookings;
create policy bookings_select_authenticated on public.bookings
  for select to authenticated
  using ((select auth.role()) = 'authenticated');

drop policy if exists waitlist_select_authenticated on public.waitlist;
create policy waitlist_select_authenticated on public.waitlist
  for select to authenticated
  using ((select auth.role()) = 'authenticated');

drop policy if exists coupons_select_authenticated on public.coupons;
create policy coupons_select_authenticated on public.coupons
  for select to authenticated
  using ((select auth.role()) = 'authenticated');

drop policy if exists challenges_insert_authenticated on public.challenges;
create policy challenges_insert_authenticated on public.challenges
  for insert to authenticated
  with check ((select auth.role()) = 'authenticated');

drop policy if exists challenges_update_authenticated on public.challenges;
create policy challenges_update_authenticated on public.challenges
  for update to authenticated
  using ((select auth.role()) = 'authenticated')
  with check ((select auth.role()) = 'authenticated');

-- The stand-in role helpers are security definer and read these tables.
-- A signed-in caller must be able to see their own profile row, or
-- current_user_role() is null and the new functions return nothing.
drop policy if exists profiles_select_self on public.profiles;
create policy profiles_select_self on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

drop policy if exists clients_select_staff on public.clients;
create policy clients_select_staff on public.clients
  for select to authenticated
  using (true);

drop policy if exists coach_permissions_select_self on public.coach_permissions;
create policy coach_permissions_select_self on public.coach_permissions
  for select to authenticated
  using (profile_id = (select auth.uid()));

\ir ../migrations/20261214235000_booking_privacy_rpcs.sql

-- Before the tighten migration, a client can still read every booking.
-- The new function must already hide other people's ids.

insert into public.profiles (id, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'client'),
  ('00000000-0000-0000-0000-0000000000b1', 'client'),
  ('00000000-0000-0000-0000-0000000000c1', 'coach'),
  ('00000000-0000-0000-0000-0000000000d1', 'owner');

insert into public.clients (profile_id) values
  ('00000000-0000-0000-0000-0000000000a1'),
  ('00000000-0000-0000-0000-0000000000b1');

insert into public.bookings (id, client_id, trainer_id, date, slot_min, session_type, discipline, attendance_status) values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000c1', current_date + 1, 540, 'semi-private', 'boxing', null),
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', current_date + 1, 540, 'semi-private', 'boxing', null),
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', current_date + 1, 600, 'one-on-one', '', 'early-cancel');

insert into public.waitlist (id, client_id, client_name, trainer_id, date, slot, status) values
  ('00000000-0000-0000-0000-000000000201', '00000000-0000-0000-0000-0000000000b1', 'Other Client', '00000000-0000-0000-0000-0000000000c1', current_date + 1, 540, 'waiting');

insert into public.coupons (id, data) values
  ('save10', '{"id":"save10","code":"SAVE10","type":"percent","percentOff":10,"flatOffCents":0,"archived":false,"duration":"once","durationInMonths":1}'::jsonb),
  ('old', '{"id":"old","code":"OLD","type":"percent","percentOff":50,"flatOffCents":0,"archived":true,"duration":"once","durationInMonths":1}'::jsonb);

grant authenticated to current_user;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
  n int;
  secret int;
begin
  select count(*) into n from public.booking_open_spots(current_date, current_date + 7);
  if n <> 1 then
    raise exception 'expected 1 open-spot row (the cancelled one does not count), got %', n;
  end if;

  select count(*) into secret
  from public.booking_open_spots(current_date, current_date + 7) s
  where s.seats <> 2 or s.waiting <> 1 or s.trainer_id <> '00000000-0000-0000-0000-0000000000c1';
  if secret <> 0 then
    raise exception 'open spots returned the wrong count';
  end if;

  if not exists (
    select 1 from public.check_coupon('save10') c where c.percent_off = 10 and c.code = 'SAVE10'
  ) then
    raise exception 'SAVE10 should validate';
  end if;

  if exists (select 1 from public.check_coupon('old')) then
    raise exception 'an archived code must not validate';
  end if;

  if exists (select 1 from public.check_coupon('nope')) then
    raise exception 'an unknown code must not validate';
  end if;

  if (select count(*) from public.check_coupon('save10')) <> 1 then
    raise exception 'check_coupon must return one row, not the catalog';
  end if;
end $$;

reset role;

\ir ../migrations/20261214235500_tighten_booking_privacy_AFTER_APP_UPDATE.sql

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);

do $$
declare
  n int;
begin
  select count(*) into n from public.bookings;
  if n <> 1 then
    raise exception 'a client should see only their own booking, saw %', n;
  end if;

  if exists (
    select 1 from public.bookings b
    where b.client_id <> '00000000-0000-0000-0000-0000000000a1'
  ) then
    raise exception 'a client saw another client''s booking';
  end if;

  select count(*) into n from public.waitlist;
  if n <> 0 then
    raise exception 'a client should not see another client''s waitlist name, saw %', n;
  end if;

  select count(*) into n from public.coupons;
  if n <> 0 then
    raise exception 'a client should not list coupons, saw %', n;
  end if;

  -- Counts still work after the policies tighten.
  select count(*) into n from public.booking_open_spots(current_date, current_date + 7);
  if n <> 1 then
    raise exception 'open spots broke after the policy change, got %', n;
  end if;
end $$;

-- The coach of the session sees both bookings and the waiting name.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);

do $$
declare
  n int;
begin
  select count(*) into n from public.bookings;
  if n <> 3 then
    raise exception 'the coach should see the bookings on their calendar, saw %', n;
  end if;
  select count(*) into n from public.waitlist where client_name = 'Other Client';
  if n <> 1 then
    raise exception 'the coach should see who is waiting for their session';
  end if;
  select count(*) into n from public.coupons;
  if n <> 2 then
    raise exception 'a coach should still list coupons, saw %', n;
  end if;
end $$;

-- The owner sees every row.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d1', false);

do $$
begin
  if (select count(*) from public.bookings) <> 3 then
    raise exception 'the owner should see every booking';
  end if;
  if (select count(*) from public.waitlist) <> 1 then
    raise exception 'the owner should see the waitlist';
  end if;
end $$;

reset role;

-- Execute is not granted to public or anon.
do $$
declare
  open_acl text;
  coupon_acl text;
begin
  select p.proacl::text into open_acl
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'booking_open_spots';

  select p.proacl::text into coupon_acl
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname = 'check_coupon';

  if open_acl is null
     or open_acl like '{=X/%'
     or open_acl like '%,=X/%'
     or position('anon=' in open_acl) > 0 then
    raise exception 'booking_open_spots is executable by public or anon: %', open_acl;
  end if;
  if coupon_acl is null
     or coupon_acl like '{=X/%'
     or coupon_acl like '%,=X/%'
     or position('anon=' in coupon_acl) > 0 then
    raise exception 'check_coupon is executable by public or anon: %', coupon_acl;
  end if;
  if position('authenticated=X/' in open_acl) = 0 then
    raise exception 'booking_open_spots is not granted to authenticated: %', open_acl;
  end if;
  if position('authenticated=X/' in coupon_acl) = 0 then
    raise exception 'check_coupon is not granted to authenticated: %', coupon_acl;
  end if;
end $$;
