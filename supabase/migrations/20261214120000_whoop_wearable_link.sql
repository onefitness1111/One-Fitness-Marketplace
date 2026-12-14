-- WHOOP link, token storage, and the phone-vs-WHOOP merge.
--
-- Not applied to the live database. The owner applies this file himself
-- after a backup. Nothing here reads or writes profile contact columns
-- or the trainer assignment column.
--
-- health_connections stays one row per client. source may be 'whoop' only
-- when WHOOP is the client's only connection. A phone connection keeps
-- apple_health or health_connect. Tokens live in wearable_links, which the
-- app cannot read.
--
-- Apple Health and Health Connect still upsert health_daily_stats the same
-- way. The before-write trigger keeps a WHOOP fill when the phone sends
-- null, and lets a phone number replace a WHOOP fill. A WHOOP sync runs as
-- the service role (auth.uid() is null) and is stored as sent, after the
-- edge function has already refused to replace phone numbers.
-- Same rules as mergePhoneDay and mergeWhoopDay in
-- supabase/functions/_shared/whoop.mjs.

-- Inline checks are named {table}_{column}_check. Drop whatever check still
-- limits source, including a name that does not match that default.
do $$
declare
  r record;
begin
  for r in
    select t.relname, c.conname
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where n.nspname = 'public'
      and t.relname in ('health_connections', 'health_workouts')
      and c.contype = 'c'
      and pg_get_constraintdef(c.oid) ilike '%source%'
  loop
    execute format('alter table public.%I drop constraint %I', r.relname, r.conname);
  end loop;
end $$;

alter table public.health_connections
  add constraint health_connections_source_check
  check (source in ('apple_health', 'health_connect', 'whoop'));

alter table public.health_workouts
  add constraint health_workouts_source_check
  check (source in ('apple_health', 'health_connect', 'whoop'));

alter table public.health_daily_stats
  add column if not exists recovery_pct numeric,
  add column if not exists strain numeric,
  add column if not exists sleep_performance_pct numeric,
  add column if not exists field_sources jsonb not null default '{}'::jsonb;

alter table public.health_daily_stats drop constraint if exists health_daily_stats_recovery_pct_check;
alter table public.health_daily_stats
  add constraint health_daily_stats_recovery_pct_check
  check (recovery_pct is null or (recovery_pct >= 0 and recovery_pct <= 100));

alter table public.health_daily_stats drop constraint if exists health_daily_stats_strain_check;
alter table public.health_daily_stats
  add constraint health_daily_stats_strain_check
  check (strain is null or (strain >= 0 and strain <= 21));

alter table public.health_daily_stats drop constraint if exists health_daily_stats_sleep_performance_pct_check;
alter table public.health_daily_stats
  add constraint health_daily_stats_sleep_performance_pct_check
  check (sleep_performance_pct is null or (sleep_performance_pct >= 0 and sleep_performance_pct <= 100));

comment on column public.health_daily_stats.field_sources is
  'Per-field writer: apple_health, health_connect, or whoop. Phone numbers win. WHOOP fills only an empty value.';
comment on column public.health_daily_stats.recovery_pct is
  'WHOOP recovery score, 0 to 100. The phone does not write this column.';
comment on column public.health_daily_stats.strain is
  'WHOOP day strain, 0 to 21. The phone does not write this column.';
comment on column public.health_daily_stats.sleep_performance_pct is
  'WHOOP sleep performance, 0 to 100. The phone does not write this column.';

create table if not exists public.wearable_links (
  client_id uuid not null references public.profiles (id) on delete cascade,
  provider text not null check (provider in ('whoop')),
  provider_user_id text,
  access_token text,
  refresh_token text,
  expires_at timestamptz,
  scopes text not null default '',
  status text not null default 'active' check (status in ('active', 'revoked', 'error')),
  last_sync_at timestamptz,
  last_error text,
  refresh_lock_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (client_id, provider)
);

comment on table public.wearable_links is
  'Server-only WHOOP tokens. Access and refresh tokens are AES-GCM ciphertext. No app policy and no app grant.';

create unique index if not exists wearable_links_provider_user_idx
  on public.wearable_links (provider, provider_user_id)
  where provider_user_id is not null;

create table if not exists public.wearable_oauth_states (
  state text primary key check (char_length(state) = 8),
  client_id uuid not null references public.profiles (id) on delete cascade,
  provider text not null check (provider in ('whoop')),
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);

comment on table public.wearable_oauth_states is
  'One-time WHOOP OAuth state. WHOOP requires the state to be 8 characters. Server-only.';

create index if not exists wearable_oauth_states_expires_idx
  on public.wearable_oauth_states (expires_at);

alter table public.wearable_links enable row level security;
alter table public.wearable_oauth_states enable row level security;

-- No policies. Signed-in and anonymous roles get no privileges, including
-- the extras (MAINTAIN, TRUNCATE, REFERENCES, TRIGGER) that default
-- privileges on schema public grant to authenticated when a table is created.
revoke all on table public.wearable_links from public, anon, authenticated;
revoke maintain, truncate, references, trigger on table public.wearable_links from public, anon, authenticated;
revoke all on table public.wearable_oauth_states from public, anon, authenticated;
revoke maintain, truncate, references, trigger on table public.wearable_oauth_states from public, anon, authenticated;

grant all on table public.wearable_links to service_role;
grant all on table public.wearable_oauth_states to service_role;

-- Atomic refresh lock. WHOOP rotates refresh tokens, so two syncs must not
-- present the same one. Authenticated cannot call this.
create or replace function public.wearable_claim_refresh_lock(
  p_client uuid,
  p_provider text,
  p_hold_seconds integer
)
returns boolean
language plpgsql
security invoker
set search_path to 'public'
as $$
begin
  update public.wearable_links
  set refresh_lock_until = now() + make_interval(secs => greatest(p_hold_seconds, 1))
  where client_id = p_client
    and provider = p_provider
    and (refresh_lock_until is null or refresh_lock_until < now());
  return found;
end;
$$;

revoke all on function public.wearable_claim_refresh_lock(uuid, text, integer) from public;
revoke all on function public.wearable_claim_refresh_lock(uuid, text, integer) from anon, authenticated;
grant execute on function public.wearable_claim_refresh_lock(uuid, text, integer) to service_role;

create or replace function public.health_daily_stats_apply_phone_merge()
returns trigger
language plpgsql
security invoker
set search_path to 'public'
as $$
declare
  phone_source text;
  sources jsonb;
begin
  -- Service-role writes already applied mergeWhoopDay. Do not relabel them.
  if auth.uid() is null then
    return new;
  end if;

  select h.source into phone_source
  from public.health_connections h
  where h.client_id = new.client_id;

  if phone_source is null or phone_source not in ('apple_health', 'health_connect') then
    phone_source := 'apple_health';
  end if;

  if tg_op = 'UPDATE' then
    sources := coalesce(old.field_sources, '{}'::jsonb);
    new.recovery_pct := old.recovery_pct;
    new.strain := old.strain;
    new.sleep_performance_pct := old.sleep_performance_pct;
  else
    sources := '{}'::jsonb;
    new.recovery_pct := null;
    new.strain := null;
    new.sleep_performance_pct := null;
  end if;

  if new.steps is not null then
    sources := jsonb_set(sources, '{steps}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.steps is not null and sources->>'steps' = 'whoop' then
    new.steps := old.steps;
  else
    sources := sources - 'steps';
  end if;

  if new.active_energy_kcal is not null then
    sources := jsonb_set(sources, '{active_energy_kcal}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.active_energy_kcal is not null and sources->>'active_energy_kcal' = 'whoop' then
    new.active_energy_kcal := old.active_energy_kcal;
  else
    sources := sources - 'active_energy_kcal';
  end if;

  if new.resting_heart_rate is not null then
    sources := jsonb_set(sources, '{resting_heart_rate}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.resting_heart_rate is not null and sources->>'resting_heart_rate' = 'whoop' then
    new.resting_heart_rate := old.resting_heart_rate;
  else
    sources := sources - 'resting_heart_rate';
  end if;

  if new.heart_rate is not null then
    sources := jsonb_set(sources, '{heart_rate}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.heart_rate is not null and sources->>'heart_rate' = 'whoop' then
    new.heart_rate := old.heart_rate;
  else
    sources := sources - 'heart_rate';
  end if;

  if new.sleep_minutes is not null then
    sources := jsonb_set(sources, '{sleep_minutes}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.sleep_minutes is not null and sources->>'sleep_minutes' = 'whoop' then
    new.sleep_minutes := old.sleep_minutes;
  else
    sources := sources - 'sleep_minutes';
  end if;

  if new.hrv_ms is not null then
    sources := jsonb_set(sources, '{hrv_ms}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.hrv_ms is not null and sources->>'hrv_ms' = 'whoop' then
    new.hrv_ms := old.hrv_ms;
  else
    sources := sources - 'hrv_ms';
  end if;

  if new.weight_lb is not null then
    sources := jsonb_set(sources, '{weight_lb}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.weight_lb is not null and sources->>'weight_lb' = 'whoop' then
    new.weight_lb := old.weight_lb;
  else
    sources := sources - 'weight_lb';
  end if;

  if new.body_fat_pct is not null then
    sources := jsonb_set(sources, '{body_fat_pct}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.body_fat_pct is not null and sources->>'body_fat_pct' = 'whoop' then
    new.body_fat_pct := old.body_fat_pct;
  else
    sources := sources - 'body_fat_pct';
  end if;

  if new.lean_mass_lb is not null then
    sources := jsonb_set(sources, '{lean_mass_lb}', to_jsonb(phone_source), true);
  elsif tg_op = 'UPDATE' and old.lean_mass_lb is not null and sources->>'lean_mass_lb' = 'whoop' then
    new.lean_mass_lb := old.lean_mass_lb;
  else
    sources := sources - 'lean_mass_lb';
  end if;

  new.field_sources := sources;
  return new;
end;
$$;

revoke all on function public.health_daily_stats_apply_phone_merge() from public;
revoke all on function public.health_daily_stats_apply_phone_merge() from anon;
grant execute on function public.health_daily_stats_apply_phone_merge() to authenticated, service_role;

drop trigger if exists health_daily_stats_phone_merge on public.health_daily_stats;
create trigger health_daily_stats_phone_merge
  before insert or update on public.health_daily_stats
  for each row
  execute function public.health_daily_stats_apply_phone_merge();

create or replace function public.health_workouts_drop_overlapping_whoop()
returns trigger
language plpgsql
security invoker
set search_path to 'public'
as $$
begin
  if new.source is null or new.source not in ('apple_health', 'health_connect') then
    return new;
  end if;
  delete from public.health_workouts w
  where w.client_id = new.client_id
    and w.source = 'whoop'
    and w.id is distinct from new.id
    and (
      abs(extract(epoch from (w.started_at - new.started_at))) < 600
      or (
        w.started_at <= coalesce(new.ended_at, new.started_at)
        and new.started_at <= coalesce(w.ended_at, w.started_at)
      )
    );
  return new;
end;
$$;

revoke all on function public.health_workouts_drop_overlapping_whoop() from public;
revoke all on function public.health_workouts_drop_overlapping_whoop() from anon;
grant execute on function public.health_workouts_drop_overlapping_whoop() to authenticated, service_role;

drop trigger if exists health_workouts_phone_wins on public.health_workouts;
create trigger health_workouts_phone_wins
  after insert or update on public.health_workouts
  for each row
  when (new.source in ('apple_health', 'health_connect'))
  execute function public.health_workouts_drop_overlapping_whoop();

-- No cron is created here. wearable-sync-daily is documented beside the
-- function and stays unscheduled until the owner asks for it.

notify pgrst, 'reload schema';
