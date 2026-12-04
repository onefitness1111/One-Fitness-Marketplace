-- Lock private columns on profiles, clients, and trainers.
--
-- Checked read-only on the live database on 3 Dec 2026: the signed-in role
-- could still SELECT profiles.email, profiles.phone, clients.billing_address,
-- and trainers.commission_rate. The row rules profiles_select_authenticated
-- and trainers_select_authenticated let any signed-in person read every row
-- of those tables, and clients_select_self_or_staff lets the person
-- themselves, any coach, or the owner read every client. Together, any
-- signed-in client could read every member's email and phone, any coach
-- could read every client's billing address, and every commission rate was
-- readable.
--
-- A row rule cannot hide one column on a row the person is allowed to see.
-- Revoking a single column also does nothing while a whole-table SELECT
-- grant is still in place, because a table grant covers every column,
-- including columns added later. This file removes the table grant and
-- every column grant from anon and authenticated, then gives back only the
-- columns the app already asks for.
--
-- Private values come back only from the functions below. Each one checks
-- the signed-in person. Email, phone, the full billing address, Stripe ids,
-- the emergency-contact number, and coach pay are returned only to the
-- person the row belongs to, or to the owner (profiles.role = 'owner').
-- A coach never receives a client's phone, email, street address, or bank
-- or Stripe details. A coach still sees client first names and the
-- membership fields the roster already uses. A client sees coach public
-- names and the public trainer row, plus their own profile. They do not
-- receive other clients from the directory.
--
-- primary_trainer_id stays readable. Nothing in this file uses it as a
-- gate, and it does not assign a client to a coach.
--
-- service_role is not changed. Edge functions that use the service key
-- keep reading and writing these columns. Do not apply this file to the
-- live database until the owner says so. Take a backup first.

-- Whole-table SELECT covers every column. It has to go before the
-- column-by-column revoke, or the private columns stay readable.
revoke select on table public.profiles, public.clients, public.trainers
  from public, anon, authenticated;

drop table if exists public._private_lock_allow;
create table public._private_lock_allow (
  table_name text not null,
  column_name text not null,
  primary key (table_name, column_name)
);
alter table public._private_lock_allow enable row level security;
revoke all on table public._private_lock_allow from public, anon, authenticated;

-- Columns the signed-in app already selects, and the id/role fields the
-- row rules on other tables look up. Names, contact details, card and
-- bank fields, and pay rates are not in this list.
insert into _private_lock_allow (table_name, column_name) values
  ('profiles', 'id'),
  ('profiles', 'role'),
  ('profiles', 'photo_url'),
  ('profiles', 'created_at'),
  ('profiles', 'push_opt_in'),
  ('profiles', 'accepted_terms_at'),
  ('profiles', 'accepted_terms_version'),
  ('profiles', 'over_18_confirmed_at'),
  ('profiles', 'banned_at'),
  ('profiles', 'ban_reason'),
  ('profiles', 'deleted_at'),
  ('clients', 'profile_id'),
  ('clients', 'birthday'),
  ('clients', 'city'),
  ('clients', 'state'),
  ('clients', 'home_lat'),
  ('clients', 'home_lng'),
  ('clients', 'membership_plan_id'),
  ('clients', 'primary_trainer_id'),
  ('clients', 'plans'),
  ('clients', 'tour_seen'),
  ('clients', 'membership_paused'),
  ('clients', 'membership_paused_at'),
  ('clients', 'membership_paused_days'),
  ('clients', 'updated_at'),
  ('clients', 'custom_fields'),
  ('clients', 'membership_freeze_ends_at'),
  ('clients', 'session_count_override'),
  ('clients', 'pending_plan_id'),
  ('clients', 'pending_plan_effective_at'),
  ('clients', 'session_count_override_month'),
  ('clients', 'membership_cancels_at'),
  ('clients', 'referred_by_trainer_id'),
  ('clients', 'coach_code_alert_seen'),
  ('clients', 'sms_opt_in'),
  ('clients', 'redeem_points_next_renewal'),
  ('clients', 'marketing_opt_out'),
  ('clients', 'sms_opt_in_at'),
  ('clients', 'sms_consent_text'),
  ('clients', 'emergency_contact_name'),
  ('clients', 'booking_restricted'),
  ('clients', 'booking_restricted_reason'),
  ('clients', 'booking_location'),
  ('trainers', 'profile_id'),
  ('trainers', 'disciplines'),
  ('trainers', 'session_types'),
  ('trainers', 'slot_interval'),
  ('trainers', 'availability'),
  ('trainers', 'programmer_availability'),
  ('trainers', 'locations'),
  ('trainers', 'bio'),
  ('trainers', 'before_afters'),
  ('trainers', 'avail_lock_until'),
  ('trainers', 'signup_at'),
  ('trainers', 'reviewed_by_owner'),
  ('trainers', 'updated_at'),
  ('trainers', 'coach_code'),
  ('trainers', 'unavailability'),
  ('trainers', 'title'),
  ('trainers', 'coach_name');

-- Drop every leftover column grant, including columns that are not in the
-- allow list and columns added after the last grant file.
do $revoke_cols$
declare
  r record;
begin
  for r in
    select c.relname as table_name, a.attname as column_name
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    join pg_attribute a on a.attrelid = c.oid
    where n.nspname = 'public'
      and c.relname in ('profiles', 'clients', 'trainers')
      and c.relkind = 'r'
      and a.attnum > 0
      and not a.attisdropped
  loop
    execute format(
      'revoke select (%I) on table public.%I from public, anon, authenticated',
      r.column_name,
      r.table_name
    );
  end loop;
end
$revoke_cols$;

do $grant_cols$
declare
  r record;
begin
  for r in
    select a.table_name, a.column_name
    from _private_lock_allow a
    join information_schema.columns c
      on c.table_schema = 'public'
     and c.table_name = a.table_name
     and c.column_name = a.column_name
  loop
    execute format(
      'grant select (%I) on table public.%I to authenticated',
      r.column_name,
      r.table_name
    );
  end loop;
end
$grant_cols$;

-- Realtime reads the publication as a privileged role and then applies the
-- row rules. A column left on the publication is still sent on the socket
-- even after the table grant is gone. Replace the column list only when
-- the table is already published, and only with the safe columns.
do $pub$
declare
  t text;
  cols text;
begin
  if to_regclass('pg_catalog.pg_publication') is null then
    return;
  end if;
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    return;
  end if;
  foreach t in array array['profiles', 'clients', 'trainers']
  loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      continue;
    end if;
    select string_agg(quote_ident(a.column_name), ', ' order by a.column_name)
      into cols
    from _private_lock_allow a
    join information_schema.columns c
      on c.table_schema = 'public'
     and c.table_name = a.table_name
     and c.column_name = a.column_name
    where a.table_name = t;
    if cols is null then
      raise exception 'no safe columns to publish for %', t;
    end if;
    execute format('alter publication supabase_realtime drop table public.%I', t);
    execute format(
      'alter publication supabase_realtime add table public.%I (%s)',
      t,
      cols
    );
  end loop;
end
$pub$;

alter table public.profiles enable row level security;
alter table public.clients enable row level security;
alter table public.trainers enable row level security;

-- The wide row rules stay. Coaches read every client's membership row, and
-- every signed-in person reads the public trainer row. Those rules cannot
-- return email, phone, a street address, or a pay rate, because those
-- columns are no longer granted. Narrowing the profile rule to "own row
-- only" would break the other tables' rules, which look up another
-- person's id and role.

-- Public coach name only. A missing coach name is "your coach". The legal
-- name is not used, even as a first name.
create or replace function public.coach_public_name(p_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(t.coach_name), ''), 'your coach')
  from public.profiles p
  left join public.trainers t on t.profile_id = p.id
  where p.id = p_id
    and p.role = 'coach';
$$;

revoke all on function public.coach_public_name(uuid) from public, anon;
grant execute on function public.coach_public_name(uuid) to authenticated, service_role;

-- One row per profile the caller is allowed to see.
-- A client sees their own row, coaches, and the owner. Not other clients.
-- A coach sees those plus every client, because the roster needs a first
-- name. The owner sees everyone.
-- A coach's legal name, first name, and last name are present only for the
-- owner and for that coach. Everyone else gets the public coach name.
create or replace function public.profile_directory()
returns table (
  id uuid,
  role text,
  name text,
  first_name text,
  last_name text,
  photo_url text,
  created_at timestamptz,
  push_opt_in boolean,
  accepted_terms_at timestamptz,
  accepted_terms_version text,
  over_18_confirmed_at timestamptz,
  banned_at timestamptz,
  ban_reason text,
  deleted_at timestamptz,
  coach_name text,
  secondary_coach_name text
)
language sql
stable
security definer
set search_path = public
as $$
  select
    p.id,
    p.role,
    case
      when p.role = 'coach'
       and not ((select public.is_owner()) or p.id = (select auth.uid()))
        then public.coach_public_name(p.id)
      else p.name
    end,
    case
      when p.role = 'coach'
       and not ((select public.is_owner()) or p.id = (select auth.uid()))
        then null
      else p.first_name
    end,
    case
      when p.role = 'coach'
       and not ((select public.is_owner()) or p.id = (select auth.uid()))
        then null
      else p.last_name
    end,
    p.photo_url,
    p.created_at,
    p.push_opt_in,
    p.accepted_terms_at,
    p.accepted_terms_version,
    p.over_18_confirmed_at,
    p.banned_at,
    p.ban_reason,
    p.deleted_at,
    case when p.role = 'coach' then public.coach_public_name(p.id) else null end,
    case
      when p.role = 'coach'
       and ((select public.is_owner()) or p.id = (select auth.uid()))
        then t.secondary_coach_name
      else null
    end
  from public.profiles p
  left join public.trainers t on t.profile_id = p.id
  where p.deleted_at is null
    and (select auth.uid()) is not null
    and (
      (select public.is_owner())
      or p.id = (select auth.uid())
      or p.role in ('coach', 'owner')
      or (
        (select public.current_user_role()) = 'coach'
        and p.role = 'client'
      )
    );
$$;

revoke all on function public.profile_directory() from public, anon;
grant execute on function public.profile_directory() to authenticated, service_role;

-- Email and phone for yourself, or every account if you are the owner.
-- A coach gets no row for a client.
create or replace function public.profile_contact_for(p_ids uuid[])
returns table (id uuid, email text, phone text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.email, p.phone
  from public.profiles p
  where p.id = any (coalesce(p_ids, array[]::uuid[]))
    and (
      p.id = (select auth.uid())
      or (select public.is_owner())
    );
$$;

revoke all on function public.profile_contact_for(uuid[]) from public, anon;
grant execute on function public.profile_contact_for(uuid[]) to authenticated, service_role;

-- Card, bank, Stripe, and balance fields. The client themselves, or the owner.
create or replace function public.client_billing_for(p_ids uuid[])
returns table (
  profile_id uuid,
  stripe_customer_id text,
  stripe_subscription_id text,
  stripe_schedule_id text,
  pending_plan_price_id text,
  billing_address jsonb,
  billing_anchor_day integer,
  balance_cents integer,
  has_outstanding_balance boolean,
  outstanding_balance_cents integer,
  outstanding_invoice_id text,
  outstanding_invoice_url text,
  outstanding_since timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select
    c.profile_id,
    c.stripe_customer_id,
    c.stripe_subscription_id,
    c.stripe_schedule_id,
    c.pending_plan_price_id,
    c.billing_address,
    c.billing_anchor_day,
    c.balance_cents,
    c.has_outstanding_balance,
    c.outstanding_balance_cents,
    c.outstanding_invoice_id,
    c.outstanding_invoice_url,
    c.outstanding_since
  from public.clients c
  where c.profile_id = any (coalesce(p_ids, array[]::uuid[]))
    and (
      c.profile_id = (select auth.uid())
      or (select public.is_owner())
    );
$$;

revoke all on function public.client_billing_for(uuid[]) from public, anon;
grant execute on function public.client_billing_for(uuid[]) to authenticated, service_role;

-- Full street address. The client themselves, the owner, or the service role.
-- A coach gets an error and uses client_billing_locality for city and state.
create or replace function public.client_billing_address(p_client uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  addr jsonb;
begin
  if p_client is null then
    return null;
  end if;
  if auth.role() is distinct from 'service_role'
     and p_client is distinct from (select auth.uid())
     and (select public.current_user_role()) is distinct from 'owner' then
    raise exception 'Not allowed to read that billing address.';
  end if;
  select c.billing_address into addr
  from public.clients c
  where c.profile_id = p_client;
  return addr;
end;
$$;

revoke all on function public.client_billing_address(uuid) from public, anon;
grant execute on function public.client_billing_address(uuid) to authenticated, service_role;

-- Emergency-contact number. The client themselves or the owner. Anyone else
-- gets null. Not the client's own phone.
create or replace function public.client_emergency_phone(p_client uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  found text;
begin
  if auth.role() is distinct from 'service_role'
     and p_client is distinct from (select auth.uid())
     and (select public.current_user_role()) is distinct from 'owner' then
    return null;
  end if;
  select c.emergency_contact_phone into found
  from public.clients
  where profile_id = p_client;
  return found;
end;
$$;

revoke all on function public.client_emergency_phone(uuid) from public, anon;
grant execute on function public.client_emergency_phone(uuid) to authenticated, service_role;

-- Pay rates. The owner, or the coach for their own row when that switch is on.
-- Another coach's rate is never returned. Depends on has_coach_permission,
-- which the earlier coach-permissions migration installs.
create or replace function public.trainer_pay_for(p_ids uuid[])
returns table (
  profile_id uuid,
  commission_rate numeric,
  payout_mode text,
  payout_rate_cents integer,
  referral_commission_percent numeric
)
language sql
stable
security definer
set search_path = public
as $$
  select
    t.profile_id,
    t.commission_rate,
    t.payout_mode,
    t.payout_rate_cents,
    t.referral_commission_percent
  from public.trainers t
  where t.profile_id = any (coalesce(p_ids, array[]::uuid[]))
    and (
      (select public.is_owner())
      or (
        t.profile_id = (select auth.uid())
        and public.has_coach_permission((select auth.uid()), 'see_own_revenue')
      )
    );
$$;

revoke all on function public.trainer_pay_for(uuid[]) from public, anon;
grant execute on function public.trainer_pay_for(uuid[]) to authenticated, service_role;

-- City and state only. A coach without the billing switch gets an empty
-- answer rather than the street. The full address stays in
-- client_billing_address.
create or replace function public.client_billing_locality(p_client uuid)
returns table (city text, state text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  addr jsonb;
begin
  select c.billing_address
    into addr
  from public.clients c
  where c.profile_id = p_client;

  if auth.role() is distinct from 'service_role'
     and p_client is distinct from (select auth.uid())
     and (select public.current_user_role()) is distinct from 'owner'
     and (select public.current_user_role()) is distinct from 'coach' then
    raise exception 'Not allowed to read that billing address.';
  end if;

  if (select public.current_user_role()) = 'coach'
     and p_client is distinct from (select auth.uid())
     and auth.role() is distinct from 'service_role'
     and not public.has_coach_permission((select auth.uid()), 'billing_access') then
    city := null;
    state := null;
    return next;
    return;
  end if;

  city := nullif(btrim(addr->>'city'), '');
  state := nullif(btrim(addr->>'state'), '');
  return next;
end;
$$;

revoke all on function public.client_billing_locality(uuid) from public, anon;
grant execute on function public.client_billing_locality(uuid) to authenticated, service_role;

-- Names for the Blocked users list. Only people the caller has blocked.
-- A coach is shown by coach name. Skipped when the blocks table is not
-- installed yet; the app then keeps the directory name.
do $blocks$
begin
  if to_regclass('public.blocks') is null then
    return;
  end if;
  execute $fn$
    create or replace function public.blocked_people_names()
    returns table (id uuid, name text)
    language sql
    stable
    security definer
    set search_path = public
    as $body$
      select
        b.blocked_id,
        case
          when p.role = 'coach' then public.coach_public_name(p.id)
          else coalesce(nullif(btrim(p.name), ''), 'Deleted user')
        end
      from public.blocks b
      join public.profiles p on p.id = b.blocked_id
      where b.blocker_id = (select auth.uid());
    $body$
  $fn$;
  execute 'revoke all on function public.blocked_people_names() from public, anon';
  execute 'grant execute on function public.blocked_people_names() to authenticated, service_role';
end
$blocks$;

-- Fail closed if a private column is still readable by a signed-in person
-- or by someone who is not signed in.
do $check$
declare
  bad text;
begin
  select string_agg(c.relname || '.' || a.attname, ', ' order by c.relname, a.attname)
    into bad
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  join pg_attribute a on a.attrelid = c.oid
  where n.nspname = 'public'
    and c.relname in ('profiles', 'clients', 'trainers')
    and c.relkind = 'r'
    and a.attnum > 0
    and not a.attisdropped
    and a.attname in (
      'email', 'phone', 'name', 'first_name', 'last_name', 'calendar_token',
      'sms_consent_at', 'sms_opted_out', 'chat_intro_seen_at', 'sms_undeliverable_at',
      'billing_address', 'stripe_customer_id', 'stripe_subscription_id',
      'stripe_schedule_id', 'pending_plan_price_id', 'balance_cents',
      'has_outstanding_balance', 'outstanding_balance_cents', 'outstanding_invoice_id',
      'outstanding_invoice_url', 'outstanding_since', 'emergency_contact_phone',
      'billing_anchor_day', 'grace_booking_used', 'commission_rate', 'payout_mode',
      'payout_rate_cents', 'referral_commission_percent', 'secondary_coach_name'
    )
    and (
      has_column_privilege('authenticated', c.oid::regclass, a.attname, 'SELECT')
      or has_column_privilege('anon', c.oid::regclass, a.attname, 'SELECT')
    );
  if bad is not null then
    raise exception 'private columns still readable: %', bad;
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public'
      and table_name = 'clients'
      and column_name = 'primary_trainer_id'
  ) and not has_column_privilege(
    'authenticated', 'public.clients'::regclass, 'primary_trainer_id', 'SELECT'
  ) then
    raise exception 'primary_trainer_id must stay readable';
  end if;
end
$check$;

drop table if exists public._private_lock_allow;

notify pgrst, 'reload schema';
