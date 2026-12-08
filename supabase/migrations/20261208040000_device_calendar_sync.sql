-- Phone calendar sync. Additive. Do not apply this file to the live
-- database until the owner says so.
--
-- profiles has no table-level SELECT for signed-in users. A new column
-- stays invisible until it is granted. This grants only
-- device_calendar_sync. It does not grant email, phone, name, first_name,
-- or last_name.
--
-- The wide profiles SELECT policy still lets a signed-in person read the
-- granted columns of every profile. This flag is not one of those shared
-- columns in practice: the read and write the app uses are the functions
-- below, and each one checks auth.uid(). A trigger also puts the flag
-- back if anyone, including the owner, writes it on someone else's row.
-- The calendar they picked stays on the phone. Only the on/off flag is
-- stored on the account, so a new phone can ask again.

alter table public.profiles
  add column if not exists device_calendar_sync boolean not null default false;

alter table public.profiles
  add column if not exists device_calendar_sync_updated_at timestamptz;

comment on column public.profiles.device_calendar_sync is
  'True when this person wants sessions written to a calendar on their phone. The calendar itself is chosen on the device.';

grant select (device_calendar_sync) on table public.profiles to authenticated;
grant update (device_calendar_sync) on table public.profiles to authenticated;

create or replace function public.my_device_calendar_sync()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (
      select p.device_calendar_sync
      from public.profiles p
      where p.id = (select auth.uid())
    ),
    false
  );
$$;

revoke all on function public.my_device_calendar_sync() from public, anon;
grant execute on function public.my_device_calendar_sync() to authenticated;

create or replace function public.set_my_device_calendar_sync(p_on boolean)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  next_on boolean := coalesce(p_on, false);
begin
  if (select auth.uid()) is null then
    raise exception 'Not signed in.';
  end if;
  update public.profiles
     set device_calendar_sync = next_on,
         device_calendar_sync_updated_at = now()
   where id = (select auth.uid());
  return next_on;
end;
$$;

revoke all on function public.set_my_device_calendar_sync(boolean) from public, anon;
grant execute on function public.set_my_device_calendar_sync(boolean) to authenticated;

-- True only when this person already has a subscribed feed. The token
-- itself is never returned, and nobody else's row is read.
create or replace function public.my_calendar_feed_exists()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.calendar_token is not null
      and length(btrim(p.calendar_token)) > 0
  );
$$;

revoke all on function public.my_calendar_feed_exists() from public, anon;
grant execute on function public.my_calendar_feed_exists() to authenticated;

create or replace function public.profiles_guard_device_calendar_sync()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role'
     and (select auth.uid()) is distinct from old.id
     and new.device_calendar_sync is distinct from old.device_calendar_sync
  then
    new.device_calendar_sync := old.device_calendar_sync;
    new.device_calendar_sync_updated_at := old.device_calendar_sync_updated_at;
  elsif new.device_calendar_sync is distinct from old.device_calendar_sync then
    new.device_calendar_sync_updated_at := now();
  end if;
  return new;
end;
$$;

revoke all on function public.profiles_guard_device_calendar_sync() from public, anon, authenticated;

drop trigger if exists profiles_guard_device_calendar_sync on public.profiles;
create trigger profiles_guard_device_calendar_sync
  before update of device_calendar_sync on public.profiles
  for each row
  execute function public.profiles_guard_device_calendar_sync();

-- anon already has table-level UPDATE on profiles. That privilege covers
-- every column, so has_column_privilege reports UPDATE on this new flag
-- even though this file never granted the column. Row rules still stop
-- anon from changing a row. This revoke removes a column grant only. It
-- does not take away anon's table-level UPDATE, or any other grant.
revoke select (device_calendar_sync, device_calendar_sync_updated_at),
       update (device_calendar_sync, device_calendar_sync_updated_at)
  on table public.profiles
  from anon;

-- Fail this file if it opened a contact column, or if the new flag is
-- missing for a signed-in user. The anon check looks at pg_attribute.attacl,
-- which is an explicit column grant. information_schema.column_privileges
-- also lists table-level UPDATE, so it cannot tell those apart.
do $check$
declare
  anon_column_grant text;
begin
  select string_agg(a.attname || ' ' || acl.privilege_type, ', ' order by a.attname, acl.privilege_type)
    into anon_column_grant
  from pg_attribute a
  join pg_class c on c.oid = a.attrelid
  join pg_namespace n on n.oid = c.relnamespace
  cross join lateral aclexplode(a.attacl) acl
  join pg_roles r on r.oid = acl.grantee
  where n.nspname = 'public'
    and c.relname = 'profiles'
    and a.attname in ('device_calendar_sync', 'device_calendar_sync_updated_at')
    and r.rolname = 'anon'
    and acl.privilege_type in ('SELECT', 'UPDATE');
  if anon_column_grant is not null then
    raise exception 'anon must not have a column grant on device_calendar_sync: %', anon_column_grant;
  end if;
  if not has_column_privilege('authenticated', 'public.profiles'::regclass, 'device_calendar_sync', 'SELECT') then
    raise exception 'device_calendar_sync must be readable by the signed-in user';
  end if;
  if not has_column_privilege('authenticated', 'public.profiles'::regclass, 'device_calendar_sync', 'UPDATE') then
    raise exception 'device_calendar_sync must be updatable by the signed-in user';
  end if;
  if has_column_privilege('authenticated', 'public.profiles'::regclass, 'email', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'phone', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'name', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'first_name', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'last_name', 'SELECT') then
    raise exception 'device calendar sync migration must not make contact columns readable';
  end if;
end
$check$;

notify pgrst, 'reload schema';
