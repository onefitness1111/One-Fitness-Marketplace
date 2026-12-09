-- Hearts on a squad chat message.
--
-- Not applied by the change that added this file. Apply it before the
-- hearts in squad chat can save, load, or show up live. Take a backup
-- first.
--
-- Squad chat messages live in squads.chat (jsonb). They are not rows in
-- public.messages, so public.message_reactions cannot hold them: that
-- table's message_id is a uuid foreign key to messages. This table is
-- the same idea (a heart, not a message, and not a text) for a squad.
--
-- Who can read and write a row matches who can read that squad:
-- a member (the lead, or an id in member_ids) or the owner. A coach who
-- is not a member gets no row, same as squads_select_member_or_owner.
--
-- The phone does not choose the name on the heart. A before-insert
-- trigger writes public_label: a member's first name, a coach title, or
-- "ONE Fitness". Emails, phone numbers, and legal names are not written.
--
-- squad_chat_like_seen is one cursor per person per squad. The author of
-- a liked message uses it to replay hearts they were not in the chat to
-- see. A person can read and write only their own cursor, and only for
-- a squad they can already open.

do $squad_likes_shape$
begin
  if to_regclass('public.squads') is null then
    raise exception 'public.squads does not exist. It was created outside these migrations.';
  end if;
  if to_regclass('public.profiles') is null then
    raise exception 'public.profiles does not exist.';
  end if;
end
$squad_likes_shape$;

create table if not exists public.squad_chat_likes (
  id uuid primary key default gen_random_uuid(),
  squad_id text not null,
  message_id text not null,
  user_id uuid not null references public.profiles (id) on delete cascade,
  public_label text not null,
  created_at timestamptz not null default now(),
  constraint squad_chat_likes_squad_len check (char_length(squad_id) between 1 and 80),
  constraint squad_chat_likes_message_len check (char_length(message_id) between 1 and 80),
  constraint squad_chat_likes_label_len check (char_length(public_label) between 1 and 48),
  constraint squad_chat_likes_once unique (squad_id, message_id, user_id)
);

comment on table public.squad_chat_likes is
  'A heart on a squad chat message. Not an SMS and not a new message. public_label is a first name, a coach title, or ONE Fitness.';

create index if not exists squad_chat_likes_squad_message_idx
  on public.squad_chat_likes (squad_id, message_id);

create index if not exists squad_chat_likes_user_idx
  on public.squad_chat_likes (user_id);

create index if not exists squad_chat_likes_squad_created_idx
  on public.squad_chat_likes (squad_id, created_at);

-- Cascade when the squad id is a key. The squad table was created
-- outside these files; skip the foreign key when id is not unique so
-- this file can still add the hearts table.
do $squad_likes_fk$
begin
  if exists (
    select 1
    from pg_index i
    join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
    where i.indrelid = 'public.squads'::regclass
      and i.indisunique
      and i.indnkeyatts = 1
      and a.attname = 'id'
  ) and not exists (
    select 1
    from pg_constraint
    where conname = 'squad_chat_likes_squad_id_fkey'
  ) then
    alter table public.squad_chat_likes
      add constraint squad_chat_likes_squad_id_fkey
      foreign key (squad_id) references public.squads (id) on delete cascade;
  end if;
end
$squad_likes_fk$;

create table if not exists public.squad_chat_like_seen (
  user_id uuid not null references public.profiles (id) on delete cascade,
  squad_id text not null,
  last_seen_at timestamptz not null default now(),
  primary key (user_id, squad_id),
  constraint squad_chat_like_seen_squad_len check (char_length(squad_id) between 1 and 80)
);

comment on table public.squad_chat_like_seen is
  'When this person last had this squad chat open, for replaying hearts they missed. Their own row only.';

do $squad_seen_fk$
begin
  if exists (
    select 1
    from pg_index i
    join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
    where i.indrelid = 'public.squads'::regclass
      and i.indisunique
      and i.indnkeyatts = 1
      and a.attname = 'id'
  ) and not exists (
    select 1
    from pg_constraint
    where conname = 'squad_chat_like_seen_squad_id_fkey'
  ) then
    alter table public.squad_chat_like_seen
      add constraint squad_chat_like_seen_squad_id_fkey
      foreign key (squad_id) references public.squads (id) on delete cascade;
  end if;
end
$squad_seen_fk$;

-- The name on the heart. Runs as the owner so it can read the legal
-- name column (revoked from authenticated) and keep only a first name
-- or a coach title. The caller still has to be that user, and has to
-- be allowed into the squad.
create or replace function public.squad_chat_like_before_write()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role text;
  v_name text;
  v_lead uuid;
  v_members jsonb;
  v_chat jsonb;
  v_label text;
begin
  if v_uid is null or new.user_id is distinct from v_uid then
    raise exception 'Not allowed.';
  end if;

  select s.lead_id, s.member_ids, s.chat
    into v_lead, v_members, v_chat
  from public.squads s
  where s.id = new.squad_id;

  if not found then
    raise exception 'Not allowed.';
  end if;

  if not (
    (select public.is_owner())
    or public.caller_is_squad_member(v_lead, v_members)
  ) then
    raise exception 'Not allowed.';
  end if;

  if not exists (
    select 1
    from jsonb_array_elements(
      case
        when jsonb_typeof(v_chat) = 'array' then v_chat
        else '[]'::jsonb
      end
    ) as msg
    where msg->>'id' = new.message_id
  ) then
    raise exception 'Not allowed.';
  end if;

  select p.role, p.name into v_role, v_name
  from public.profiles p
  where p.id = v_uid
    and p.deleted_at is null;

  if v_role is null then
    raise exception 'Not allowed.';
  end if;

  if v_role = 'owner' then
    v_label := 'ONE Fitness';
  elsif v_role = 'coach' then
    v_label := coalesce(public.coach_public_name(v_uid), 'your coach');
  else
    v_label := nullif(split_part(btrim(coalesce(v_name, '')), ' ', 1), '');
    if v_label is null or position('@' in v_label) > 0 then
      v_label := 'Member';
    end if;
  end if;

  if char_length(v_label) > 48 then
    v_label := left(v_label, 48);
  end if;

  new.public_label := v_label;
  new.created_at := now();
  return new;
end;
$$;

revoke all on function public.squad_chat_like_before_write() from public, anon;
grant execute on function public.squad_chat_like_before_write() to authenticated, service_role;

drop trigger if exists squad_chat_like_before_write on public.squad_chat_likes;
create trigger squad_chat_like_before_write
  before insert on public.squad_chat_likes
  for each row execute function public.squad_chat_like_before_write();

alter table public.squad_chat_likes enable row level security;
alter table public.squad_chat_like_seen enable row level security;

revoke all on table public.squad_chat_likes from public, anon;
revoke all on table public.squad_chat_like_seen from public, anon;

grant select, insert, delete on table public.squad_chat_likes to authenticated;
grant all on table public.squad_chat_likes to service_role;

grant select, insert, update on table public.squad_chat_like_seen to authenticated;
grant all on table public.squad_chat_like_seen to service_role;

-- Same people who can select the squad. The lookup uses the squad row
-- the caller is already allowed to see.
drop policy if exists squad_chat_likes_select on public.squad_chat_likes;
create policy squad_chat_likes_select
  on public.squad_chat_likes
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.squads s
      where s.id = squad_chat_likes.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
    )
  );

drop policy if exists squad_chat_likes_insert on public.squad_chat_likes;
create policy squad_chat_likes_insert
  on public.squad_chat_likes
  for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.squads s
      where s.id = squad_chat_likes.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
        and exists (
          select 1
          from jsonb_array_elements(
            case
              when jsonb_typeof(s.chat) = 'array' then s.chat
              else '[]'::jsonb
            end
          ) as msg
          where msg->>'id' = squad_chat_likes.message_id
        )
    )
  );

drop policy if exists squad_chat_likes_delete on public.squad_chat_likes;
create policy squad_chat_likes_delete
  on public.squad_chat_likes
  for delete
  to authenticated
  using (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.squads s
      where s.id = squad_chat_likes.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
    )
  );

drop policy if exists squad_chat_like_seen_select on public.squad_chat_like_seen;
create policy squad_chat_like_seen_select
  on public.squad_chat_like_seen
  for select
  to authenticated
  using (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.squads s
      where s.id = squad_chat_like_seen.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
    )
  );

drop policy if exists squad_chat_like_seen_insert on public.squad_chat_like_seen;
create policy squad_chat_like_seen_insert
  on public.squad_chat_like_seen
  for insert
  to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.squads s
      where s.id = squad_chat_like_seen.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
    )
  );

drop policy if exists squad_chat_like_seen_update on public.squad_chat_like_seen;
create policy squad_chat_like_seen_update
  on public.squad_chat_like_seen
  for update
  to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.squads s
      where s.id = squad_chat_like_seen.squad_id
        and (
          (select public.is_owner())
          or public.caller_is_squad_member(s.lead_id, s.member_ids)
        )
    )
  );

-- Full identity so an update carries the row. A delete under row
-- security still sends only the primary key; the app drops the heart
-- by that id.
alter table public.squad_chat_likes replica identity full;

do $squad_likes_pub$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1
       from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'squad_chat_likes'
     ) then
    alter publication supabase_realtime add table public.squad_chat_likes;
  end if;
end
$squad_likes_pub$;

notify pgrst, 'reload schema';
