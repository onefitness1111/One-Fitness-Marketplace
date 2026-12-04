-- Lock public.squads. Squad chat lives in the chat jsonb column.
--
-- Checked read-only on the live database on 4 Dec 2026. The table was
-- created outside these migrations. RLS is already on. The row rules
-- squads_select_authenticated, squads_update_authenticated, and
-- squads_insert_authenticated let any signed-in person read, change, or
-- insert any squad. squads_delete_staff_only lets a coach or the owner
-- delete. authenticated and anon also hold TRUNCATE, TRIGGER, and
-- REFERENCES.
--
-- Live column types, which this file follows:
--   id          text     (the app's microsecond stamp, not a uuid)
--   lead_id     uuid
--   member_ids  jsonb    (a json array of id strings, not uuid[])
--   chat        jsonb    (a json array of message objects, newest first)
--
-- Because member_ids is jsonb, "auth.uid() = any (member_ids)" is not
-- valid. Membership is lead_id = auth.uid(), or the caller's id text is
-- one of the strings in that json array.
--
-- Who can do what after this file:
--   SELECT  a member (the lead, or an id in member_ids), or the owner.
--           A coach gets no row. public.is_owner() is the same owner
--           check the private-column lock uses. The owner is the admin.
--   UPDATE  a member, or the owner. Invites, activity, and member_meta
--           stay on this policy. Both USING and WITH CHECK are set, so
--           a member cannot hand the row to someone else and keep writing.
--   INSERT  the owner, or a client creating a squad they lead.
--   DELETE  unchanged. squads_delete_staff_only stays as it is.
--
-- Chat sends no longer rewrite the whole row. append_squad_chat_message
-- checks the caller is a member, forces from to the caller's id, and
-- prepends that one message. service_role is not changed. delete-account
-- and delete-client-account use the service key, which bypasses row
-- rules, so they keep reading and updating squads.
--
-- Do not apply this file to the live database until the owner says so.
-- Take a backup first. The app build that calls append_squad_chat_message
-- should be the one people are running, so a chat send does not depend
-- on rewriting the row.

do $squads_shape$
begin
  if to_regclass('public.squads') is null then
    raise exception 'public.squads does not exist. It was created outside these migrations.';
  end if;
  if (
    select c.data_type
    from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = 'squads'
      and c.column_name = 'id'
  ) is distinct from 'text' then
    raise exception 'public.squads.id is not text.';
  end if;
  if (
    select c.udt_name
    from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = 'squads'
      and c.column_name = 'lead_id'
  ) is distinct from 'uuid' then
    raise exception 'public.squads.lead_id is not uuid.';
  end if;
  if (
    select c.udt_name
    from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = 'squads'
      and c.column_name = 'member_ids'
  ) is distinct from 'jsonb' then
    raise exception 'public.squads.member_ids is not jsonb.';
  end if;
  if (
    select c.udt_name
    from information_schema.columns c
    where c.table_schema = 'public'
      and c.table_name = 'squads'
      and c.column_name = 'chat'
  ) is distinct from 'jsonb' then
    raise exception 'public.squads.chat is not jsonb.';
  end if;
end
$squads_shape$;

alter table public.squads enable row level security;

-- lead_id is uuid. member_ids is a jsonb array of strings. A missing or
-- non-array member_ids matches nobody. auth.uid() is read once per call.
create or replace function public.caller_is_squad_member(p_lead_id uuid, p_member_ids jsonb)
returns boolean
language sql
stable
security invoker
set search_path = public
as $$
  select (select auth.uid()) is not null
    and (
      p_lead_id = (select auth.uid())
      or exists (
        select 1
        from jsonb_array_elements_text(
          case
            when jsonb_typeof(p_member_ids) = 'array' then p_member_ids
            else '[]'::jsonb
          end
        ) as member(id)
        where member.id = (select auth.uid())::text
      )
    );
$$;

revoke all on function public.caller_is_squad_member(uuid, jsonb) from public, anon;
grant execute on function public.caller_is_squad_member(uuid, jsonb) to authenticated, service_role;

-- One message, at the front of chat. from is always the caller's id,
-- never the value in the payload. A non-member and a missing squad get
-- the same error. The row is locked so two sends cannot drop each other.
create or replace function public.append_squad_chat_message(p_squad_id text, p_message jsonb)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := (select auth.uid());
  v_lead uuid;
  v_members jsonb;
  v_chat jsonb;
  v_msg jsonb;
begin
  if v_uid is null
     or p_squad_id is null
     or p_message is null
     or jsonb_typeof(p_message) is distinct from 'object' then
    raise exception 'Not allowed.';
  end if;

  select s.lead_id, s.member_ids, s.chat
    into v_lead, v_members, v_chat
  from public.squads s
  where s.id = p_squad_id
  for update;

  if not found or not public.caller_is_squad_member(v_lead, v_members) then
    raise exception 'Not allowed.';
  end if;

  if jsonb_typeof(v_chat) is distinct from 'array' then
    v_chat := '[]'::jsonb;
  end if;

  v_msg := p_message || jsonb_build_object('from', v_uid::text);

  update public.squads
  set chat = jsonb_build_array(v_msg) || v_chat
  where id = p_squad_id;
end;
$$;

revoke all on function public.append_squad_chat_message(text, jsonb) from public, anon;
grant execute on function public.append_squad_chat_message(text, jsonb) to authenticated, service_role;

-- The wide signed-in rules. Dropped by name so a second run is safe.
drop policy if exists squads_select_authenticated on public.squads;
drop policy if exists squads_update_authenticated on public.squads;
drop policy if exists squads_insert_authenticated on public.squads;

drop policy if exists squads_select_member_or_owner on public.squads;
create policy squads_select_member_or_owner
  on public.squads
  for select
  to authenticated
  using (
    (select public.is_owner())
    or public.caller_is_squad_member(lead_id, member_ids)
  );

drop policy if exists squads_update_member_or_owner on public.squads;
create policy squads_update_member_or_owner
  on public.squads
  for update
  to authenticated
  using (
    (select public.is_owner())
    or public.caller_is_squad_member(lead_id, member_ids)
  )
  with check (
    (select public.is_owner())
    or public.caller_is_squad_member(lead_id, member_ids)
  );

drop policy if exists squads_insert_lead_or_owner on public.squads;
create policy squads_insert_lead_or_owner
  on public.squads
  for insert
  to authenticated
  with check (
    (select public.is_owner())
    or (
      (select public.current_user_role()) = 'client'
      and lead_id = (select auth.uid())
    )
  );

-- squads_delete_staff_only is not dropped and not recreated.
-- Postgres also applies the SELECT rule when deleting. A coach can no
-- longer see a squad, so a coach delete matches no row. The owner can
-- still see a squad and can still delete it.
do $delete_still_there$
begin
  if not exists (
    select 1
    from pg_policy pol
    join pg_class c on c.oid = pol.polrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'squads'
      and pol.polname = 'squads_delete_staff_only'
      and pol.polcmd = 'd'
  ) then
    raise exception 'squads_delete_staff_only is missing. Delete was meant to stay as it is.';
  end if;
end
$delete_still_there$;

revoke truncate, trigger, references on table public.squads from authenticated, anon;

notify pgrst, 'reload schema';

-- Rollback. Do not run this with the statements above. Paste only this
-- block, with the leading "-- " removed from each line, to put the wide
-- signed-in rules back. That restores the hole this file closes.
--
-- drop policy if exists squads_select_member_or_owner on public.squads;
-- drop policy if exists squads_update_member_or_owner on public.squads;
-- drop policy if exists squads_insert_lead_or_owner on public.squads;
-- create policy squads_select_authenticated on public.squads
--   for select
--   using ((select auth.role()) = 'authenticated');
-- create policy squads_update_authenticated on public.squads
--   for update
--   using ((select auth.role()) = 'authenticated')
--   with check ((select auth.role()) = 'authenticated');
-- create policy squads_insert_authenticated on public.squads
--   for insert
--   with check ((select auth.role()) = 'authenticated');
-- grant truncate, trigger, references on table public.squads to authenticated, anon;
-- drop function if exists public.append_squad_chat_message(text, jsonb);
-- drop function if exists public.caller_is_squad_member(uuid, jsonb);
-- notify pgrst, 'reload schema';
