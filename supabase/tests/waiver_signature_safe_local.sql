-- Throwaway database only. Never run this against the live project.
--   sudo -u postgres createdb waiver_sig_test
--   sudo -u postgres psql -d waiver_sig_test -v ON_ERROR_STOP=1 -f supabase/tests/waiver_signature_safe_local.sql
-- Stops on the first wrong result.
\set ON_ERROR_STOP 1

create schema if not exists auth;
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create extension if not exists dblink;

create or replace function auth.role() returns text
language sql stable as $$
  select coalesce(nullif(current_setting('test.role', true), ''), 'authenticated')
$$;

create or replace function auth.uid() returns uuid
language sql stable as $$
  select nullif(current_setting('test.uid', true), '')::uuid
$$;

create or replace function public.current_user_role() returns text
language sql stable as $$
  select coalesce(nullif(current_setting('test.user_role', true), ''), 'client')
$$;

do $$ begin
  create role anon;
  create role authenticated;
  create role service_role;
exception when duplicate_object then null;
end $$;

create table public.client_records (
  profile_id uuid primary key,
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

create table public.bookings (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  cancelled_at timestamptz
);

\ir ../migrations/20261215120000_waiver_equivalent_signatures.sql

create or replace function public.assert_true(cond boolean, msg text)
returns void
language plpgsql as $$
begin
  if cond is distinct from true then
    raise exception 'FAIL: %', msg;
  end if;
end $$;

-- The equivalents table is not readable by signed-in clients.
do $priv$
begin
  set local role authenticated;
  begin
    perform 1 from public.waiver_equivalent_versions;
    raise exception 'FAIL: authenticated read waiver_equivalent_versions';
  exception
    when insufficient_privilege then
      null;
  end;
end
$priv$;

do $priv$
begin
  set local role anon;
  begin
    perform 1 from public.waiver_equivalent_versions;
    raise exception 'FAIL: anon read waiver_equivalent_versions';
  exception
    when insufficient_privilege then
      null;
  end;
end
$priv$;

do $priv$
begin
  set local role authenticated;
  begin
    perform public.append_client_waiver_signature(
      '11111111-1111-1111-1111-111111111111',
      '{"id":"x"}'::jsonb,
      '{}'::jsonb
    );
    raise exception 'FAIL: authenticated appended a signature';
  exception
    when insufficient_privilege then
      null;
  end;
end
$priv$;

select public.assert_true(
  (
    select count(*) = 0
    from information_schema.role_table_grants
    where table_schema = 'public'
      and table_name = 'waiver_equivalent_versions'
      and grantee in ('anon', 'authenticated', 'PUBLIC')
  ),
  'equivalents table still granted to anon, authenticated, or public'
);

-- Owner records a pair. A client cannot.
select set_config('test.role', 'authenticated', false);
select set_config('test.user_role', 'client', false);
select set_config('test.uid', '11111111-1111-1111-1111-111111111111', false);

do $$
begin
  perform public.record_waiver_equivalent(
    'signup-waiver',
    repeat('a', 64),
    repeat('b', 64)
  );
  raise exception 'FAIL: a client recorded an equivalent';
exception
  when others then
    if sqlerrm not like '%Not allowed%' then
      raise;
    end if;
end $$;

select set_config('test.user_role', 'owner', false);
select set_config('test.uid', '22222222-2222-2222-2222-222222222222', false);
select public.record_waiver_equivalent(
  'signup-waiver',
  repeat('a', 64),
  repeat('b', 64)
);
select public.record_waiver_equivalent(
  'other-doc',
  repeat('c', 64),
  repeat('d', 64)
);

select public.assert_true(
  (select created_by = '22222222-2222-2222-2222-222222222222'::uuid
     from public.waiver_equivalent_versions
    where doc_id = 'signup-waiver'),
  'created_by was not the owner'
);

select set_config('test.role', 'authenticated', false);
select set_config('test.user_role', 'client', false);

select public.assert_true(
  (select count(*) = 1 from public.waiver_equivalent_pairs(array['signup-waiver'])),
  'pairs RPC did not limit itself to the requested document'
);
select public.assert_true(
  (select old_hash = repeat('a', 64) and new_hash = repeat('b', 64)
     from public.waiver_equivalent_pairs(array['signup-waiver'])),
  'pairs RPC returned the wrong hashes'
);
select public.assert_true(
  (select count(*) = 0 from public.waiver_equivalent_pairs(null::text[])),
  'pairs RPC returned rows when no documents were asked for'
);

-- Booking trigger: an old hash counts once it is linked, including a chain.
-- The session is a client for this insert.
insert into public.waiver_docs (id, data) values
  ('signup-waiver', jsonb_build_object('title', 'Liability waiver', 'body', 'version-c', 'scope', 'general', 'required', true)),
  ('plan-only', jsonb_build_object('title', 'Semi-Private Coaching', 'body', 'plan terms', 'scope', 'plan', 'required', true, 'planId', 'pkg'));

insert into public.waiver_signatures (client_id, doc_id, document_version_hash) values (
  '11111111-1111-1111-1111-111111111111',
  'signup-waiver',
  encode(extensions.digest(convert_to('version-a', 'UTF8'), 'sha256'), 'hex')
);

do $$
begin
  insert into public.bookings (client_id) values ('11111111-1111-1111-1111-111111111111');
  raise exception 'FAIL: booking succeeded without an equivalent signature';
exception
  when others then
    if sqlerrm not like '%waiver-required%' then
      raise;
    end if;
end $$;

select set_config('test.user_role', 'owner', false);
select public.record_waiver_equivalent(
  'signup-waiver',
  encode(extensions.digest(convert_to('version-a', 'UTF8'), 'sha256'), 'hex'),
  encode(extensions.digest(convert_to('version-b', 'UTF8'), 'sha256'), 'hex')
);
select public.record_waiver_equivalent(
  'signup-waiver',
  encode(extensions.digest(convert_to('version-b', 'UTF8'), 'sha256'), 'hex'),
  encode(extensions.digest(convert_to('version-c', 'UTF8'), 'sha256'), 'hex')
);
select set_config('test.user_role', 'client', false);

select public.assert_true(
  public.waiver_hash_accepted(
    'signup-waiver',
    encode(extensions.digest(convert_to('version-a', 'UTF8'), 'sha256'), 'hex'),
    encode(extensions.digest(convert_to('version-c', 'UTF8'), 'sha256'), 'hex')
  ),
  'a chain of equivalents did not cover the original signature'
);

insert into public.bookings (client_id) values ('11111111-1111-1111-1111-111111111111');
select public.assert_true(
  (select count(*) = 1 from public.bookings),
  'equivalent signature did not allow the booking'
);

-- A plan contract is not what this trigger checks. The general waiver is
-- already satisfied, so a missing plan signature does not block the insert.
insert into public.bookings (client_id) values ('11111111-1111-1111-1111-111111111111');

-- Wording change bumps updated_at. A title-only change does not.
do $$
declare
  before_at timestamptz;
  after_at timestamptz;
begin
  select updated_at into before_at from public.waiver_docs where id = 'signup-waiver';
  perform pg_sleep(0.05);
  update public.waiver_docs
     set data = jsonb_set(data, '{title}', '"Still the same body"')
   where id = 'signup-waiver';
  select updated_at into after_at from public.waiver_docs where id = 'signup-waiver';
  if after_at is distinct from before_at then
    raise exception 'FAIL: title-only edit moved updated_at';
  end if;
  perform pg_sleep(0.05);
  update public.waiver_docs
     set data = jsonb_set(data, '{body}', '"version-d"')
   where id = 'signup-waiver';
  select updated_at into after_at from public.waiver_docs where id = 'signup-waiver';
  if after_at <= before_at then
    raise exception 'FAIL: body edit did not move updated_at';
  end if;
end $$;

-- A normal save patches its own key and cannot replace signatures.
select set_config('test.role', 'service_role', false);
select public.append_client_waiver_signature(
  '11111111-1111-1111-1111-111111111111',
  '{"id":"sig-real","docId":"signup-waiver","documentVersionHash":"abc"}'::jsonb,
  '{"photoVideoOptOut":false}'::jsonb
);

select set_config('test.role', 'authenticated', false);
select set_config('test.uid', '11111111-1111-1111-1111-111111111111', false);
select set_config('test.user_role', 'client', false);
select public.patch_client_record(
  '11111111-1111-1111-1111-111111111111',
  '{"habitLogs":[{"date":"2026-12-15"}],"signatures":[{"docId":"forged"}]}'::jsonb
);

select public.assert_true(
  (select data->'habitLogs'->0->>'date' = '2026-12-15'
     and data->'signatures'->0->>'id' = 'sig-real'
     and data->'signatures'->0->>'docId' is distinct from 'forged'
     from public.client_records
    where profile_id = '11111111-1111-1111-1111-111111111111'),
  'patch wrote signatures or dropped the real one'
);

-- A whole-column write from the app also keeps the stored signatures.
update public.client_records
   set data = '{"habitLogs":[{"date":"kept"}],"signatures":[{"docId":"forged"}]}'::jsonb
 where profile_id = '11111111-1111-1111-1111-111111111111';

select public.assert_true(
  (select data->'habitLogs'->0->>'date' = 'kept'
     and data->'signatures'->0->>'id' = 'sig-real'
     from public.client_records
    where profile_id = '11111111-1111-1111-1111-111111111111'),
  'a whole-column save replaced the signature list'
);

-- Concurrent sign and save. The save holds a stale copy with no signature.
-- The signature append commits first; the save must not erase it.
create or replace function public.test_stale_client_save(p_client uuid)
returns text
language plpgsql as $$
begin
  perform set_config('test.role', 'authenticated', false);
  perform set_config('test.uid', p_client::text, false);
  perform set_config('test.user_role', 'client', false);
  update public.client_records
     set data = '{"habitLogs":[{"date":"during-sign"}],"signatures":[]}'::jsonb
   where profile_id = p_client;
  return 'ok';
end $$;

delete from public.client_records where profile_id = '33333333-3333-3333-3333-333333333333';
insert into public.client_records (profile_id, data)
values ('33333333-3333-3333-3333-333333333333', '{"habitLogs":[],"signatures":[]}'::jsonb);

select dblink_connect('saver', 'dbname=' || current_database());

begin;
select set_config('test.role', 'service_role', true);
select public.append_client_waiver_signature(
  '33333333-3333-3333-3333-333333333333',
  '{"id":"sig-concurrent","docId":"signup-waiver","documentVersionHash":"def"}'::jsonb,
  '{}'::jsonb
);
select dblink_send_query(
  'saver',
  'select public.test_stale_client_save(''33333333-3333-3333-3333-333333333333'')'
);
select pg_sleep(0.4);
commit;

select * from dblink_get_result('saver') as t(ok text);
select dblink_disconnect('saver');

select public.assert_true(
  (select data->'habitLogs'->0->>'date' = 'during-sign'
     and data->'signatures'->0->>'id' = 'sig-concurrent'
     from public.client_records
    where profile_id = '33333333-3333-3333-3333-333333333333'),
  'a save during signing lost the signature or the habit log'
);

-- Coach and owner inserts are not blocked by the trigger.
select set_config('test.user_role', 'coach', false);
insert into public.bookings (client_id) values ('44444444-4444-4444-4444-444444444444');
