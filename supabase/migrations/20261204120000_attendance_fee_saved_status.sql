-- Attendance fees are recorded with the status that was saved.
--
-- The card charge used to read bookings.attendance_status again later. A
-- no-show flipped back to checked-in during that gap came back as $0, kind
-- none, and no fee row. The trigger below writes the quote in the same
-- transaction as the status change, from NEW.attendance_status. Claiming a
-- fee reads that quote. It does not read the status column again.
--
-- Go-live is attendance_fee_effective in session_fee_rule_dates, set once
-- to now() when this file is applied. A mark before that time has no quote
-- and cannot be charged. Nothing here updates old bookings, old charges, or
-- old balances. The automatic no-show timer is not started and not changed.
--
-- The old id-prefix exemption is removed. session_fee_exempt always returns
-- false, and the freeze block no longer asks it. That client follows the
-- same rules as everyone else for a no-show or cancellation marked at or
-- after go-live. Marks from before go-live are still not charged.
--
-- Coach notes use a first name only. They do not include a phone, an email,
-- or a card. Never reads clients.primary_trainer_id.
--
-- Safe to run more than once. Apply this before deploying the attendance
-- fee edge functions.

create table if not exists public.session_fee_rule_dates (
  rule text primary key,
  starts_at timestamptz not null,
  created_at timestamptz not null default now()
);

insert into public.session_fee_rule_dates (rule, starts_at)
values ('attendance_fee_effective', now())
on conflict (rule) do nothing;

alter table public.bookings
  add column if not exists attendance_marked_at timestamptz;

alter table public.profiles
  add column if not exists first_name text;

alter table public.charges
  add column if not exists waived_at timestamptz;

create or replace function public.attendance_fee_effective_from()
returns timestamptz
language sql
stable
security definer
set search_path to 'public'
as $$
  select starts_at
  from public.session_fee_rule_dates
  where rule = 'attendance_fee_effective';
$$;

revoke all on function public.attendance_fee_effective_from() from public, anon, authenticated;
grant execute on function public.attendance_fee_effective_from() to service_role;

-- No one is exempt. The argument is unused on purpose so old callers still match.
create or replace function public.session_fee_exempt(p_client uuid)
returns boolean
language sql
immutable
set search_path to 'public'
as $$
  select false and p_client is not null;
$$;

comment on function public.session_fee_exempt(uuid) is
  'Always false. The old id-prefix exemption is gone. Fees still start only at attendance_fee_effective.';

revoke all on function public.session_fee_exempt(uuid) from public, anon, authenticated;
grant execute on function public.session_fee_exempt(uuid) to service_role;

-- Freeze still blocks a fee. The exemption check is gone.
create or replace function public.session_fee_block(p_client uuid, p_day date)
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if p_client is null then
    return 'missing';
  end if;
  if public.client_frozen_until(p_client, public.session_fee_today()) is not null
     or (p_day is not null and public.client_frozen_until(p_client, p_day) is not null) then
    return 'frozen';
  end if;
  return null;
end;
$$;

revoke all on function public.session_fee_block(uuid, date) from public, anon, authenticated;
grant execute on function public.session_fee_block(uuid, date) to service_role;

create or replace function public.session_fee_starts_at(p_date date, p_slot_min integer)
returns timestamptz
language sql
stable
set search_path to 'public'
as $$
  select (p_date::timestamp + make_interval(mins => coalesce(p_slot_min, 0))) at time zone 'America/Los_Angeles';
$$;

revoke all on function public.session_fee_starts_at(date, integer) from public, anon, authenticated;
grant execute on function public.session_fee_starts_at(date, integer) to service_role;

-- First word of the client name, or "This client". Never a phone or an email.
create or replace function public.client_fee_first_name(p_client uuid)
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  who text;
begin
  select split_part(
           btrim(coalesce(nullif(btrim(p.first_name), ''), nullif(btrim(p.name), ''), '')),
           ' ',
           1
         )
    into who
  from public.profiles p
  where p.id = p_client;
  if who is null or who = '' or who ~ '@' or who ~ '[0-9]' then
    return 'This client';
  end if;
  return who;
end;
$$;

revoke all on function public.client_fee_first_name(uuid) from public, anon, authenticated;
grant execute on function public.client_fee_first_name(uuid) to service_role;

-- Fee for a status that was just saved. Does not read bookings.attendance_status.
-- No-show is $25 only inside 48 hours after the start. Late cancel uses the
-- clock before the start, $15 from the start until 48 hours after, and $0
-- after that. Early cancel is $0 and the session goes back.
create or replace function public.attendance_fee_quote(
  p_booking uuid,
  p_status text,
  p_at timestamptz
)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  b record;
  starts timestamptz;
  window_open boolean;
  late_cents integer := 1500;
  noshow_cents integer := 2500;
  sched jsonb;
  blocked text;
  effective timestamptz := public.attendance_fee_effective_from();
  returns_session boolean := p_status is distinct from 'no-show';
begin
  if p_booking is null or p_status is null or p_status = '' then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true);
  end if;

  select date, slot_min, client_id
    into b
  from public.bookings
  where id = p_booking;

  if not found or b.date is null then
    return jsonb_build_object('cents', 0, 'kind', 'missing', 'returnsSession', returns_session,
      'clientId', b.client_id);
  end if;

  if effective is null or p_at is null or p_at < effective then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', 'before-fee-effective',
      'returnsSession', returns_session, 'clientId', b.client_id);
  end if;

  if p_status = 'early-cancel' then
    return jsonb_build_object('cents', 0, 'kind', 'free', 'returnsSession', true,
      'clientId', b.client_id);
  end if;

  if p_status not in ('late-cancel', 'no-show') then
    return jsonb_build_object('cents', 0, 'kind', 'none', 'returnsSession', true,
      'clientId', b.client_id);
  end if;

  blocked := public.session_fee_block(b.client_id, b.date);
  if blocked is not null then
    return jsonb_build_object('cents', 0, 'kind', 'skipped', 'reason', blocked,
      'returnsSession', returns_session, 'clientId', b.client_id);
  end if;

  select data -> 'scheduling' into sched from public.platform_settings where id = 'global';
  if sched is not null then
    late_cents := coalesce((sched ->> 'lateCancellationFeeCents')::integer, 1500);
    noshow_cents := coalesce((sched ->> 'noShowFeeCents')::integer, 2500);
  end if;

  starts := public.session_fee_starts_at(b.date, b.slot_min);
  window_open := p_at < starts + interval '48 hours';

  if p_status = 'late-cancel' then
    if p_at < starts then
      return public.session_fee_clock(starts, p_at)
        || jsonb_build_object('returnsSession', true, 'clientId', b.client_id);
    end if;
    if window_open then
      return jsonb_build_object('cents', late_cents, 'kind', 'late', 'returnsSession', true,
        'clientId', b.client_id);
    end if;
    return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'after-48h',
      'returnsSession', true, 'clientId', b.client_id);
  end if;

  if b.date > public.session_fee_today() then
    return jsonb_build_object('cents', 0, 'kind', 'future', 'reason', 'future',
      'returnsSession', false, 'clientId', b.client_id);
  end if;
  if window_open then
    return jsonb_build_object('cents', noshow_cents, 'kind', 'noshow', 'returnsSession', false,
      'clientId', b.client_id);
  end if;
  return jsonb_build_object('cents', 0, 'kind', 'past', 'reason', 'after-48h',
    'returnsSession', false, 'clientId', b.client_id);
end;
$$;

revoke all on function public.attendance_fee_quote(uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.attendance_fee_quote(uuid, text, timestamptz) to service_role;

-- Direct reads still exist for older checks. They use the same quote, so a
-- mark from before go-live is $0 and nobody is exempt. Collecting a fee does
-- not call this. claim_session_fee reads the saved decision instead.
create or replace function public.attendance_fee_for(p_booking uuid)
returns jsonb
language sql
stable
security definer
set search_path to 'public'
as $$
  select public.attendance_fee_quote(
    p_booking,
    (select b.attendance_status from public.bookings b where b.id = p_booking),
    now()
  );
$$;

revoke all on function public.attendance_fee_for(uuid) from public, anon, authenticated;
grant execute on function public.attendance_fee_for(uuid) to service_role;

create table if not exists public.attendance_fee_decisions (
  booking_id uuid primary key,
  client_id uuid,
  trainer_id uuid,
  saved_status text not null,
  cents integer not null,
  kind text not null,
  reason text,
  returns_session boolean not null,
  marked_at timestamptz not null,
  waived_at timestamptz,
  waive_reason text,
  charge_id uuid,
  created_at timestamptz not null default now()
);

alter table public.attendance_fee_decisions enable row level security;
revoke all on table public.attendance_fee_decisions from public, anon, authenticated;
grant select, insert, update on table public.attendance_fee_decisions to service_role;

create table if not exists public.coach_fee_notes (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null,
  client_id uuid,
  trainer_id uuid,
  outcome text not null,
  body text not null,
  created_at timestamptz not null default now(),
  constraint coach_fee_notes_outcome check (outcome in ('added', 'skipped', 'failed', 'waived'))
);

create index if not exists coach_fee_notes_booking_idx
  on public.coach_fee_notes (booking_id, created_at desc);

alter table public.coach_fee_notes enable row level security;
revoke all on table public.coach_fee_notes from public, anon, authenticated;
grant select on table public.coach_fee_notes to authenticated;
grant select, insert on table public.coach_fee_notes to service_role;

drop policy if exists coach_fee_notes_select on public.coach_fee_notes;
create policy coach_fee_notes_select on public.coach_fee_notes
  for select to authenticated
  using (public.current_user_role() in ('owner', 'coach'));

create or replace function public.coach_fee_note_text(
  p_client uuid,
  p_status text,
  p_cents integer,
  p_kind text,
  p_reason text,
  p_outcome text
)
returns text
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  who text := public.client_fee_first_name(p_client);
  money text := '$' || to_char(coalesce(p_cents, 0) / 100.0, 'FM999990.00');
  body text;
begin
  if p_outcome = 'failed' then
    body := 'The fee for ' || who || ' didn''t go through.';
  elsif p_outcome = 'waived' then
    if p_status = 'early-cancel' or p_reason = 'early-cancel' then
      body := 'No fee for ' || who || '. The session is back on their plan.';
    else
      body := who || ' checked in. The pending fee was waived.';
    end if;
  elsif p_outcome = 'added' and coalesce(p_cents, 0) > 0 then
    if p_kind = 'noshow' then
      body := 'A ' || money || ' no-show fee was added for ' || who || '.';
    else
      body := 'A ' || money || ' late fee was added for ' || who || '. The session is back on their plan.';
    end if;
  elsif p_status = 'early-cancel' or p_kind = 'free' then
    body := 'No fee for ' || who || '. The session is back on their plan.';
  elsif p_reason = 'before-fee-effective' then
    body := 'No fee for ' || who || '. This mark is before fees go live.';
  elsif p_reason = 'after-48h' then
    body := 'No fee for ' || who || '. The 48-hour window has passed.';
  elsif p_reason = 'frozen' then
    body := 'No fee for ' || who || '.';
  else
    body := 'No fee for ' || who || '.';
  end if;
  if body ~ '@' then
    return 'No fee for this client.';
  end if;
  return body;
end;
$$;

revoke all on function public.coach_fee_note_text(uuid, text, integer, text, text, text) from public, anon, authenticated;
grant execute on function public.coach_fee_note_text(uuid, text, integer, text, text, text) to service_role;

create or replace function public.write_coach_fee_note(
  p_booking uuid,
  p_client uuid,
  p_trainer uuid,
  p_outcome text,
  p_body text
)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  clean text := left(btrim(coalesce(p_body, '')), 240);
begin
  if p_booking is null or clean = '' then
    return null;
  end if;
  if p_outcome not in ('added', 'skipped', 'failed', 'waived') then
    return null;
  end if;
  if clean ~ '@' then
    clean := 'No fee for this client.';
  end if;
  insert into public.coach_fee_notes (booking_id, client_id, trainer_id, outcome, body, created_at)
  values (p_booking, p_client, p_trainer, p_outcome, clean, clock_timestamp());
  return clean;
end;
$$;

revoke all on function public.write_coach_fee_note(uuid, uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.write_coach_fee_note(uuid, uuid, uuid, text, text) to service_role;

create or replace function public.latest_coach_fee_note(p_booking uuid)
returns text
language sql
stable
security definer
set search_path to 'public'
as $$
  select body
  from public.coach_fee_notes
  where booking_id = p_booking
  order by created_at desc
  limit 1;
$$;

revoke all on function public.latest_coach_fee_note(uuid) from public, anon, authenticated;
grant execute on function public.latest_coach_fee_note(uuid) to service_role;

create or replace function public.coach_fee_notes_for(p_bookings uuid[])
returns table (booking_id uuid, body text)
language plpgsql
stable
security definer
set search_path to 'public'
as $$
begin
  if public.current_user_role() not in ('owner', 'coach') then
    return;
  end if;
  return query
  select distinct on (n.booking_id) n.booking_id, n.body
  from public.coach_fee_notes n
  where n.booking_id = any (coalesce(p_bookings, array[]::uuid[]))
    and n.body !~ '@'
  order by n.booking_id, n.created_at desc;
end;
$$;

revoke all on function public.coach_fee_notes_for(uuid[]) from public, anon;
grant execute on function public.coach_fee_notes_for(uuid[]) to authenticated, service_role;

create or replace function public.record_coach_fee_outcome(p_booking uuid, p_outcome text)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  b record;
  body text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee note.';
  end if;
  if p_outcome is distinct from 'failed' then
    return public.latest_coach_fee_note(p_booking);
  end if;
  select client_id, trainer_id into b from public.bookings where id = p_booking;
  body := public.coach_fee_note_text(b.client_id, null, 0, null, null, 'failed');
  return public.write_coach_fee_note(p_booking, b.client_id, b.trainer_id, 'failed', body);
end;
$$;

revoke all on function public.record_coach_fee_outcome(uuid, text) from public, anon, authenticated;
grant execute on function public.record_coach_fee_outcome(uuid, text) to service_role;

-- True only while the saved quote is still an unwaived fee from after go-live
-- and the charges row has not been waived. The card step checks this so a
-- check-in that landed after the quote is not charged.
create or replace function public.attendance_fee_still_due(p_booking uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public'
as $$
  select exists (
    select 1
    from public.attendance_fee_decisions d
    where d.booking_id = p_booking
      and d.waived_at is null
      and d.cents > 0
      and public.attendance_fee_effective_from() is not null
      and d.marked_at >= public.attendance_fee_effective_from()
      and not exists (
        select 1
        from public.charges c
        where c.booking_id = d.booking_id
          and c.type in ('late', 'noshow')
          and c.waived_at is not null
          and nullif(c.stripe_payment_intent_id, '') is null
      )
  );
$$;

revoke all on function public.attendance_fee_still_due(uuid) from public, anon, authenticated;
grant execute on function public.attendance_fee_still_due(uuid) to service_role;

create or replace function public.waive_pending_attendance_fee(p_booking uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  r record;
  n integer := 0;
  did boolean := false;
begin
  for r in
    select id, client_id, amount_cents, booking_id, created_by, plan_id, plan_name, session_label
    from public.client_balance_ledger
    where booking_id = p_booking
      and status = 'unpaid'
      and fee_type in ('late', 'close', 'noshow')
    for update
  loop
    update public.client_balance_ledger
       set status = 'waived',
           waived_at = now()
     where id = r.id
       and status = 'unpaid';
    insert into public.client_balance_ledger (
      client_id, fee_type, amount_cents, delta_cents, booking_id, created_by,
      status, related_at, description, source_ref, plan_id, plan_name, session_label
    ) values (
      r.client_id, 'waive', r.amount_cents, r.amount_cents, r.booking_id, r.created_by,
      'posted', now(), 'Waived fee', 'attendance-waive:' || r.id::text,
      r.plan_id, r.plan_name, r.session_label
    );
    update public.clients
       set balance_cents = coalesce(balance_cents, 0) + r.amount_cents
     where profile_id = r.client_id;
    did := true;
  end loop;

  update public.charges
     set waived_at = now()
   where booking_id = p_booking
     and type in ('late', 'noshow')
     and waived_at is null
     and nullif(stripe_payment_intent_id, '') is null;
  get diagnostics n = row_count;
  if n > 0 then
    did := true;
  end if;
  return did;
end;
$$;

revoke all on function public.waive_pending_attendance_fee(uuid) from public, anon, authenticated;
grant execute on function public.waive_pending_attendance_fee(uuid) to service_role;

create or replace function public.upsert_attendance_fee_decision(
  p_booking uuid,
  p_client uuid,
  p_trainer uuid,
  p_status text,
  p_cents integer,
  p_kind text,
  p_reason text,
  p_returns boolean,
  p_marked timestamptz,
  p_waived timestamptz,
  p_waive_reason text,
  p_charge uuid
)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  insert into public.attendance_fee_decisions (
    booking_id, client_id, trainer_id, saved_status, cents, kind, reason,
    returns_session, marked_at, waived_at, waive_reason, charge_id
  ) values (
    p_booking, p_client, p_trainer, coalesce(p_status, ''),
    coalesce(p_cents, 0), coalesce(p_kind, 'none'), p_reason,
    coalesce(p_returns, true), coalesce(p_marked, now()), p_waived, p_waive_reason, p_charge
  )
  on conflict (booking_id) do update set
    client_id = excluded.client_id,
    trainer_id = excluded.trainer_id,
    saved_status = excluded.saved_status,
    cents = excluded.cents,
    kind = excluded.kind,
    reason = excluded.reason,
    returns_session = excluded.returns_session,
    marked_at = excluded.marked_at,
    waived_at = excluded.waived_at,
    waive_reason = excluded.waive_reason,
    charge_id = excluded.charge_id;
end;
$$;

revoke all on function public.upsert_attendance_fee_decision(uuid, uuid, uuid, text, integer, text, text, boolean, timestamptz, timestamptz, text, uuid) from public, anon, authenticated;
grant execute on function public.upsert_attendance_fee_decision(uuid, uuid, uuid, text, integer, text, text, boolean, timestamptz, timestamptz, text, uuid) to service_role;

-- Writes the one charges row for a positive quote. A collected card (payment
-- intent already stored) is left alone. A waived unpaid row is reused.
create or replace function public.record_attendance_charge(
  p_booking uuid,
  p_client uuid,
  p_trainer uuid,
  p_cents integer,
  p_kind text
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  existing_id uuid;
  existing_pi text;
  existing_waived timestamptz;
  new_id uuid;
  v_type text := case when p_kind = 'late' then 'late' else 'noshow' end;
  v_desc text := case p_kind
    when 'noshow' then 'No-show fee'
    when 'close' then 'Short-notice cancellation fee'
    else 'Late cancellation fee' end;
  who text := public.client_fee_first_name(p_client);
begin
  if coalesce(p_cents, 0) <= 0 or p_booking is null or p_client is null then
    return null;
  end if;

  select id, stripe_payment_intent_id, waived_at
    into existing_id, existing_pi, existing_waived
  from public.charges
  where booking_id = p_booking
    and type in ('late', 'noshow')
  limit 1;

  if existing_id is not null and nullif(existing_pi, '') is not null then
    return null;
  end if;

  if existing_id is not null then
    update public.charges
       set waived_at = null,
           amount = p_cents::numeric / 100,
           type = v_type,
           description = v_desc,
           category = 'fee',
           client_name = who,
           client_id = p_client,
           trainer_id = p_trainer
     where id = existing_id;
    return existing_id;
  end if;

  insert into public.charges (
    client_id, client_name, type, date, at, amount, category, description, trainer_id, booking_id
  ) values (
    p_client, who, v_type,
    (now() at time zone 'utc')::date,
    to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    p_cents::numeric / 100, 'fee', v_desc, p_trainer, p_booking
  )
  on conflict do nothing
  returning id into new_id;

  if new_id is null then
    select id into new_id
    from public.charges
    where booking_id = p_booking and type in ('late', 'noshow')
    limit 1;
  end if;
  return new_id;
end;
$$;

revoke all on function public.record_attendance_charge(uuid, uuid, uuid, integer, text) from public, anon, authenticated;
grant execute on function public.record_attendance_charge(uuid, uuid, uuid, integer, text) to service_role;

create or replace function public.attendance_fee_stamp()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if tg_op = 'INSERT' then
    if new.attendance_status is not null then
      new.attendance_marked_at := coalesce(new.attendance_marked_at, now());
    end if;
  elsif new.attendance_status is distinct from old.attendance_status then
    new.attendance_marked_at := now();
  end if;
  return new;
end;
$$;

revoke all on function public.attendance_fee_stamp() from public, anon, authenticated;

create or replace function public.attendance_fee_record()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  quote jsonb;
  cents integer := 0;
  kind text := 'none';
  reason text;
  returns_session boolean := true;
  marked timestamptz := coalesce(new.attendance_marked_at, now());
  waived timestamptz;
  waive_reason text;
  charge_id uuid;
  outcome text;
  did_waive boolean := false;
  note text;
begin
  if tg_op = 'UPDATE' and new.attendance_status is not distinct from old.attendance_status then
    return null;
  end if;
  if new.attendance_status is null and tg_op = 'INSERT' then
    return null;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('session_fee:' || new.id::text, 0));

  if new.attendance_status is null
     or new.attendance_status in ('checked-in', 'attended') then
    did_waive := public.waive_pending_attendance_fee(new.id);
    if did_waive then
      waived := now();
      waive_reason := coalesce(new.attendance_status, 'cleared');
      perform public.upsert_attendance_fee_decision(
        new.id, new.client_id, new.trainer_id, new.attendance_status,
        0, 'none', 'waived', true, marked, waived, waive_reason, null
      );
      note := public.coach_fee_note_text(new.client_id, new.attendance_status, 0, 'none', 'waived', 'waived');
      perform public.write_coach_fee_note(new.id, new.client_id, new.trainer_id, 'waived', note);
    end if;
    return null;
  end if;

  if new.attendance_status = 'early-cancel' then
    did_waive := public.waive_pending_attendance_fee(new.id);
    perform public.upsert_attendance_fee_decision(
      new.id, new.client_id, new.trainer_id, 'early-cancel',
      0, 'free', null, true, marked,
      case when did_waive then now() else null end,
      case when did_waive then 'early-cancel' else null end,
      null
    );
    note := public.coach_fee_note_text(new.client_id, 'early-cancel', 0, 'free', null, 'waived');
    perform public.write_coach_fee_note(new.id, new.client_id, new.trainer_id, 'waived', note);
    return null;
  end if;

  if new.attendance_status not in ('late-cancel', 'no-show') then
    perform public.waive_pending_attendance_fee(new.id);
    return null;
  end if;

  quote := public.attendance_fee_quote(new.id, new.attendance_status, marked);
  cents := coalesce((quote ->> 'cents')::integer, 0);
  kind := coalesce(quote ->> 'kind', 'none');
  reason := quote ->> 'reason';
  returns_session := coalesce((quote ->> 'returnsSession')::boolean, new.attendance_status <> 'no-show');

  if cents > 0 then
    charge_id := public.record_attendance_charge(
      new.id, new.client_id, new.trainer_id, cents, kind
    );
    if charge_id is null then
      cents := 0;
      kind := 'skipped';
      reason := 'already-charged';
      outcome := 'skipped';
    else
      outcome := 'added';
    end if;
  else
    perform public.waive_pending_attendance_fee(new.id);
    outcome := 'skipped';
  end if;

  perform public.upsert_attendance_fee_decision(
    new.id, new.client_id, new.trainer_id, new.attendance_status,
    cents, kind, reason, returns_session, marked, null, null, charge_id
  );
  note := public.coach_fee_note_text(new.client_id, new.attendance_status, cents, kind, reason, outcome);
  perform public.write_coach_fee_note(new.id, new.client_id, new.trainer_id, outcome, note);
  return null;
end;
$$;

revoke all on function public.attendance_fee_record() from public, anon, authenticated;

drop trigger if exists attendance_fee_stamp on public.bookings;
create trigger attendance_fee_stamp
  before insert or update of attendance_status on public.bookings
  for each row execute function public.attendance_fee_stamp();

drop trigger if exists attendance_fee_record on public.bookings;
create trigger attendance_fee_record
  after insert or update of attendance_status on public.bookings
  for each row execute function public.attendance_fee_record();

-- Manual fees are no longer skipped for the old prefix. A booking fee is
-- still skipped while the client is frozen. Same shape as before otherwise.
create or replace function public.record_unpaid_fee(
  p_client uuid,
  p_type text,
  p_amount_cents integer,
  p_booking uuid,
  p_created_by uuid,
  p_stripe_payment_intent text,
  p_stripe_payment_method text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  existing uuid;
  new_id uuid;
  new_balance integer;
  dollars text;
  v_related_at timestamptz;
  v_session_label text;
  v_plan_id text;
  v_plan_name text;
  v_day date;
  blocked text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee.';
  end if;
  if p_client is null then
    raise exception 'Choose a client.';
  end if;
  if p_type not in ('late', 'close', 'noshow') then
    raise exception 'That is not a session fee.';
  end if;
  if p_amount_cents is null or p_amount_cents <= 0 then
    raise exception 'The fee amount is missing.';
  end if;

  if p_booking is not null then
    select b.date into v_day from public.bookings b where b.id = p_booking;
    blocked := public.session_fee_block(p_client, v_day);
  end if;
  if blocked is not null then
    select coalesce(balance_cents, 0) into new_balance
    from public.clients where profile_id = p_client;
    return jsonb_build_object(
      'ledgerId', null,
      'balanceCents', coalesce(new_balance, 0),
      'amountCents', 0,
      'alreadyRecorded', true,
      'skipped', true,
      'reason', blocked
    );
  end if;

  if p_booking is not null then
    select id into existing
    from public.client_balance_ledger
    where booking_id = p_booking
      and status <> 'waived'
      and fee_type in ('late', 'close', 'noshow')
    limit 1;
    if existing is not null then
      select coalesce(balance_cents, 0) into new_balance
      from public.clients where profile_id = p_client;
      return jsonb_build_object(
        'ledgerId', existing,
        'balanceCents', coalesce(new_balance, 0),
        'amountCents', p_amount_cents,
        'alreadyRecorded', true
      );
    end if;

    select
      (b.date::timestamp at time zone 'America/Los_Angeles'),
      nullif(b.session_type, ''),
      nullif(b.plan_id, '')
    into v_related_at, v_session_label, v_plan_id
    from public.bookings b
    where b.id = p_booking;
  end if;

  if v_plan_id is not null then
    select nullif(mp.data->>'name', '') into v_plan_name
    from public.membership_plans mp
    where mp.id = v_plan_id;
  end if;

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, booking_id, created_by, status,
    stripe_payment_intent_id, stripe_payment_method_id,
    related_at, session_label, plan_id, plan_name
  ) values (
    p_client, p_type, p_amount_cents, -p_amount_cents, p_booking, p_created_by, 'unpaid',
    nullif(p_stripe_payment_intent, ''), nullif(p_stripe_payment_method, ''),
    v_related_at, v_session_label, v_plan_id, v_plan_name
  )
  returning id into new_id;

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) - p_amount_cents
   where profile_id = p_client
  returning balance_cents into new_balance;

  dollars := to_char((abs(coalesce(new_balance, 0)))::numeric / 100, 'FM999990.00');
  insert into public.client_notices (client_id, kind, plan_id, title, body)
  values (
    p_client,
    'balance_due',
    new_id::text,
    'Outstanding balance',
    'You have an outstanding balance of $' || dollars || '. Please pay your balance to book sessions.'
  );

  return jsonb_build_object(
    'ledgerId', new_id,
    'balanceCents', coalesce(new_balance, 0),
    'amountCents', p_amount_cents,
    'alreadyRecorded', false
  );
end;
$$;

revoke all on function public.record_unpaid_fee(uuid, text, integer, uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.record_unpaid_fee(uuid, text, integer, uuid, uuid, text, text) to service_role;

-- Attendance mode reads the quote saved with the status change. It does not
-- call attendance_fee_for, which would read the status again. Cancel mode
-- still uses cancel_fee_for, and only at or after go-live.
-- A charges row written with the status change and not yet collected is
-- returned as claimed so the card can be tried once. A payment intent or an
-- open ledger fee is still already charged. Cancel mode is unchanged on that
-- point: any existing charges row is already charged.
create or replace function public.claim_session_fee(p_booking uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  fee jsonb;
  cents integer;
  kind text;
  b record;
  v_name text;
  v_type text;
  v_desc text;
  existing_charge uuid;
  existing_pi text;
  existing_waived timestamptz;
  existing_ledger uuid;
  new_id uuid;
  d public.attendance_fee_decisions%rowtype;
  note text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee.';
  end if;
  if p_booking is null then
    raise exception 'bookingId is required';
  end if;
  if p_mode not in ('cancel', 'attendance') then
    raise exception 'That is not a session fee.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('session_fee:' || p_booking::text, 0));
  note := public.latest_coach_fee_note(p_booking);

  if p_mode = 'attendance' then
    select * into d from public.attendance_fee_decisions where booking_id = p_booking;
    if not found
       or d.waived_at is not null
       or d.cents <= 0
       or public.attendance_fee_effective_from() is null
       or d.marked_at < public.attendance_fee_effective_from()
    then
      return jsonb_build_object(
        'cents', 0,
        'kind', coalesce(d.kind, 'skipped'),
        'reason', case
          when d.waived_at is not null then 'waived'
          when d.reason is not null then d.reason
          else 'before-fee-effective' end,
        'claimed', false,
        'returnsSession', coalesce(d.returns_session, true),
        'savedStatus', d.saved_status,
        'coachNote', note
      );
    end if;
    fee := jsonb_build_object(
      'cents', d.cents,
      'kind', d.kind,
      'returnsSession', d.returns_session,
      'clientId', d.client_id,
      'savedStatus', d.saved_status,
      'coachNote', note
    );
    if d.reason is not null then
      fee := fee || jsonb_build_object('reason', d.reason);
    end if;
  else
    if public.attendance_fee_effective_from() is null
       or now() < public.attendance_fee_effective_from() then
      return jsonb_build_object(
        'cents', 0, 'kind', 'skipped', 'reason', 'before-fee-effective',
        'claimed', false, 'returnsSession', true, 'coachNote', note
      );
    end if;
    fee := public.cancel_fee_for(p_booking);
  end if;

  cents := coalesce((fee ->> 'cents')::integer, 0);
  kind := coalesce(fee ->> 'kind', 'free');
  if cents <= 0 then
    return fee || jsonb_build_object('claimed', false, 'cents', 0, 'coachNote', note);
  end if;

  select id into existing_ledger
  from public.client_balance_ledger
  where booking_id = p_booking
    and status <> 'waived'
    and fee_type in ('late', 'close', 'noshow')
  limit 1;

  select id, stripe_payment_intent_id, waived_at
    into existing_charge, existing_pi, existing_waived
  from public.charges
  where booking_id = p_booking and type in ('late', 'noshow')
  limit 1;

  if existing_ledger is not null then
    return fee || jsonb_build_object('claimed', false, 'alreadyCharged', true, 'coachNote', note);
  end if;

  if existing_charge is not null then
    if p_mode = 'attendance' and existing_waived is not null then
      return fee || jsonb_build_object(
        'claimed', false, 'cents', 0, 'reason', 'waived', 'coachNote', note
      );
    end if;
    if p_mode = 'attendance'
       and existing_waived is null
       and nullif(existing_pi, '') is null then
      v_desc := case kind
        when 'noshow' then 'No-show fee'
        when 'close' then 'Short-notice cancellation fee'
        else 'Late cancellation fee' end;
      return fee || jsonb_build_object(
        'claimed', true,
        'chargeId', existing_charge,
        'clientId', coalesce(d.client_id, (fee ->> 'clientId')::uuid),
        'trainerId', d.trainer_id,
        'description', v_desc,
        'coachNote', note
      );
    end if;
    return fee || jsonb_build_object('claimed', false, 'alreadyCharged', true, 'coachNote', note);
  end if;

  select client_id, trainer_id into b from public.bookings where id = p_booking;
  if b.client_id is null then
    raise exception 'That booking has no client.';
  end if;
  select name into v_name from public.profiles where id = b.client_id;
  v_type := case when kind = 'late' then 'late' else 'noshow' end;
  v_desc := case kind
    when 'noshow' then 'No-show fee'
    when 'close' then 'Short-notice cancellation fee'
    else 'Late cancellation fee' end;

  insert into public.charges (
    client_id, client_name, type, date, at, amount, category, description, trainer_id, booking_id
  ) values (
    b.client_id, coalesce(v_name, ''), v_type,
    (now() at time zone 'utc')::date,
    to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    cents::numeric / 100, 'fee', v_desc, b.trainer_id, p_booking
  )
  on conflict do nothing
  returning id into new_id;

  if new_id is null then
    return fee || jsonb_build_object('claimed', false, 'alreadyCharged', true, 'coachNote', note);
  end if;

  return fee || jsonb_build_object(
    'claimed', true,
    'chargeId', new_id,
    'clientId', b.client_id,
    'trainerId', b.trainer_id,
    'description', v_desc,
    'coachNote', note
  );
end;
$$;

revoke all on function public.claim_session_fee(uuid, text) from public, anon, authenticated;
grant execute on function public.claim_session_fee(uuid, text) to service_role;

notify pgrst, 'reload schema';
