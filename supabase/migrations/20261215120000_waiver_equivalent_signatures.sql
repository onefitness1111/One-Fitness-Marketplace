-- Waiver wording can change without forcing a new signature, and a
-- client-record save can no longer wipe the signature list.
--
-- Not applied to the live database by this change. Do not run it until
-- the owner says so. Safe to run more than once, including after the
-- live hotfix that created waiver_equivalent_versions
-- (doc_id, old_hash, new_hash, reason, created_at). This file adds
-- created_by when that column is missing and does not remove reason.
--
-- The equivalents table stays server-only. Signed-in people read pairs
-- through waiver_equivalent_pairs and the owner records a pair through
-- record_waiver_equivalent. The table itself is not granted to anon,
-- authenticated, or public.
--
-- Does not grant anything on profiles. Does not read or write
-- primary_trainer_id.

create table if not exists public.waiver_equivalent_versions (
  doc_id text not null,
  old_hash text not null,
  new_hash text not null,
  reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  primary key (doc_id, old_hash)
);

alter table public.waiver_equivalent_versions
  add column if not exists reason text;

alter table public.waiver_equivalent_versions
  add column if not exists created_at timestamptz not null default now();

alter table public.waiver_equivalent_versions
  add column if not exists created_by uuid;

do $pk$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.waiver_equivalent_versions'::regclass
      and contype = 'p'
  ) then
    alter table public.waiver_equivalent_versions
      add constraint waiver_equivalent_versions_pkey primary key (doc_id, old_hash);
  end if;
end
$pk$;

comment on table public.waiver_equivalent_versions is
  'Old document hashes that still count as the current wording. Server-only. Clients read pairs through waiver_equivalent_pairs.';

alter table public.waiver_equivalent_versions enable row level security;

revoke all on table public.waiver_equivalent_versions from public, anon, authenticated;
revoke select, insert, update, delete, truncate, references, trigger on table public.waiver_equivalent_versions from public, anon, authenticated;

-- Postgres 17 grants MAINTAIN inside ALL. Older servers do not have it.
do $maintain$
begin
  execute 'revoke maintain on table public.waiver_equivalent_versions from public, anon, authenticated';
exception
  when syntax_error or undefined_object then
    null;
end
$maintain$;

grant all on table public.waiver_equivalent_versions to service_role;

-- A signed hash still covers the current wording when they are equal, or
-- when a chain of old->new pairs connects them. Depth is capped so a
-- cycle cannot spin.
create or replace function public.waiver_hash_accepted(
  p_doc_id text,
  p_signed_hash text,
  p_current_hash text
) returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  accepted boolean;
begin
  if p_signed_hash is null or btrim(p_signed_hash) = '' or p_current_hash is null then
    return false;
  end if;
  if p_signed_hash = p_current_hash then
    return true;
  end if;
  with recursive chain as (
    select p_signed_hash as hash, 0 as depth
    union all
    select e.new_hash, c.depth + 1
    from chain c
    join public.waiver_equivalent_versions e
      on e.doc_id = p_doc_id
     and e.old_hash = c.hash
     and c.depth < 8
  )
  select exists (select 1 from chain where hash = p_current_hash)
    into accepted;
  return coalesce(accepted, false);
end;
$$;

revoke all on function public.waiver_hash_accepted(text, text, text) from public, anon, authenticated;
grant execute on function public.waiver_hash_accepted(text, text, text) to service_role;

-- Pairs for the documents the caller already knows about. Nothing else
-- on the row (who recorded it, why) is returned.
create or replace function public.waiver_equivalent_pairs(p_doc_ids text[])
returns table (doc_id text, old_hash text, new_hash text)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'authenticated'
     and auth.role() is distinct from 'service_role' then
    return;
  end if;
  if p_doc_ids is null then
    return;
  end if;
  return query
    select e.doc_id, e.old_hash, e.new_hash
    from public.waiver_equivalent_versions e
    where e.doc_id = any (p_doc_ids);
end;
$$;

revoke all on function public.waiver_equivalent_pairs(text[]) from public, anon;
grant execute on function public.waiver_equivalent_pairs(text[]) to authenticated, service_role;

create or replace function public.record_waiver_equivalent(
  p_doc_id text,
  p_old_hash text,
  p_new_hash text
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role'
     and public.current_user_role() is distinct from 'owner' then
    raise exception 'Not allowed.';
  end if;
  if p_doc_id is null or btrim(p_doc_id) = '' then
    raise exception 'Document is required.';
  end if;
  if p_old_hash is null or p_old_hash !~ '^[0-9a-f]{64}$'
     or p_new_hash is null or p_new_hash !~ '^[0-9a-f]{64}$'
     or p_old_hash = p_new_hash then
    raise exception 'Those versions cannot be linked.';
  end if;
  insert into public.waiver_equivalent_versions as e
    (doc_id, old_hash, new_hash, created_at, created_by)
  values (p_doc_id, p_old_hash, p_new_hash, now(), auth.uid())
  on conflict (doc_id, old_hash) do update
    set new_hash = excluded.new_hash,
        created_at = excluded.created_at,
        created_by = excluded.created_by;
end;
$$;

revoke all on function public.record_waiver_equivalent(text, text, text) from public, anon;
grant execute on function public.record_waiver_equivalent(text, text, text) to authenticated, service_role;

create or replace function public.waiver_signed_client_count(p_doc_id text)
returns integer
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role'
     and public.current_user_role() is distinct from 'owner' then
    raise exception 'Not allowed.';
  end if;
  return (
    select count(distinct s.client_id)::integer
    from public.waiver_signatures s
    where s.doc_id = p_doc_id
  );
end;
$$;

revoke all on function public.waiver_signed_client_count(text) from public, anon;
grant execute on function public.waiver_signed_client_count(text) to authenticated, service_role;

-- General waivers only, same as the live trigger. Plan contracts are
-- checked by the app and by book_by_text. Coaches, the owner, and the
-- service role are not blocked here.
create or replace function public.enforce_waiver_before_booking()
returns trigger
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  missing text;
begin
  if new.cancelled_at is not null then
    return new;
  end if;
  if auth.role() = 'service_role' or public.current_user_role() in ('coach', 'owner') then
    return new;
  end if;

  select d.data->>'title' into missing
  from public.waiver_docs d
  cross join lateral (
    select encode(extensions.digest(convert_to(coalesce(d.data->>'body', ''), 'UTF8'), 'sha256'), 'hex') as cur
  ) h
  where coalesce((d.data->>'archived')::boolean, false) = false
    and coalesce((d.data->>'required')::boolean, true) = true
    and coalesce(d.data->>'scope', 'general') = 'general'
    and not exists (
      select 1
      from public.waiver_signatures s
      where s.client_id = new.client_id
        and s.doc_id = d.id
        and public.waiver_hash_accepted(d.id, s.document_version_hash, h.cur)
    )
  limit 1;

  if missing is not null then
    raise exception 'waiver-required: Please sign "%" before booking.', missing;
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_waiver_before_booking() from public, anon, authenticated;

do $trg$
begin
  if to_regclass('public.bookings') is null then
    return;
  end if;
  execute 'drop trigger if exists trg_enforce_waiver_before_booking on public.bookings';
  execute 'create trigger trg_enforce_waiver_before_booking before insert on public.bookings for each row execute function public.enforce_waiver_before_booking()';
end
$trg$;

-- Text booking checks every required document itself, because it runs
-- as the service role and the trigger steps aside. Point that check at
-- the same helper when the function is already installed.
do $patch_book$
declare
  src text;
  old_pred text := 'and s.document_version_hash = v_hash';
  new_pred text := $pred$and public.waiver_hash_accepted(coalesce(v_doc->>'id', ''), s.document_version_hash, v_hash)$pred$;
begin
  if to_regprocedure('public.book_by_text(uuid,uuid,date,integer,text,text,text,text,timestamptz)') is null then
    raise notice 'book_by_text is not installed yet';
    return;
  end if;
  src := pg_get_functiondef('public.book_by_text(uuid,uuid,date,integer,text,text,text,text,timestamptz)'::regprocedure);
  if src like '%waiver_hash_accepted%' then
    return;
  end if;
  if position(old_pred in src) = 0 then
    raise exception 'book_by_text waiver check was not found';
  end if;
  execute replace(src, old_pred, new_pred);
end
$patch_book$;

-- Locked merge of the keys the app is allowed to write. signatures is
-- never one of them: a save cannot replace the signature list.
create or replace function public.patch_client_record(p_client uuid, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  row_data jsonb;
  k text;
begin
  if auth.role() is distinct from 'service_role'
     and auth.uid() is distinct from p_client
     and public.current_user_role() not in ('coach', 'owner') then
    raise exception 'Not allowed.';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'Nothing to save.';
  end if;
  p_patch := p_patch - 'signatures';
  if p_patch = '{}'::jsonb then
    return;
  end if;
  if p_patch ? 'foodLog'
     and auth.role() is distinct from 'service_role'
     and auth.uid() is distinct from p_client
     and public.current_user_role() is distinct from 'owner' then
    raise exception 'Only the client can update their food log.';
  end if;
  if p_patch ? 'nutritionDisplay'
     and jsonb_typeof(p_patch->'nutritionDisplay') is distinct from 'object' then
    raise exception 'Nothing to save.';
  end if;
  if p_patch ? 'healthDisplay'
     and jsonb_typeof(p_patch->'healthDisplay') is distinct from 'object' then
    raise exception 'Nothing to save.';
  end if;
  for k in select jsonb_object_keys(p_patch) loop
    if k not in (
      'nutrition', 'myMeals', 'savedNutritionPrograms',
      'measurements', 'trainerNotes', 'photos', 'intake',
      'foodLog', 'progressGoal', 'nutritionDisplay', 'healthDisplay',
      'habitSettings', 'habitLogs', 'comms', 'savedPrograms', 'programDays',
      'workoutLogs', 'challengeProgress', 'challengeBadges', 'programRefresh',
      'workoutCompleteSeen', 'reviewPromptConsidered', 'tourSeen'
    ) then
      raise exception 'That part of the record cannot be saved this way.';
    end if;
  end loop;

  select data into row_data
    from public.client_records
   where profile_id = p_client
   for update;
  if row_data is null then
    insert into public.client_records (profile_id, data) values (p_client, p_patch);
    return;
  end if;
  update public.client_records
     set data = coalesce(row_data, '{}'::jsonb) || p_patch
   where profile_id = p_client;
end;
$$;

revoke all on function public.patch_client_record(uuid, jsonb) from public, anon;
grant execute on function public.patch_client_record(uuid, jsonb) to authenticated, service_role;

-- sign-waiver appends one signature under the row lock. Other keys in
-- p_fields are merged. signatures inside p_fields is ignored so the
-- caller cannot replace the list it just appended to.
create or replace function public.append_client_waiver_signature(
  p_client uuid,
  p_signature jsonb,
  p_fields jsonb default '{}'::jsonb
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  row_data jsonb;
  extra jsonb;
  sigs jsonb;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Not allowed.';
  end if;
  if p_client is null or p_signature is null or jsonb_typeof(p_signature) <> 'object' then
    raise exception 'Nothing to save.';
  end if;
  extra := coalesce(p_fields, '{}'::jsonb) - 'signatures';

  perform pg_advisory_xact_lock(hashtext('client_record'), hashtext(p_client::text));

  select data into row_data
    from public.client_records
   where profile_id = p_client
   for update;

  if not found then
    insert into public.client_records (profile_id, data)
    values (
      p_client,
      extra || jsonb_build_object('signatures', jsonb_build_array(p_signature))
    );
    return;
  end if;

  sigs := coalesce(row_data->'signatures', '[]'::jsonb);
  if jsonb_typeof(sigs) <> 'array' then
    sigs := '[]'::jsonb;
  end if;
  sigs := sigs || jsonb_build_array(p_signature);

  update public.client_records
     set data = jsonb_set(coalesce(row_data, '{}'::jsonb) || extra, '{signatures}', sigs, true)
   where profile_id = p_client;
end;
$$;

revoke all on function public.append_client_waiver_signature(uuid, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.append_client_waiver_signature(uuid, jsonb, jsonb) to service_role;

-- A signed-in save of the whole data column keeps the signature list
-- already stored. The service role (sign-waiver, and a migration) may
-- change it. A session with no JWT role, such as a migration, may too.
create or replace function public.client_records_preserve_signatures()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') in ('authenticated', 'anon') then
    if tg_op = 'UPDATE' and old.data ? 'signatures' then
      new.data := jsonb_set(
        coalesce(new.data, '{}'::jsonb),
        '{signatures}',
        old.data->'signatures',
        true
      );
    else
      new.data := coalesce(new.data, '{}'::jsonb) - 'signatures';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.client_records_preserve_signatures() from public, anon, authenticated;

drop trigger if exists trg_client_records_preserve_signatures on public.client_records;
create trigger trg_client_records_preserve_signatures
  before insert or update on public.client_records
  for each row execute function public.client_records_preserve_signatures();

alter table public.waiver_docs
  add column if not exists updated_at timestamptz default now();

create or replace function public.waiver_docs_touch_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if new.updated_at is null then
      new.updated_at := clock_timestamp();
    end if;
    return new;
  end if;
  if new.data->>'body' is distinct from old.data->>'body' then
    new.updated_at := clock_timestamp();
  end if;
  return new;
end;
$$;

revoke all on function public.waiver_docs_touch_updated_at() from public, anon, authenticated;

drop trigger if exists trg_waiver_docs_touch_updated_at on public.waiver_docs;
create trigger trg_waiver_docs_touch_updated_at
  before insert or update on public.waiver_docs
  for each row execute function public.waiver_docs_touch_updated_at();
