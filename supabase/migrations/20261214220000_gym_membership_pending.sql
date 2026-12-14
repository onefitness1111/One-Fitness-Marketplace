-- Pending EnrichFit notes, and a wider send log.
--
-- Do not apply this to the live database until the owner says so.
-- Take a backup first. Apply 20261214203000_gym_membership_notices.sql
-- first. Running this file again changes nothing that is already in place.
--
-- A membership cancel, or a deleted client account, leaves a pending note
-- the owner reviews before anything is sent. Skip removes that pending
-- row. A cancel that is undone before it is sent removes it too.
-- A package running out of sessions, or a package reaching its end, does
-- not write a row: this trigger only watches a membership plan's cancel
-- date and whether that membership plan is still the client's plan.
--
-- The client's name is copied onto the pending row when it is created, so
-- a deleted account still has a name to put in the email. The row does not
-- store a phone, an email address, a payment, or a health detail.
--
-- It does not grant SELECT on public.profiles. Default privileges on a new
-- table and on a new function are revoked below, including MAINTAIN.

alter table public.gym_membership_notices
  drop constraint if exists gym_membership_notices_client_id_fkey;

alter table public.gym_membership_notices
  alter column client_id drop not null;

alter table public.gym_membership_notices
  add column if not exists client_name text;

alter table public.gym_membership_notices
  drop constraint if exists gym_membership_notices_name_len;

alter table public.gym_membership_notices
  add constraint gym_membership_notices_name_len
  check (client_name is null or char_length(client_name) between 1 and 120);

alter table public.gym_membership_notices
  drop constraint if exists gym_membership_notices_kind;

alter table public.gym_membership_notices
  add constraint gym_membership_notices_kind
  check (kind in ('freeze', 'resume', 'pause', 'cancel'));

alter table public.gym_membership_notices
  drop constraint if exists gym_membership_notices_dates;

alter table public.gym_membership_notices
  add constraint gym_membership_notices_dates
  check (
    start_on <= end_on
    and (
      (kind = 'freeze' and resume_on is null)
      or (kind = 'pause' and resume_on is null)
      or (kind = 'resume' and resume_on is not null and resume_on <= end_on)
      or (kind = 'cancel' and resume_on is null and start_on = end_on)
    )
  );

comment on table public.gym_membership_notices is
  'A gym membership email the owner sent. Kind is freeze, resume, pause, or cancel. No phone, email, payment, or health detail.';

-- One Freeze template and one Cancellation template for the whole gym.
-- Placeholders: {{client_name}}, {{freeze_start}}, {{freeze_end}},
-- {{cancellation_date}}. Not stored per client.
alter table public.gym_membership_mail
  add column if not exists freeze_subject text,
  add column if not exists freeze_body text,
  add column if not exists cancel_subject text,
  add column if not exists cancel_body text;

alter table public.gym_membership_mail
  drop constraint if exists gym_membership_mail_template_len;

alter table public.gym_membership_mail
  add constraint gym_membership_mail_template_len check (
    (freeze_subject is null or char_length(freeze_subject) <= 200)
    and (cancel_subject is null or char_length(cancel_subject) <= 200)
    and (freeze_body is null or char_length(freeze_body) <= 4000)
    and (cancel_body is null or char_length(cancel_body) <= 4000)
  );

update public.gym_membership_mail
set
  freeze_subject = 'Membership freeze: {{client_name}}',
  freeze_body = E'Hello,\n\nPlease pause the $40 a month gym membership for {{client_name}}.\n\nThe freeze starts {{freeze_start}}. Please resume it on {{freeze_end}}.\n\nThank you,\n\nCoach Chris\nOne body, One life\n@onefitness.workout\nonefitnessworkout.com',
  cancel_subject = 'Membership canceled: {{client_name}}',
  cancel_body = E'Hello,\n\nPlease cancel the $40 a month gym membership for {{client_name}} as of {{cancellation_date}}.\n\nThank you,\n\nCoach Chris\nOne body, One life\n@onefitness.workout\nonefitnessworkout.com'
where id = 'enrichfit'
  and freeze_subject is null;

create table if not exists public.gym_membership_pending (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  client_name text not null,
  kind text not null,
  ends_on date not null,
  created_at timestamptz not null default now(),
  constraint gym_membership_pending_kind check (kind = 'cancel'),
  constraint gym_membership_pending_name_len check (char_length(client_name) between 1 and 120),
  constraint gym_membership_pending_name_shape check (position('@' in client_name) = 0)
);

comment on table public.gym_membership_pending is
  'A cancel note waiting for the owner to send or skip. The name is a snapshot. No phone, email, payment, or health detail.';

create index if not exists gym_membership_pending_created_idx
  on public.gym_membership_pending (created_at desc);

alter table public.gym_membership_pending enable row level security;

revoke all on table public.gym_membership_pending from public, anon, authenticated;
revoke select, insert, update, delete, truncate, references, trigger
  on table public.gym_membership_pending from public, anon, authenticated;
revoke maintain on table public.gym_membership_pending from public, anon, authenticated;

grant select, delete on table public.gym_membership_pending to authenticated;
grant all on table public.gym_membership_pending to service_role;

drop policy if exists gym_membership_pending_owner_select on public.gym_membership_pending;
create policy gym_membership_pending_owner_select
  on public.gym_membership_pending
  for select
  to authenticated
  using ((select public.current_user_role()) = 'owner');

drop policy if exists gym_membership_pending_owner_delete on public.gym_membership_pending;
create policy gym_membership_pending_owner_delete
  on public.gym_membership_pending
  for delete
  to authenticated
  using ((select public.current_user_role()) = 'owner');

create or replace function public.gym_notice_clean_name(raw text)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  clean text;
begin
  clean := btrim(regexp_replace(coalesce(raw, ''), '\s+', ' ', 'g'));
  if clean = '' or position('@' in clean) > 0 then
    return 'this client';
  end if;
  if char_length(clean) > 120 then
    return left(clean, 120);
  end if;
  return clean;
end;
$$;

create or replace function public.gym_notice_plan_is_membership(p_plan text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.membership_plans m
    where m.id = p_plan
      and coalesce(m.data->>'kind', '') = 'membership'
  );
$$;

create or replace function public.gym_notice_queue_cancel(p_client uuid, p_name text, p_ends date)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_client is null or p_ends is null then
    return;
  end if;
  delete from public.gym_membership_pending
   where client_id = p_client
     and kind = 'cancel';
  insert into public.gym_membership_pending (client_id, client_name, kind, ends_on)
  values (p_client, public.gym_notice_clean_name(p_name), 'cancel', p_ends);
end;
$$;

create or replace function public.gym_membership_cancel_notice()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  today date := (timezone('America/Los_Angeles', now()))::date;
  old_end date;
  new_end date;
  person text;
  was_membership boolean;
  is_membership boolean;
begin
  old_end := nullif(left(btrim(coalesce(old.membership_cancels_at::text, '')), 10), '')::date;
  new_end := nullif(left(btrim(coalesce(new.membership_cancels_at::text, '')), 10), '')::date;
  was_membership := public.gym_notice_plan_is_membership(old.membership_plan_id);
  is_membership := public.gym_notice_plan_is_membership(new.membership_plan_id);
  select p.name into person from public.profiles p where p.id = new.profile_id;

  if was_membership and is_membership and old_end is not null and new_end is null
     and new.membership_plan_id is not distinct from old.membership_plan_id then
    delete from public.gym_membership_pending
     where client_id = new.profile_id
       and kind = 'cancel';
    return new;
  end if;

  if is_membership and new_end is not null and old_end is distinct from new_end then
    perform public.gym_notice_queue_cancel(new.profile_id, person, new_end);
    return new;
  end if;

  if was_membership and not is_membership then
    if not exists (
      select 1 from public.gym_membership_pending q
      where q.client_id = new.profile_id and q.kind = 'cancel'
    ) then
      perform public.gym_notice_queue_cancel(new.profile_id, person, today);
    end if;
  end if;

  return new;
exception when others then
  return new;
end;
$$;

drop trigger if exists gym_membership_cancel_notice on public.clients;
create trigger gym_membership_cancel_notice
  after update of membership_cancels_at, membership_plan_id
  on public.clients
  for each row
  execute function public.gym_membership_cancel_notice();

create or replace function public.gym_membership_delete_notice()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  today date := (timezone('America/Los_Angeles', now()))::date;
begin
  if old.role = 'client' then
    perform public.gym_notice_queue_cancel(old.id, old.name, today);
  end if;
  return old;
exception when others then
  return old;
end;
$$;

drop trigger if exists gym_membership_delete_notice on public.profiles;
create trigger gym_membership_delete_notice
  before delete on public.profiles
  for each row
  execute function public.gym_membership_delete_notice();

revoke all on function public.gym_notice_clean_name(text) from public, anon, authenticated;
revoke all on function public.gym_notice_plan_is_membership(text) from public, anon, authenticated;
revoke all on function public.gym_notice_queue_cancel(uuid, text, date) from public, anon, authenticated;
revoke all on function public.gym_membership_cancel_notice() from public, anon, authenticated;
revoke all on function public.gym_membership_delete_notice() from public, anon, authenticated;

notify pgrst, 'reload schema';
