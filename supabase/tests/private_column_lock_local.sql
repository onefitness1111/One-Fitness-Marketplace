-- Applies 20261204200000_lock_private_profile_columns.sql on a throwaway
-- database that starts with the live hole: authenticated can SELECT
-- email, phone, billing_address, and commission_rate, and the three named
-- row policies are wide open.
--
-- Run as a superuser:
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/private_column_lock_local.sql
-- The file always raises at the end so the setup is rolled back. A passing
-- run ends with "LOCK OK".

begin;

create schema if not exists auth;

create or replace function auth.uid()
returns uuid
language sql
stable
as $$
  select nullif(current_setting('request.jwt.claims', true)::json->>'sub', '')::uuid;
$$;

create or replace function auth.role()
returns text
language sql
stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claims', true)::json->>'role', ''),
    current_user
  );
$$;

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end
$roles$;

create table if not exists public.profiles (
  id uuid primary key,
  role text,
  name text,
  first_name text,
  last_name text,
  email text,
  phone text,
  photo_url text,
  created_at timestamptz default now(),
  push_opt_in boolean,
  accepted_terms_at timestamptz,
  accepted_terms_version text,
  over_18_confirmed_at timestamptz,
  banned_at timestamptz,
  ban_reason text,
  deleted_at timestamptz,
  calendar_token text,
  sms_undeliverable_at timestamptz
);

create table if not exists public.clients (
  profile_id uuid primary key references public.profiles(id),
  birthday text,
  city text,
  state text,
  home_lat double precision,
  home_lng double precision,
  membership_plan_id text,
  primary_trainer_id uuid,
  plans jsonb,
  tour_seen jsonb,
  membership_paused boolean,
  membership_paused_at date,
  membership_paused_days integer,
  updated_at timestamptz,
  custom_fields jsonb,
  membership_freeze_ends_at date,
  session_count_override integer,
  pending_plan_id text,
  pending_plan_effective_at date,
  session_count_override_month text,
  membership_cancels_at date,
  referred_by_trainer_id uuid,
  coach_code_alert_seen boolean,
  sms_opt_in boolean,
  redeem_points_next_renewal boolean,
  marketing_opt_out boolean,
  sms_opt_in_at timestamptz,
  sms_consent_text text,
  emergency_contact_name text,
  emergency_contact_phone text,
  booking_restricted boolean,
  booking_restricted_reason text,
  booking_location text,
  billing_address jsonb,
  stripe_customer_id text,
  stripe_subscription_id text,
  stripe_schedule_id text,
  pending_plan_price_id text,
  billing_anchor_day integer,
  balance_cents integer,
  has_outstanding_balance boolean,
  outstanding_balance_cents integer,
  outstanding_invoice_id text,
  outstanding_invoice_url text,
  outstanding_since timestamptz
);

create table if not exists public.trainers (
  profile_id uuid primary key references public.profiles(id),
  disciplines jsonb,
  session_types jsonb,
  slot_interval integer,
  availability jsonb,
  programmer_availability jsonb,
  locations jsonb,
  bio text,
  before_afters jsonb,
  avail_lock_until timestamptz,
  signup_at timestamptz,
  reviewed_by_owner boolean,
  updated_at timestamptz,
  coach_code text,
  unavailability jsonb,
  title text,
  coach_name text,
  secondary_coach_name text,
  commission_rate numeric,
  payout_mode text,
  payout_rate_cents integer,
  referral_commission_percent numeric
);

create table if not exists public.blocks (
  blocker_id uuid,
  blocked_id uuid,
  created_at timestamptz default now()
);

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select p.role from public.profiles p
  where p.id = auth.uid() and p.deleted_at is null;
$$;

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_user_role() = 'owner';
$$;

create or replace function public.has_coach_permission(p_uid uuid, p_perm text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(current_setting('test.coach_perm', true), '') in (p_perm, 'all');
$$;

alter table public.profiles enable row level security;
alter table public.clients enable row level security;
alter table public.trainers enable row level security;

drop policy if exists profiles_select_authenticated on public.profiles;
create policy profiles_select_authenticated on public.profiles
  for select to authenticated using (true);

drop policy if exists trainers_select_authenticated on public.trainers;
create policy trainers_select_authenticated on public.trainers
  for select to authenticated using (true);

drop policy if exists clients_select_self_or_staff on public.clients;
create policy clients_select_self_or_staff on public.clients
  for select to authenticated
  using (
    profile_id = (select auth.uid())
    or (select public.current_user_role()) in ('coach', 'owner')
  );

grant usage on schema public, auth to anon, authenticated, service_role;
grant execute on all functions in schema auth, public to anon, authenticated, service_role;

create publication supabase_realtime;
alter publication supabase_realtime add table public.profiles;
alter publication supabase_realtime add table public.clients;
alter publication supabase_realtime add table public.trainers;

-- The hole, as found on live.
grant select on table public.profiles, public.clients, public.trainers
  to anon, authenticated;
grant select (email, phone) on table public.profiles to authenticated;
grant select (billing_address) on table public.clients to authenticated;
grant select (commission_rate) on table public.trainers to authenticated;
grant all on table public.profiles, public.clients, public.trainers to service_role;

insert into public.profiles (id, role, name, first_name, last_name, email, phone) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner', 'Owner Legal', 'Olivia', 'Owner', 'owner@example.com', '5550000001'),
  ('00000000-0000-0000-0000-0000000000b1', 'coach', 'Chris Legal', 'Chris', 'Legal', 'chris@example.com', '5550000002'),
  ('00000000-0000-0000-0000-0000000000c1', 'client', 'Aiden Park', 'Aiden', 'Park', 'aiden@example.com', '5550000003'),
  ('00000000-0000-0000-0000-0000000000c2', 'client', 'Blair Cole', 'Blair', 'Cole', 'blair@example.com', '5550000004');

insert into public.trainers (profile_id, coach_name, commission_rate, payout_mode, payout_rate_cents, referral_commission_percent, title) values
  ('00000000-0000-0000-0000-0000000000b1', 'Coach Chris', 0.4, 'perSession', 2500, 10, 'Coach');

insert into public.clients (profile_id, city, state, primary_trainer_id, billing_address, emergency_contact_phone, stripe_customer_id) values
  ('00000000-0000-0000-0000-0000000000c1', 'Burbank', 'CA', null,
   '{"line1":"1 Secret St","city":"Burbank","state":"CA"}'::jsonb, '5559990001', 'cus_secret'),
  ('00000000-0000-0000-0000-0000000000c2', 'Glendale', 'CA', '00000000-0000-0000-0000-0000000000b1',
   '{"line1":"2 Hidden Ave","city":"Glendale","state":"CA"}'::jsonb, '5559990002', 'cus_other');

insert into public.blocks (blocker_id, blocked_id) values
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000c2');

\ir ../migrations/20261204200000_lock_private_profile_columns.sql

do $verify$
declare
  v_client uuid := '00000000-0000-0000-0000-0000000000c1';
  v_other uuid := '00000000-0000-0000-0000-0000000000c2';
  v_coach uuid := '00000000-0000-0000-0000-0000000000b1';
  v_owner uuid := '00000000-0000-0000-0000-0000000000a1';
  got text;
  pass int := 0;
  fail int := 0;
  report text := '';
  chk record;
begin
  if has_table_privilege('authenticated', 'public.profiles', 'SELECT') then
    raise exception 'authenticated still has table-level SELECT on profiles';
  end if;
  if not has_column_privilege('service_role', 'public.profiles', 'email', 'SELECT') then
    raise exception 'service_role lost SELECT on profiles.email';
  end if;
  if not has_column_privilege('authenticated', 'public.clients', 'primary_trainer_id', 'SELECT') then
    raise exception 'primary_trainer_id is not readable';
  end if;
  if exists (
    select 1
    from pg_publication_rel pr
    join pg_publication pub on pub.oid = pr.prpubid
    join pg_class c on c.oid = pr.prrelid
    join pg_attribute a on a.attrelid = c.oid
    where pub.pubname = 'supabase_realtime'
      and c.relname in ('profiles', 'clients', 'trainers')
      and a.attname in ('email', 'phone', 'billing_address', 'commission_rate', 'emergency_contact_phone')
      and (pr.prattrs is null or a.attnum = any (pr.prattrs))
  ) then
    raise exception 'a private column is still in the realtime publication';
  end if;

  for chk in
    select * from (values
      ('client', 'denied email', $q$select count(email) from public.profiles$q$, 'denied'),
      ('client', 'denied phone', $q$select count(phone) from public.profiles$q$, 'denied'),
      ('client', 'denied star profiles', $q$select count(*) from (select * from public.profiles) s$q$, 'denied'),
      ('client', 'denied billing_address', $q$select count(billing_address) from public.clients$q$, 'denied'),
      ('client', 'denied emergency phone column', $q$select count(emergency_contact_phone) from public.clients$q$, 'denied'),
      ('client', 'denied commission', $q$select count(commission_rate) from public.trainers$q$, 'denied'),
      ('client', 'denied stripe id', $q$select count(stripe_customer_id) from public.clients$q$, 'denied'),
      ('client', 'reads own city', $q$select count(*) from (select city from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c1') s$q$, '1'),
      ('client', 'cannot read other client row', $q$select count(*) from (select city from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c2') s$q$, '0'),
      ('client', 'reads public coach row', $q$select count(*) from (select coach_name from public.trainers) s$q$, '1'),
      ('client', 'reads primary_trainer_id', $q$select count(*) from (select primary_trainer_id from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c1') s$q$, '1'),
      ('client', 'no other contact', $q$select count(*) from public.profile_contact_for(array['00000000-0000-0000-0000-0000000000c2']::uuid[])$q$, '0'),
      ('client', 'own contact', $q$select count(*) from public.profile_contact_for(array['00000000-0000-0000-0000-0000000000c1']::uuid[]) where email = 'aiden@example.com'$q$, '1'),
      ('client', 'no other billing function', $q$select count(*) from (select public.client_billing_address('00000000-0000-0000-0000-0000000000c2') a) s where a is null or a is not null$q$, 'error'),
      ('client', 'own billing function', $q$select count(*) from (select public.client_billing_address('00000000-0000-0000-0000-0000000000c1') a) s where a->>'line1' = '1 Secret St'$q$, '1'),
      ('client', 'directory has no other client', $q$select count(*) from public.profile_directory() where id = '00000000-0000-0000-0000-0000000000c2'$q$, '0'),
      ('client', 'directory coach is public name', $q$select count(*) from public.profile_directory() where role = 'coach' and name = 'Coach Chris' and first_name is null$q$, '1'),
      ('client', 'blocked name still available', $q$select count(*) from public.blocked_people_names() where name = 'Blair Cole'$q$, '1'),
      ('client', 'no pay rows', $q$select count(*) from public.trainer_pay_for(array['00000000-0000-0000-0000-0000000000b1']::uuid[])$q$, '0'),
      ('coach', 'denied phone', $q$select count(phone) from public.profiles$q$, 'denied'),
      ('coach', 'denied email', $q$select count(email) from public.profiles$q$, 'denied'),
      ('coach', 'denied billing column', $q$select count(billing_address) from public.clients$q$, 'denied'),
      ('coach', 'denied commission column', $q$select count(commission_rate) from public.trainers$q$, 'denied'),
      ('coach', 'reads unassigned client city', $q$select count(*) from (select city from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c1') s$q$, '1'),
      ('coach', 'no client contact', $q$select count(*) from public.profile_contact_for(array['00000000-0000-0000-0000-0000000000c1']::uuid[])$q$, '0'),
      ('coach', 'billing address errors', $q$select count(*) from (select public.client_billing_address('00000000-0000-0000-0000-0000000000c1') a) s where a is null or a is not null$q$, 'error'),
      ('coach', 'locality without switch is empty', $q$select count(*) from public.client_billing_locality('00000000-0000-0000-0000-0000000000c1') where city is null and state is null$q$, '1'),
      ('coach', 'sees client first name', $q$select count(*) from public.profile_directory() where id = '00000000-0000-0000-0000-0000000000c1' and first_name = 'Aiden'$q$, '1'),
      ('coach', 'no own pay without switch', $q$select count(*) from public.trainer_pay_for(array['00000000-0000-0000-0000-0000000000b1']::uuid[])$q$, '0'),
      ('owner', 'contact has phone', $q$select count(*) from public.profile_contact_for(array['00000000-0000-0000-0000-0000000000c1']::uuid[]) where phone = '5550000003'$q$, '1'),
      ('owner', 'full billing address', $q$select count(*) from (select public.client_billing_address('00000000-0000-0000-0000-0000000000c2') a) s where a->>'line1' = '2 Hidden Ave'$q$, '1'),
      ('owner', 'reads commission via function', $q$select count(*) from public.trainer_pay_for(array['00000000-0000-0000-0000-0000000000b1']::uuid[]) where commission_rate = 0.4$q$, '1'),
      ('owner', 'direct email column denied', $q$select count(email) from public.profiles$q$, 'denied'),
      ('anon', 'cannot read profiles', $q$select count(id) from public.profiles$q$, 'denied')
    ) v(who, label, sql, expect)
  loop
    perform set_config('test.coach_perm', '', true);
    perform set_config('role', 'none', true);
    perform set_config(
      'request.jwt.claims',
      json_build_object(
        'role', case when chk.who = 'anon' then 'anon' else 'authenticated' end,
        'sub', case chk.who
          when 'client' then v_client::text
          when 'coach' then v_coach::text
          when 'owner' then v_owner::text
          else ''
        end
      )::text,
      true
    );
    perform set_config('role', case when chk.who = 'anon' then 'anon' else 'authenticated' end, true);
    begin
      execute format('select (%s)::text', chk.sql) into got;
    exception
      when insufficient_privilege then got := 'denied';
      when others then got := 'error';
    end;
    if got = chk.expect then
      pass := pass + 1;
    else
      fail := fail + 1;
      report := report || format(E'FAIL %-8s %-40s expect %s got %s\n', chk.who, chk.label, chk.expect, got);
    end if;
  end loop;

  perform set_config('role', 'none', true);
  perform set_config('test.coach_perm', 'see_own_revenue', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object('role', 'authenticated', 'sub', v_coach::text)::text,
    true
  );
  perform set_config('role', 'authenticated', true);
  begin
    execute $q$select count(*)::text from public.trainer_pay_for(array['00000000-0000-0000-0000-0000000000b1']::uuid[]) where commission_rate = 0.4$q$
      into got;
  exception
    when others then got := 'error';
  end;
  if got = '1' then
    pass := pass + 1;
  else
    fail := fail + 1;
    report := report || format(E'FAIL coach    own pay with switch                  expect 1 got %s\n', got);
  end if;

  perform set_config('role', 'none', true);
  if fail > 0 then
    raise exception e'LOCK FAILED % passed, % failed\n%', pass, fail, report;
  end if;
  raise notice 'LOCK OK % passed', pass;
end
$verify$;

rollback;
