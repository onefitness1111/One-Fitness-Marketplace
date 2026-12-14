-- Gym membership notes to EnrichFit. File only.
--
-- Do not apply this to the live database until the owner says so.
-- Take a backup first. Running it again changes nothing that is already
-- in place: creating a table that exists, revoking a privilege that is
-- already gone, and granting one that is already held are no-ops.
--
-- ONE Fitness pays the gym $40 a month for each signed-up client. When
-- the owner freezes a membership, or ends a freeze before its end date,
-- the app can email the gym. This file only stores the two addresses and
-- a log of emails that were actually sent. It does not send mail, does
-- not backfill existing freezes, and does not change freeze billing or
-- Stripe.
--
-- It does not change coach assignment. It does not grant SELECT on
-- public.profiles, including the contact columns. The log stores a
-- client id and dates. It does not store a phone, an email address, a
-- payment, or a health detail.
--
-- Default privileges on schema public grant anon and authenticated every
-- privilege on a new table. On this Postgres 17 database that includes
-- MAINTAIN, plus SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES,
-- and TRIGGER. Those extras are revoked by name below. The owner can
-- read both tables and can update the address row. Notices are inserted
-- only by the edge function (service_role). Coaches and clients get no
-- row: row security is on and the policies require the owner role.

create table if not exists public.gym_membership_mail (
  id text primary key,
  gym_email text not null default '',
  cc_email text not null default '',
  constraint gym_membership_mail_id_check check (id = 'enrichfit'),
  constraint gym_membership_mail_gym_len check (char_length(gym_email) <= 200),
  constraint gym_membership_mail_cc_len check (char_length(cc_email) <= 200),
  constraint gym_membership_mail_gym_shape check (
    gym_email = ''
    or gym_email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  ),
  constraint gym_membership_mail_cc_shape check (
    cc_email = ''
    or cc_email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  )
);

comment on table public.gym_membership_mail is
  'Owner-only addresses for the gym membership note. Empty means not set. No client data is stored here.';

insert into public.gym_membership_mail (id, gym_email, cc_email)
values ('enrichfit', '', '')
on conflict (id) do nothing;

create table if not exists public.gym_membership_notices (
  id uuid primary key default gen_random_uuid(),
  client_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null,
  start_on date not null,
  end_on date not null,
  resume_on date,
  sent_at timestamptz not null default now(),
  constraint gym_membership_notices_kind check (kind in ('freeze', 'resume')),
  constraint gym_membership_notices_dates check (
    start_on <= end_on
    and (
      (kind = 'freeze' and resume_on is null)
      or (kind = 'resume' and resume_on is not null and resume_on < end_on)
    )
  )
);

comment on table public.gym_membership_notices is
  'A gym membership email the owner sent. Client id, kind (freeze or resume), dates, and sent_at. No phone, email, payment, or health detail.';

create index if not exists gym_membership_notices_client_sent_idx
  on public.gym_membership_notices (client_id, sent_at desc);

alter table public.gym_membership_mail enable row level security;
alter table public.gym_membership_notices enable row level security;

revoke all on table public.gym_membership_mail from public, anon, authenticated;
revoke select, insert, update, delete, truncate, references, trigger
  on table public.gym_membership_mail from public, anon, authenticated;
revoke maintain on table public.gym_membership_mail from public, anon, authenticated;

revoke all on table public.gym_membership_notices from public, anon, authenticated;
revoke select, insert, update, delete, truncate, references, trigger
  on table public.gym_membership_notices from public, anon, authenticated;
revoke maintain on table public.gym_membership_notices from public, anon, authenticated;

grant select, update on table public.gym_membership_mail to authenticated;
grant select on table public.gym_membership_notices to authenticated;
grant all on table public.gym_membership_mail to service_role;
grant all on table public.gym_membership_notices to service_role;

drop policy if exists gym_membership_mail_owner_select on public.gym_membership_mail;
create policy gym_membership_mail_owner_select
  on public.gym_membership_mail
  for select
  to authenticated
  using ((select public.current_user_role()) = 'owner');

drop policy if exists gym_membership_mail_owner_update on public.gym_membership_mail;
create policy gym_membership_mail_owner_update
  on public.gym_membership_mail
  for update
  to authenticated
  using ((select public.current_user_role()) = 'owner')
  with check (
    (select public.current_user_role()) = 'owner'
    and id = 'enrichfit'
  );

drop policy if exists gym_membership_notices_owner_select on public.gym_membership_notices;
create policy gym_membership_notices_owner_select
  on public.gym_membership_notices
  for select
  to authenticated
  using ((select public.current_user_role()) = 'owner');

notify pgrst, 'reload schema';
