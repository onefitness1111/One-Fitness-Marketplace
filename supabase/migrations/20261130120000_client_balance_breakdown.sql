-- Tappable client balance breakdown (1.1.6).
--
-- Today the profile shows clients.balance_cents as one number. Unpaid
-- late-cancel and no-show fees already have rows in client_balance_ledger,
-- but a manual credit, a waive, or a payment does not. This migration
-- turns that table into a signed ledger so every change can be listed,
-- and so the running total matches the number on the profile.
--
-- Failed membership invoice charges and failed package-renewal charges
-- stay off balance_cents and do not block booking. They are not written
-- to this ledger and are not backfilled. They may still appear elsewhere
-- as they do today (outstanding invoice flags and the charges table).
--
-- Amounts that cannot be attributed become a clearly labeled
-- "Earlier balance" row. Credits record who gave them as trainers.coach_name
-- only — never profiles.name, first_name, or last_name.
-- Access is not gated on primary_trainer_id.

-- ---------------------------------------------------------------------------
-- 1. Expand the ledger
-- ---------------------------------------------------------------------------

alter table public.client_balance_ledger
  add column if not exists delta_cents integer,
  add column if not exists plan_id text,
  add column if not exists plan_name text,
  add column if not exists related_at timestamptz,
  add column if not exists description text,
  add column if not exists source_ref text,
  add column if not exists session_label text;

alter table public.client_balance_ledger
  drop constraint if exists client_balance_ledger_type;

alter table public.client_balance_ledger
  add constraint client_balance_ledger_type check (fee_type in (
    'late',
    'close',
    'noshow',
    'penalty',
    'adjustment',
    'credit',
    'payment',
    'refund',
    'waive',
    'earlier_balance'
  ));

alter table public.client_balance_ledger
  drop constraint if exists client_balance_ledger_amount;

alter table public.client_balance_ledger
  add constraint client_balance_ledger_amount check (amount_cents <> 0);

alter table public.client_balance_ledger
  drop constraint if exists client_balance_ledger_status;

alter table public.client_balance_ledger
  add constraint client_balance_ledger_status check (status in (
    'unpaid',
    'paid',
    'waived',
    'posted'
  ));

create unique index if not exists client_balance_ledger_source_ref
  on public.client_balance_ledger (client_id, source_ref)
  where source_ref is not null;

-- Keep one unpaid/paid fee per booking. Payments and waives for the same
-- session are separate rows and must not share this unique index.
drop index if exists client_balance_ledger_one_booking;
create unique index client_balance_ledger_one_booking
  on public.client_balance_ledger (booking_id)
  where booking_id is not null
    and status <> 'waived'
    and fee_type in ('late', 'close', 'noshow');

comment on table public.client_balance_ledger is
  'Signed account ledger. delta_cents is what this row added to the balance (negative means the client owes more). Unpaid late/no-show fees keep a positive amount_cents and an unpaid status. Credits store the giver in created_by; the app shows trainers.coach_name only.';

comment on column public.client_balance_ledger.delta_cents is
  'Signed contribution to clients.balance_cents.';

comment on column public.client_balance_ledger.source_ref is
  'Idempotency key, for example invoice:in_123 or pi:pi_123.';

-- Existing fee rows: the fee itself always reduced the balance. A later
-- waive or payment is added as its own row so the two still add up.
update public.client_balance_ledger
   set delta_cents = -amount_cents,
       related_at = coalesce(related_at, created_at)
 where fee_type in ('late', 'close', 'noshow')
   and delta_cents is null;

insert into public.client_balance_ledger (
  client_id, fee_type, amount_cents, delta_cents, booking_id, created_by,
  status, created_at, related_at, description, source_ref
)
select
  l.client_id,
  'waive',
  l.amount_cents,
  l.amount_cents,
  l.booking_id,
  l.waived_by,
  'posted',
  coalesce(l.waived_at, l.created_at),
  coalesce(l.waived_at, l.created_at),
  'Waived fee',
  'waive:' || l.id::text
from public.client_balance_ledger l
where l.fee_type in ('late', 'close', 'noshow')
  and l.status = 'waived'
  and not exists (
    select 1 from public.client_balance_ledger x
    where x.source_ref = 'waive:' || l.id::text
  );

insert into public.client_balance_ledger (
  client_id, fee_type, amount_cents, delta_cents, booking_id, created_by,
  status, created_at, related_at, description, source_ref,
  stripe_payment_intent_id, stripe_payment_method_id
)
select
  l.client_id,
  'payment',
  l.amount_cents,
  l.amount_cents,
  l.booking_id,
  l.created_by,
  'posted',
  coalesce(l.paid_at, l.created_at),
  coalesce(l.paid_at, l.created_at),
  'Balance payment',
  'pay:' || l.id::text,
  l.stripe_payment_intent_id,
  l.stripe_payment_method_id
from public.client_balance_ledger l
where l.fee_type in ('late', 'close', 'noshow')
  and l.status = 'paid'
  and not exists (
    select 1 from public.client_balance_ledger x
    where x.source_ref = 'pay:' || l.id::text
  );

-- Session / plan labels for existing fee rows, when a booking is still around.
update public.client_balance_ledger l
   set related_at = coalesce(l.related_at, (b.date::timestamp at time zone 'America/Los_Angeles')),
       session_label = coalesce(l.session_label, nullif(b.session_type, '')),
       plan_id = coalesce(l.plan_id, nullif(b.plan_id, ''))
  from public.bookings b
 where b.id = l.booking_id
   and (l.related_at is null or l.session_label is null or l.plan_id is null);

-- Amounts already on the account that have no matching ledger rows.
insert into public.client_balance_ledger (
  client_id, fee_type, amount_cents, delta_cents, status, description, source_ref
)
select
  c.profile_id,
  'earlier_balance',
  (coalesce(c.balance_cents, 0) - coalesce(s.ledger_sum, 0)),
  (coalesce(c.balance_cents, 0) - coalesce(s.ledger_sum, 0)),
  'posted',
  'Amount that could not be traced to a later charge, fee, or credit.',
  'earlier:' || c.profile_id::text
from public.clients c
left join (
  select client_id, sum(delta_cents) as ledger_sum
  from public.client_balance_ledger
  group by client_id
) s on s.client_id = c.profile_id
where (coalesce(c.balance_cents, 0) - coalesce(s.ledger_sum, 0)) <> 0
  and not exists (
    select 1 from public.client_balance_ledger x
    where x.source_ref = 'earlier:' || c.profile_id::text
  );

-- ---------------------------------------------------------------------------
-- 2. Writers
-- ---------------------------------------------------------------------------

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

create or replace function public.settle_ledger_paid(
  p_id uuid,
  p_payment_intent text,
  p_payment_method text
)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  row public.client_balance_ledger%rowtype;
  new_balance integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can mark a fee paid.';
  end if;
  select * into row from public.client_balance_ledger where id = p_id for update;
  if not found then
    raise exception 'That fee was not found.';
  end if;
  if row.status = 'unpaid' then
    update public.client_balance_ledger
       set status = 'paid',
           paid_at = now(),
           stripe_payment_intent_id = coalesce(nullif(p_payment_intent, ''), stripe_payment_intent_id),
           stripe_payment_method_id = coalesce(nullif(p_payment_method, ''), stripe_payment_method_id)
     where id = row.id;
    insert into public.client_balance_ledger (
      client_id, fee_type, amount_cents, delta_cents, booking_id, created_by,
      status, stripe_payment_intent_id, stripe_payment_method_id,
      related_at, plan_id, plan_name, session_label, description, source_ref
    ) values (
      row.client_id, 'payment', row.amount_cents, row.amount_cents, row.booking_id, row.created_by,
      'posted', nullif(p_payment_intent, ''), nullif(p_payment_method, ''),
      now(), row.plan_id, row.plan_name, row.session_label, 'Balance payment', 'pay:' || row.id::text
    )
    on conflict do nothing;
    update public.clients
       set balance_cents = coalesce(balance_cents, 0) + row.amount_cents
     where profile_id = row.client_id
    returning balance_cents into new_balance;
  else
    select coalesce(balance_cents, 0) into new_balance
    from public.clients where profile_id = row.client_id;
  end if;
  return coalesce(new_balance, 0);
end;
$$;

revoke all on function public.settle_ledger_paid(uuid, text, text) from public, anon, authenticated;
grant execute on function public.settle_ledger_paid(uuid, text, text) to service_role;

create or replace function public.apply_balance_payment(
  p_client uuid,
  p_amount_cents integer,
  p_payment_intent text,
  p_payment_method text
)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  new_balance integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can apply a balance payment.';
  end if;
  if p_amount_cents is null or p_amount_cents <= 0 then
    raise exception 'Nothing was paid.';
  end if;

  update public.client_balance_ledger
     set status = 'paid',
         paid_at = now(),
         stripe_payment_intent_id = coalesce(nullif(p_payment_intent, ''), stripe_payment_intent_id),
         stripe_payment_method_id = coalesce(nullif(p_payment_method, ''), stripe_payment_method_id)
   where client_id = p_client
     and status = 'unpaid';

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, status,
    stripe_payment_intent_id, stripe_payment_method_id,
    related_at, description, source_ref
  ) values (
    p_client, 'payment', p_amount_cents, p_amount_cents, 'posted',
    nullif(p_payment_intent, ''), nullif(p_payment_method, ''),
    now(), 'Balance payment',
    case when nullif(p_payment_intent, '') is null then null else 'pi-paid:' || p_payment_intent end
  )
  on conflict do nothing;

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) + p_amount_cents
   where profile_id = p_client
  returning balance_cents into new_balance;

  return coalesce(new_balance, 0);
end;
$$;

revoke all on function public.apply_balance_payment(uuid, integer, text, text) from public, anon, authenticated;
grant execute on function public.apply_balance_payment(uuid, integer, text, text) to service_role;

create or replace function public.waive_client_balance(p_client uuid)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  old_balance integer;
  new_balance integer;
  waived integer;
begin
  if public.current_user_role() is distinct from 'owner' then
    raise exception 'Only the owner can waive a balance.';
  end if;
  select coalesce(balance_cents, 0) into old_balance
  from public.clients where profile_id = p_client;
  waived := greatest(-coalesce(old_balance, 0), 0);
  update public.client_balance_ledger
     set status = 'waived',
         waived_by = auth.uid(),
         waived_at = now()
   where client_id = p_client
     and status = 'unpaid';
  if waived > 0 then
    insert into public.client_balance_ledger (
      client_id, fee_type, amount_cents, delta_cents, created_by,
      status, related_at, description
    ) values (
      p_client, 'waive', waived, waived, auth.uid(),
      'posted', now(), 'Waived balance'
    );
  end if;
  update public.clients
     set balance_cents = greatest(coalesce(balance_cents, 0), 0)
   where profile_id = p_client
  returning balance_cents into new_balance;
  return coalesce(new_balance, 0);
end;
$$;

revoke all on function public.waive_client_balance(uuid) from public, anon;
grant execute on function public.waive_client_balance(uuid) to authenticated;

create or replace function public.set_client_balance(p_client uuid, p_cents integer)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  old_balance integer;
  v integer;
  gap integer;
begin
  if public.current_user_role() is distinct from 'owner' then
    raise exception 'Only the owner can change a balance.';
  end if;
  select coalesce(balance_cents, 0) into old_balance
  from public.clients where profile_id = p_client;
  if not found then
    return null;
  end if;
  gap := p_cents - coalesce(old_balance, 0);
  if gap <> 0 then
    insert into public.client_balance_ledger (
      client_id, fee_type, amount_cents, delta_cents, created_by,
      status, related_at, description
    ) values (
      p_client,
      case when gap > 0 then 'credit' else 'adjustment' end,
      gap,
      gap,
      auth.uid(),
      'posted',
      now(),
      case when gap > 0 then 'Manual credit' else 'Manual adjustment' end
    );
  end if;
  update public.clients
     set balance_cents = p_cents
   where profile_id = p_client
  returning balance_cents into v;
  return v;
end;
$$;

revoke all on function public.set_client_balance(uuid, integer) from public, anon;
grant execute on function public.set_client_balance(uuid, integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Safety net: if a writer changes the balance without a ledger row,
--    record the gap so the breakdown still adds up.
-- ---------------------------------------------------------------------------

create or replace function public.clients_fill_balance_ledger_gap()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  ledger_sum integer;
  gap integer;
begin
  if new.balance_cents is not distinct from old.balance_cents then
    return new;
  end if;
  select coalesce(sum(delta_cents), 0) into ledger_sum
  from public.client_balance_ledger
  where client_id = new.profile_id;
  gap := coalesce(new.balance_cents, 0) - ledger_sum;
  if gap = 0 then
    return new;
  end if;
  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, created_by,
    status, related_at, description
  ) values (
    new.profile_id,
    case when gap > 0 then 'credit' else 'adjustment' end,
    gap,
    gap,
    auth.uid(),
    'posted',
    now(),
    'Balance change'
  );
  return new;
end;
$$;

drop trigger if exists trg_clients_fill_balance_ledger_gap on public.clients;
create trigger trg_clients_fill_balance_ledger_gap
  after update of balance_cents on public.clients
  for each row
  execute function public.clients_fill_balance_ledger_gap();

-- ---------------------------------------------------------------------------
-- 4. Read path. Coach name only — never a legal name.
--    Any coach, the owner, or the client themselves. No primary_trainer_id.
-- ---------------------------------------------------------------------------

create or replace function public.client_balance_breakdown_for(p_client uuid)
returns table (
  id uuid,
  fee_type text,
  amount_cents integer,
  delta_cents integer,
  booking_id uuid,
  plan_id text,
  plan_name text,
  session_label text,
  related_at timestamptz,
  description text,
  created_by uuid,
  created_by_coach_name text,
  status text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path to 'public'
as $$
  select
    l.id,
    l.fee_type,
    l.delta_cents as amount_cents,
    l.delta_cents,
    l.booking_id,
    coalesce(l.plan_id, nullif(b.plan_id, '')) as plan_id,
    coalesce(l.plan_name, nullif(mp.data->>'name', '')) as plan_name,
    coalesce(l.session_label, nullif(b.session_type, '')) as session_label,
    coalesce(l.related_at, (b.date::timestamp at time zone 'America/Los_Angeles'), l.created_at) as related_at,
    l.description,
    l.created_by,
    t.coach_name as created_by_coach_name,
    l.status,
    l.created_at
  from public.client_balance_ledger l
  left join public.bookings b on b.id = l.booking_id
  left join public.membership_plans mp on mp.id = coalesce(l.plan_id, nullif(b.plan_id, ''))
  left join public.trainers t on t.profile_id = l.created_by
  where l.client_id = p_client
    and coalesce(l.delta_cents, 0) <> 0
    and l.fee_type not in ('membership_failed', 'package_failed')
    and (
      l.client_id = (select auth.uid())
      or public.is_owner()
      or public.current_user_role() = 'coach'
    )
  order by coalesce(l.related_at, l.created_at), l.id;
$$;

revoke all on function public.client_balance_breakdown_for(uuid) from public, anon;
grant execute on function public.client_balance_breakdown_for(uuid) to authenticated, service_role;

comment on function public.client_balance_breakdown_for(uuid) is
  'Items that add up to a client''s account balance. created_by_coach_name is trainers.coach_name only; legal names are never returned.';
