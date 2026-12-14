-- One program build at a time for a client, and a save that only
-- replaces the draft list on the latest row.
--
-- A build takes about two minutes. The function used to read
-- client_records at the start and write that whole data blob back at
-- the end. A second build started in that window saved over the first,
-- and a success response could come back after a newer write had
-- already replaced the row. claim_program_build takes a short lock
-- (it expires after 4 minutes if the run never finishes).
-- save_program_draft changes only the draft list, on the row as it
-- stands at save time, and reports whether that draft is present.
--
-- Not applied to the live database by this change. Do not apply it
-- until the owner says so. Take a backup first.
--
-- Default privileges on schema public grant authenticated every
-- privilege on a new table. On this Postgres 17 database, ALL includes
-- MAINTAIN. Those grants land when the table is created. This file
-- revokes them. It does not change ALTER DEFAULT PRIVILEGES. It does
-- not grant anything on profiles, clients, or trainers, and it does
-- not read or write primary_trainer_id.

create table if not exists public.program_builds (
  client_id uuid primary key references public.profiles (id) on delete cascade,
  kind text not null,
  started_at timestamptz not null default now(),
  token uuid not null,
  constraint program_builds_kind_check check (kind in ('training', 'nutrition'))
);

comment on table public.program_builds is
  'One in-progress program build per client. The row is removed when the build finishes, and a row older than 4 minutes can be taken over.';

alter table public.program_builds enable row level security;

-- No policies. Signed-in users have no grant, so the Data API returns
-- nothing. The edge function calls the security definer functions below
-- with the service role. service_role bypasses row security.

revoke all on table public.program_builds from public, anon, authenticated;
revoke select, insert, update, delete, truncate, references, trigger on table public.program_builds from public, anon, authenticated;
revoke maintain on table public.program_builds from public, anon, authenticated;

grant all on table public.program_builds to service_role;

create or replace function public.claim_program_build(p_client uuid, p_kind text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_token uuid;
  v_started timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Not allowed.';
  end if;
  if p_client is null then
    raise exception 'client is required.';
  end if;
  if p_kind is distinct from 'training' and p_kind is distinct from 'nutrition' then
    raise exception 'kind is required.';
  end if;

  -- Held only for this claim, not for the build. Two claims for the
  -- same client cannot both pass the fresh-row check.
  perform pg_advisory_xact_lock(hashtext('program_build'), hashtext(p_client::text));

  select started_at into v_started
    from public.program_builds
   where client_id = p_client
   for update;

  if found and v_started > now() - interval '4 minutes' then
    return null;
  end if;

  v_token := gen_random_uuid();
  insert into public.program_builds (client_id, kind, started_at, token)
  values (p_client, p_kind, now(), v_token)
  on conflict (client_id) do update
    set kind = excluded.kind,
        started_at = excluded.started_at,
        token = excluded.token;
  return v_token;
end;
$$;

create or replace function public.release_program_build(p_client uuid, p_token uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Not allowed.';
  end if;
  -- A newer claim has a different token. This delete leaves that row.
  delete from public.program_builds
   where client_id = p_client
     and token = p_token;
end;
$$;

-- Replaces the in-progress draft list and leaves every other key on the
-- record as it is at save time. Returns true only when the new draft's
-- id is on the row after the write.
create or replace function public.save_program_draft(p_client uuid, p_kind text, p_entry jsonb)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  row_data jsonb;
  programs jsonb;
  kept jsonb;
  next_programs jsonb;
  v_key text;
  inserted boolean := false;
  present boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Not allowed.';
  end if;
  if p_client is null then
    raise exception 'client is required.';
  end if;
  if p_kind is distinct from 'training' and p_kind is distinct from 'nutrition' then
    raise exception 'kind is required.';
  end if;
  if p_entry is null or jsonb_typeof(p_entry) <> 'object' or coalesce(p_entry->>'id', '') = '' then
    raise exception 'Draft is missing an id.';
  end if;

  v_key := case p_kind when 'nutrition' then 'savedNutritionPrograms' else 'savedPrograms' end;

  perform pg_advisory_xact_lock(hashtext('program_save'), hashtext(p_client::text));

  select data into row_data
    from public.client_records
   where profile_id = p_client
   for update;

  if not FOUND then
    begin
      insert into public.client_records (profile_id, data)
      values (p_client, jsonb_build_object(v_key, jsonb_build_array(p_entry)));
      inserted := true;
    exception
      when unique_violation then
        select data into row_data
          from public.client_records
         where profile_id = p_client
         for update;
        if not FOUND then
          return false;
        end if;
    end;
  end if;

  if not inserted then
    if row_data is null then
      row_data := '{}'::jsonb;
    end if;
    programs := row_data -> v_key;
    if jsonb_typeof(programs) <> 'array' then
      programs := '[]'::jsonb;
    end if;

    select coalesce(jsonb_agg(elem order by ord), '[]'::jsonb)
      into kept
      from jsonb_array_elements(programs) with ordinality as t(elem, ord)
     where not (
       (
         p_kind = 'training'
         and coalesce(elem->>'source', '') = 'ai'
         and coalesce(elem->>'status', '') = 'draft'
       )
       or (
         p_kind = 'nutrition'
         and coalesce(elem->>'type', '') = 'nutrition'
         and coalesce(elem->>'source', '') = 'ai'
         and coalesce(elem->>'status', '') = 'draft'
       )
     );

    next_programs := coalesce(kept, '[]'::jsonb) || jsonb_build_array(p_entry);

    update public.client_records
       set data = jsonb_set(row_data, array[v_key], next_programs, true)
     where profile_id = p_client;
  end if;

  select exists (
    select 1
      from public.client_records cr
      cross join lateral jsonb_array_elements(
        case
          when jsonb_typeof(cr.data -> v_key) = 'array' then cr.data -> v_key
          else '[]'::jsonb
        end
      ) elem
     where cr.profile_id = p_client
       and elem->>'id' = p_entry->>'id'
  ) into present;

  return coalesce(present, false);
end;
$$;

revoke all on function public.claim_program_build(uuid, text) from public, anon, authenticated;
revoke all on function public.release_program_build(uuid, uuid) from public, anon, authenticated;
revoke all on function public.save_program_draft(uuid, text, jsonb) from public, anon, authenticated;

grant execute on function public.claim_program_build(uuid, text) to service_role;
grant execute on function public.release_program_build(uuid, uuid) to service_role;
grant execute on function public.save_program_draft(uuid, text, jsonb) to service_role;

notify pgrst, 'reload schema';
