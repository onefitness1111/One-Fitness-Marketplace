-- Local check for 20261211120000_session_low_and_package_end.sql.
-- Never run against the live project.
--   createdb session_low_test
--   psql -d session_low_test -v ON_ERROR_STOP=1 -f supabase/tests/session_low_package_end_local.sql
\set ON_ERROR_STOP 1

create schema if not exists auth;
create or replace function auth.uid() returns uuid
language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

do $$ begin
  create role authenticated;
  create role anon;
  create role service_role;
exception when duplicate_object then null;
end $$;

create table public.profiles (
  id uuid primary key,
  role text,
  name text,
  email text,
  phone text,
  deleted_at timestamptz
);
create table public.membership_plans (id text primary key, data jsonb);
create table public.clients (
  profile_id uuid primary key references public.profiles(id),
  plans jsonb not null default '[]'::jsonb,
  membership_plan_id text,
  session_count_override integer,
  session_count_override_month text,
  membership_paused boolean not null default false,
  membership_paused_at date,
  membership_freeze_ends_at date,
  billing_anchor_day integer,
  stripe_subscription_id text,
  marketing_opt_out boolean
);
create table public.bookings (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  trainer_id uuid,
  date date,
  slot_min int,
  plan_id text,
  attendance_status text,
  cancelled_at timestamptz,
  is_physical_assessment boolean default false
);
create table public.client_notices (
  id uuid primary key default gen_random_uuid(),
  client_id uuid,
  kind text,
  plan_id text not null default '',
  enrollment_start date,
  title text,
  body text,
  forfeited boolean not null default false,
  dismissed_at timestamptz,
  created_at timestamptz not null default now()
);
create table public.package_renewal_charges (
  idempotency_key text primary key,
  client_id uuid,
  plan_id text,
  enrollment_start date,
  status text,
  confirmed_at timestamptz
);

create or replace function public.current_user_role() returns text
language sql stable as $$ select coalesce(current_setting('test.role', true), 'service_role') $$;

create or replace function public.is_owner() returns boolean
language sql stable as $$ select public.current_user_role() = 'owner' $$;

create or replace function public.client_plan_hold(
  p_client uuid, p_plan text, out held integer, out held_from date, out held_until date
) language plpgsql stable as $$
begin
  held := null;
  held_from := null;
  held_until := null;
end $$;

\ir ../migrations/20261211120000_session_low_and_package_end.sql
\ir ../migrations/20261211120000_session_low_and_package_end.sql

insert into public.profiles (id, role, name) values
  ('00000000-0000-0000-0000-0000000000c1', 'client', 'Tina Alvarez'),
  ('00000000-0000-0000-0000-0000000000c2', 'client', 'Mia Chen'),
  ('00000000-0000-0000-0000-0000000000c3', 'client', 'Owen Blake'),
  ('00000000-0000-0000-0000-0000000000c4', 'client', 'Lena Frost'),
  ('00000000-0000-0000-0000-0000000000aa', 'coach', 'Coach Chris'),
  ('00000000-0000-0000-0000-0000000000ab', 'coach', 'Coach Jordan'),
  ('00000000-0000-0000-0000-0000000000ee', 'owner', 'Alex Owner');

insert into public.membership_plans (id, data) values
  ('pkg', '{"kind":"package","name":"20 One-on-One","maxSessions":20}'),
  ('mem', '{"kind":"membership","name":"8 Sessions","maxSessions":8}');

insert into public.clients (profile_id, membership_plan_id, plans, stripe_subscription_id, billing_anchor_day) values
  ('00000000-0000-0000-0000-0000000000c1', 'pkg',
    '[{"planId":"pkg","status":"active","startDate":"2026-01-01","maxSessionsOverride":2}]',
    'sub_pkg_should_stay', 15),
  ('00000000-0000-0000-0000-0000000000c2', 'mem',
    '[{"planId":"mem","status":"active","startDate":"2026-03-20","subscriptionId":"sub_mem_should_stay"}]',
    'sub_mem_should_stay', 15),
  ('00000000-0000-0000-0000-0000000000c3', 'pkg',
    '[{"planId":"pkg","status":"active","startDate":"2026-02-01","bankPaymentStatus":"processing","maxSessionsOverride":0}]',
    null, null),
  ('00000000-0000-0000-0000-0000000000c4', 'mem',
    '[{"planId":"mem","status":"active","startDate":"2026-04-01","heldSessions":3,"heldFrom":"2026-12-01","heldUntil":"2027-01-15","maxSessionsOverride":0}]',
    'sub_freeze_stays', null);

update public.clients set membership_paused = true where profile_id = '00000000-0000-0000-0000-0000000000c4';

-- The inserts above did not fire the update trigger. Scan once.
select public.scan_session_alerts();

do $$
declare
  n int;
  ends timestamptz;
  label text;
  stripe text;
  status text;
  slot text;
  paused boolean;
  held text;
begin
  if public.membership_refill_label(15, null, date '2026-12-11') is distinct from 'December 15, 2026' then
    raise exception 'refill day before the anchor is this month';
  end if;
  if public.membership_refill_label(11, null, date '2026-12-11') is distinct from 'January 11, 2027' then
    raise exception 'refill day on the anchor is next month';
  end if;
  if public.membership_refill_label(null, null, date '2026-12-11') is distinct from 'January 1, 2027' then
    raise exception 'missing billing day refills on the 1st';
  end if;

  -- Package with 2 left: one alert, no end clock.
  select count(*) into n from public.session_alert_outbox
   where client_id = '00000000-0000-0000-0000-0000000000c1' and threshold = '2' and plan_kind = 'package';
  if n <> 1 then raise exception 'expected one 2-left alert, got %', n; end if;
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if n <> 0 then raise exception '2 left must not schedule an end'; end if;

  -- A future booking does not use a session.
  insert into public.bookings (client_id, trainer_id, date, slot_min, plan_id)
  values ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000aa', current_date + 14, 600, 'pkg');
  if public.sessions_remaining('00000000-0000-0000-0000-0000000000c1', 'pkg') <> 2 then
    raise exception 'booking must not drop remaining';
  end if;

  -- Check-in uses it. Two check-ins on an allowance of 2 lands at 0.
  update public.clients
     set plans = '[{"planId":"pkg","status":"active","startDate":"2026-01-01","maxSessionsOverride":2}]'
   where profile_id = '00000000-0000-0000-0000-0000000000c1';
  insert into public.bookings (client_id, trainer_id, date, slot_min, plan_id, attendance_status)
  values
    ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000aa', current_date - 3, 540, 'pkg', 'checked-in'),
    ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000ab', current_date - 1, 540, 'pkg', 'no-show');
  if public.sessions_remaining('00000000-0000-0000-0000-0000000000c1', 'pkg') <> 0 then
    raise exception 'check-in and no-show should use the package up';
  end if;

  select count(*) into n from public.session_alert_outbox
   where client_id = '00000000-0000-0000-0000-0000000000c1' and processed_at is null;
  if n <> 1 then raise exception 'only the current threshold stays queued, got %', n; end if;
  if (select threshold from public.session_alert_outbox
        where client_id = '00000000-0000-0000-0000-0000000000c1' and processed_at is null) <> '0' then
    raise exception 'the queued alert should be used up';
  end if;
  select count(*) into n from public.session_alert_outbox
   where client_id = '00000000-0000-0000-0000-0000000000c1' and threshold = '0';
  if n <> 1 then raise exception 'used-up alert must be deduped'; end if;

  select ends_at into ends from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if ends is null then raise exception 'used-up package should be scheduled'; end if;
  -- The future session is 14 days out, so the end is 48 hours after that, not 48 hours from now.
  if ends < now() + interval '10 days' then
    raise exception 'end should wait until 48 hours after the last future session';
  end if;

  -- Cancelling the future session pulls the end back to the 48-hour window.
  update public.bookings set attendance_status = 'early-cancel'
   where client_id = '00000000-0000-0000-0000-0000000000c1' and date = current_date + 14;
  select ends_at into ends from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null;
  if ends > now() + interval '49 hours' or ends < now() + interval '47 hours' then
    raise exception 'without a future session the package ends about 48 hours out';
  end if;

  -- Staff put sessions back. The end is cancelled.
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000ee', true);
  update public.clients
     set plans = '[{"planId":"pkg","status":"active","startDate":"2026-01-01","maxSessionsOverride":8}]'
   where profile_id = '00000000-0000-0000-0000-0000000000c1';
  if public.sessions_remaining('00000000-0000-0000-0000-0000000000c1', 'pkg') <> 6 then
    raise exception 'raising the count should restore remaining (8 minus 2 used)';
  end if;
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if n <> 0 then raise exception 'raising the count must cancel the end'; end if;

  select count(*) into n from public.plan_session_adjustments
   where client_id = '00000000-0000-0000-0000-0000000000c1' and plan_id = 'pkg';
  if n <> 1 then raise exception 'the staff edit should be logged once, got %', n; end if;
  if (select old_value from public.plan_session_adjustments where client_id = '00000000-0000-0000-0000-0000000000c1') <> 0 then
    raise exception 'audit old value should be the previous remaining';
  end if;
  if (select new_value from public.plan_session_adjustments where client_id = '00000000-0000-0000-0000-0000000000c1') <> 6 then
    raise exception 'audit new value should be the new remaining';
  end if;
  if (select changed_by from public.plan_session_adjustments where client_id = '00000000-0000-0000-0000-0000000000c1')
       is distinct from '00000000-0000-0000-0000-0000000000ee' then
    raise exception 'audit should name the staff member';
  end if;

  -- A plans edit that does not change the count is not another log row.
  update public.clients
     set plans = '[{"planId":"pkg","status":"active","startDate":"2026-01-01","maxSessionsOverride":8,"priceCents":1000}]'
   where profile_id = '00000000-0000-0000-0000-0000000000c1';
  select count(*) into n from public.plan_session_adjustments
   where client_id = '00000000-0000-0000-0000-0000000000c1';
  if n <> 1 then raise exception 'a price edit must not add an audit row'; end if;

  -- Back to 0. A new end window opens because sessions were restored in between.
  update public.clients
     set plans = '[{"planId":"pkg","status":"active","startDate":"2026-01-01","maxSessionsOverride":2}]'
   where profile_id = '00000000-0000-0000-0000-0000000000c1';
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if n <> 1 then raise exception 'hitting 0 again should schedule a new end'; end if;

  -- A renewal during the window cancels the end and does not start another while still at 0.
  insert into public.package_renewal_charges (idempotency_key, client_id, plan_id, enrollment_start, status, confirmed_at)
  values ('renew-1', '00000000-0000-0000-0000-0000000000c1', 'pkg', '2026-01-01', 'succeeded', now());
  perform public.refresh_client_session_state('00000000-0000-0000-0000-0000000000c1');
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if n <> 0 then raise exception 'a repurchase during the window must cancel the end'; end if;
  if not (select suppress_until_restored from public.package_end_schedules
            where client_id = '00000000-0000-0000-0000-0000000000c1') then
    raise exception 'a repurchase should hold the end until sessions are back';
  end if;
  perform public.refresh_client_session_state('00000000-0000-0000-0000-0000000000c1');
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c1' and cancelled_at is null and ended_at is null;
  if n <> 0 then raise exception 'the end must stay cancelled while the package is still at 0'; end if;

  -- Membership at 0 is alerted and never ended.
  update public.clients
     set plans = '[{"planId":"mem","status":"active","startDate":"2026-03-20","subscriptionId":"sub_mem_should_stay","maxSessionsOverride":0}]'
   where profile_id = '00000000-0000-0000-0000-0000000000c2';
  select count(*) into n from public.package_end_schedules where client_id = '00000000-0000-0000-0000-0000000000c2';
  if n <> 0 then raise exception 'a membership must never be scheduled to end'; end if;
  select count(*) into n from public.session_alert_outbox
   where client_id = '00000000-0000-0000-0000-0000000000c2' and threshold = '0' and plan_kind = 'membership';
  if n <> 1 then raise exception 'membership at 0 should alert once'; end if;
  if (select body from public.client_notices
        where client_id = '00000000-0000-0000-0000-0000000000c2' and kind = 'membership_used_up')
       not like '%refill on %' then
    raise exception 'membership notice should name the refill';
  end if;
  select stripe_subscription_id into stripe from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c2';
  if stripe is distinct from 'sub_mem_should_stay' then
    raise exception 'membership billing id must stay';
  end if;
  if (select plans->0->>'subscriptionId' from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c2')
       is distinct from 'sub_mem_should_stay' then
    raise exception 'membership subscription on the plan must stay';
  end if;

  -- A pending bank payment does not start an end.
  select count(*) into n from public.package_end_schedules
   where client_id = '00000000-0000-0000-0000-0000000000c3' and cancelled_at is null and ended_at is null;
  if n <> 0 then raise exception 'a processing bank payment must not schedule an end'; end if;

  -- Freeze stays frozen and is not ended.
  select membership_paused, plans->0->>'heldSessions' into paused, held
  from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c4';
  if paused is not true or held is distinct from '3' then
    raise exception 'freeze fields must be left alone';
  end if;
  select count(*) into n from public.package_end_schedules where client_id = '00000000-0000-0000-0000-0000000000c4';
  if n <> 0 then raise exception 'a frozen membership must not be ended'; end if;

  -- Coach of the next session, not anyone else. Then the most recent.
  if (select count(*) from public.session_alert_coach_ids('00000000-0000-0000-0000-0000000000c1')) <> 1 then
    raise exception 'one upcoming coach';
  end if;
  -- The only future-dated row was early-cancelled, so the most recent past coach is used.
  if (select session_alert_coach_ids from public.session_alert_coach_ids('00000000-0000-0000-0000-0000000000c1') limit 1)
       is distinct from '00000000-0000-0000-0000-0000000000ab' then
    raise exception 'with no upcoming session, use the most recent coach';
  end if;

  -- Due package actually ends. Stripe id stays. Slot clears. History remains.
  update public.package_end_schedules
     set cancelled_at = null, suppress_until_restored = false, ends_at = now() - interval '1 hour'
   where client_id = '00000000-0000-0000-0000-0000000000c1';
  -- Still at 0 (allowance 2, two consumed). The renewal suppress was cleared above.
  perform public.apply_due_package_ends();
  select plans->0->>'status', membership_plan_id, stripe_subscription_id
    into status, slot, stripe
  from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c1';
  if status is distinct from 'ended' then raise exception 'the package should be marked ended, not deleted'; end if;
  if slot is not null then raise exception 'an ended package should leave the active slot'; end if;
  if stripe is distinct from 'sub_pkg_should_stay' then raise exception 'ending a package must not touch billing'; end if;
  if public.client_plan_allowance('00000000-0000-0000-0000-0000000000c1', 'pkg') <> 0 then
    raise exception 'an ended package grants no sessions';
  end if;

  -- A membership row in the end table is cancelled, not ended.
  insert into public.package_end_schedules (client_id, plan_id, enrollment_start, ends_at)
  values ('00000000-0000-0000-0000-0000000000c2', 'mem', '2026-03-20', now() - interval '2 hours');
  perform public.apply_due_package_ends();
  if (select plans->0->>'status' from public.clients where profile_id = '00000000-0000-0000-0000-0000000000c2') is distinct from 'active' then
    raise exception 'apply must not end a membership';
  end if;
  if (select cancelled_at from public.package_end_schedules
        where client_id = '00000000-0000-0000-0000-0000000000c2') is null then
    raise exception 'a membership schedule should be cancelled';
  end if;

  perform set_config('test.role', 'owner', true);
  label := public.package_end_label('00000000-0000-0000-0000-0000000000c2', 'mem');
  if label is not null then raise exception 'a cancelled end has no label'; end if;
  select staff_name into label from public.latest_plan_session_adjustment('00000000-0000-0000-0000-0000000000c1', 'pkg');
  if label is distinct from 'Alex Owner' then raise exception 'owner should see who changed the count, got %', label; end if;

  perform set_config('test.role', 'coach', true);
  if public.package_end_label('00000000-0000-0000-0000-0000000000c1', 'pkg') is not null then
    raise exception 'a coach must not read the end label';
  end if;
  select count(*) into n from public.latest_plan_session_adjustment('00000000-0000-0000-0000-0000000000c1', 'pkg');
  if n <> 0 then raise exception 'a coach must not read the audit'; end if;
end $$;

-- Owner can read the audit table. A coach cannot.
set role authenticated;
select set_config('test.role', 'coach', false);
do $$
declare n int;
begin
  select count(*) into n from public.plan_session_adjustments;
  if n <> 0 then raise exception 'coach select on the audit table must be empty'; end if;
end $$;
select set_config('test.role', 'owner', false);
do $$
declare n int;
begin
  select count(*) into n from public.plan_session_adjustments;
  if n < 1 then raise exception 'owner select on the audit table should see the row'; end if;
end $$;
reset role;
