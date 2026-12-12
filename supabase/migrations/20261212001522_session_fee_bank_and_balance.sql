-- Do not apply this to the live database until the owner says so.
-- Take a backup first. This does not call Stripe and does not charge anyone.
-- It does not change a subscription price, a freeze, or an old fee.
--
-- 1. The fee clock reads each saved scheduling key on its own. A missing
--    key keeps its default (12 hours, $15, 4 hours, $25). A missing
--    short-notice window no longer throws away the other saved keys.
-- 2. A bank debit of an existing balance can be remembered while it
--    processes, so a second collect is refused and the balance is credited
--    once when the bank accepts it.
-- 3. Account credit (a positive balance) can be applied to one invoice or
--    one purchase, once.
-- 4. When the balance is no longer negative, stale Outstanding balance
--    notices are dismissed.

-- ---------------------------------------------------------------------------
-- Fee clock
-- ---------------------------------------------------------------------------

create or replace function public.session_fee_clock(p_starts timestamptz, p_at timestamptz)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $$
declare
  hours numeric;
  late_hours integer := 12;
  close_hours integer := 4;
  late_cents integer := 1500;
  close_cents integer := 2500;
  sched jsonb;
  raw text;
begin
  select data -> 'scheduling' into sched
  from public.platform_settings
  where id = 'global';

  -- Each key is optional. A blank or non-numeric value keeps that default.
  if sched is not null then
    if sched ? 'lateCancellationHours' then
      raw := sched ->> 'lateCancellationHours';
      if raw ~ '^[0-9]+$' then
        late_hours := raw::integer;
      end if;
    end if;
    if sched ? 'noShowCancelHours' then
      raw := sched ->> 'noShowCancelHours';
      if raw ~ '^[0-9]+$' then
        close_hours := raw::integer;
      end if;
    end if;
    if sched ? 'lateCancellationFeeCents' then
      raw := sched ->> 'lateCancellationFeeCents';
      if raw ~ '^[0-9]+$' then
        late_cents := raw::integer;
      end if;
    end if;
    if sched ? 'noShowFeeCents' then
      raw := sched ->> 'noShowFeeCents';
      if raw ~ '^[0-9]+$' then
        close_cents := raw::integer;
      end if;
    end if;
  end if;

  hours := extract(epoch from (p_starts - p_at)) / 3600.0;
  if hours >= late_hours then
    return jsonb_build_object('cents', 0, 'kind', 'free');
  elsif hours >= close_hours then
    return jsonb_build_object('cents', late_cents, 'kind', 'late');
  end if;
  return jsonb_build_object('cents', close_cents, 'kind', 'close');
end;
$$;

revoke all on function public.session_fee_clock(timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.session_fee_clock(timestamptz, timestamptz) to service_role;

-- attendance_fee_for and attendance_fee_quote call this clock for a late
-- cancel marked before the start. They do not need their own copy of the
-- settings read.

-- ---------------------------------------------------------------------------
-- Coach sentence after the charge is tried
-- ---------------------------------------------------------------------------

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
    elsif p_kind = 'close' then
      body := 'A ' || money || ' short-notice fee was added for ' || who || '. The session is back on their plan.';
    else
      body := 'A ' || money || ' late cancellation fee was added for ' || who || '. The session is back on their plan.';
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

-- Written after the card or bank is tried, so the dashboard can say whether
-- the fee was charged, is still with the bank, or was added to the balance.
create or replace function public.record_session_fee_result(
  p_booking uuid,
  p_outcome text,
  p_cents integer,
  p_kind text
)
returns text
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  b record;
  who text;
  label text;
  money text;
  back text;
  body text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a fee note.';
  end if;
  if p_booking is null or p_outcome not in ('charged', 'processing', 'balance') then
    return null;
  end if;
  if p_kind not in ('late', 'close', 'noshow') or coalesce(p_cents, 0) <= 0 then
    return null;
  end if;

  select client_id, trainer_id into b from public.bookings where id = p_booking;
  who := public.client_fee_first_name(b.client_id);
  label := case p_kind
    when 'close' then 'short-notice fee'
    when 'noshow' then 'no-show fee'
    else 'late cancellation fee' end;
  money := '$' || to_char(p_cents / 100.0, 'FM999990.00');
  back := case when p_kind = 'noshow' then '' else ' The session is back on their plan.' end;

  if p_outcome = 'processing' then
    body := 'A ' || money || ' ' || label || ' is processing from the bank for ' || who || '.'
      || back || ' Bank payment processing, usually 3 to 5 business days.';
  elsif p_outcome = 'balance' then
    body := 'A ' || money || ' ' || label || ' was added to the balance for ' || who
      || ' because the charge didn''t go through.' || back;
  else
    body := 'A ' || money || ' ' || label || ' was charged for ' || who || '.' || back;
  end if;

  return public.write_coach_fee_note(p_booking, b.client_id, b.trainer_id, 'added', body);
end;
$$;

revoke all on function public.record_session_fee_result(uuid, text, integer, text) from public, anon, authenticated;
grant execute on function public.record_session_fee_result(uuid, text, integer, text) to service_role;

-- ---------------------------------------------------------------------------
-- One balance collection in flight per client
-- ---------------------------------------------------------------------------

create table if not exists public.balance_collections (
  id uuid primary key default gen_random_uuid(),
  payment_intent_id text,
  client_id uuid not null references public.profiles (id) on delete cascade,
  amount_cents integer not null,
  status text not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  settled_at timestamptz,
  constraint balance_collections_amount check (amount_cents > 0),
  constraint balance_collections_status check (status in ('processing', 'succeeded', 'failed')),
  constraint balance_collections_intent_len check (
    payment_intent_id is null or char_length(payment_intent_id) between 1 and 255
  )
);

comment on table public.balance_collections is
  'A payment of an existing balance while it is still processing. No account number, last 4, email, phone, or address is stored here.';

create unique index if not exists balance_collections_intent_uidx
  on public.balance_collections (payment_intent_id)
  where payment_intent_id is not null;

create unique index if not exists balance_collections_one_processing
  on public.balance_collections (client_id)
  where status = 'processing';

alter table public.balance_collections enable row level security;

revoke all on table public.balance_collections from public, anon, authenticated;
revoke maintain on table public.balance_collections from public, anon, authenticated;
grant all on table public.balance_collections to service_role;

-- Holds the client row, refuses a second collect while one is processing,
-- and returns the new row id. A hold that never received a PaymentIntent
-- and is older than 15 minutes is closed so it cannot block the next try.
create or replace function public.start_balance_collection(
  p_client uuid,
  p_amount integer,
  p_created_by uuid
)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  existing uuid;
  new_id uuid;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can collect a balance.';
  end if;
  if p_client is null then
    raise exception 'Choose a client.';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Nothing is owed.';
  end if;

  perform 1 from public.clients where profile_id = p_client for update;
  if not found then
    raise exception 'That client was not found.';
  end if;

  update public.balance_collections
     set status = 'failed',
         settled_at = now()
   where client_id = p_client
     and status = 'processing'
     and payment_intent_id is null
     and created_at < now() - interval '15 minutes';

  select id into existing
  from public.balance_collections
  where client_id = p_client
    and status = 'processing'
  limit 1;
  if existing is not null then
    return null;
  end if;

  insert into public.balance_collections (client_id, amount_cents, status, created_by)
  values (p_client, p_amount, 'processing', p_created_by)
  returning id into new_id;
  return new_id;
end;
$$;

revoke all on function public.start_balance_collection(uuid, integer, uuid) from public, anon, authenticated;
grant execute on function public.start_balance_collection(uuid, integer, uuid) to service_role;

-- ---------------------------------------------------------------------------
-- Balance payment, once per PaymentIntent
-- ---------------------------------------------------------------------------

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
  intent text := nullif(btrim(coalesce(p_payment_intent, '')), '');
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can apply a balance payment.';
  end if;
  if p_client is null then
    raise exception 'Choose a client.';
  end if;
  if p_amount_cents is null or p_amount_cents <= 0 then
    raise exception 'Nothing was paid.';
  end if;

  perform 1 from public.clients where profile_id = p_client for update;
  if not found then
    raise exception 'That client was not found.';
  end if;

  if intent is not null and exists (
    select 1 from public.client_balance_ledger
    where client_id = p_client
      and source_ref = 'pi-paid:' || intent
  ) then
    select coalesce(balance_cents, 0) into new_balance
    from public.clients where profile_id = p_client;
    return coalesce(new_balance, 0);
  end if;

  update public.client_balance_ledger
     set status = 'paid',
         paid_at = now(),
         stripe_payment_intent_id = coalesce(intent, stripe_payment_intent_id),
         stripe_payment_method_id = coalesce(nullif(p_payment_method, ''), stripe_payment_method_id)
   where client_id = p_client
     and status = 'unpaid';

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, status,
    stripe_payment_intent_id, stripe_payment_method_id,
    related_at, description, source_ref
  ) values (
    p_client, 'payment', p_amount_cents, p_amount_cents, 'posted',
    intent, nullif(p_payment_method, ''),
    now(), 'Balance payment',
    case when intent is null then null else 'pi-paid:' || intent end
  );

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) + p_amount_cents
   where profile_id = p_client
  returning balance_cents into new_balance;

  return coalesce(new_balance, 0);
end;
$$;

revoke all on function public.apply_balance_payment(uuid, integer, text, text) from public, anon, authenticated;
grant execute on function public.apply_balance_payment(uuid, integer, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- Account credit, once per invoice or purchase
-- ---------------------------------------------------------------------------

create or replace function public.apply_account_credit(
  p_client uuid,
  p_max_cents integer,
  p_source text,
  p_note text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  source text := nullif(btrim(coalesce(p_source, '')), '');
  available integer;
  take integer;
  existing integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can apply account credit.';
  end if;
  if p_client is null or source is null then
    raise exception 'That credit could not be applied.';
  end if;
  if char_length(source) > 200 then
    raise exception 'That credit could not be applied.';
  end if;

  perform 1 from public.clients where profile_id = p_client for update;
  if not found then
    raise exception 'That client was not found.';
  end if;

  select abs(delta_cents) into existing
  from public.client_balance_ledger
  where client_id = p_client
    and source_ref = source
  limit 1;
  if existing is not null then
    return jsonb_build_object('cents', existing, 'already', true);
  end if;

  select greatest(coalesce(balance_cents, 0), 0) into available
  from public.clients where profile_id = p_client;
  take := least(coalesce(available, 0), greatest(coalesce(p_max_cents, 0), 0));
  if take <= 0 then
    return jsonb_build_object('cents', 0, 'already', false);
  end if;

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, status,
    related_at, description, source_ref
  ) values (
    p_client, 'adjustment', -take, -take, 'posted',
    now(), coalesce(nullif(btrim(coalesce(p_note, '')), ''), 'Account credit'),
    source
  );

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) - take
   where profile_id = p_client;

  return jsonb_build_object('cents', take, 'already', false);
end;
$$;

revoke all on function public.apply_account_credit(uuid, integer, text, text) from public, anon, authenticated;
grant execute on function public.apply_account_credit(uuid, integer, text, text) to service_role;

create or replace function public.release_account_credit(
  p_client uuid,
  p_source text
)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  source text := nullif(btrim(coalesce(p_source, '')), '');
  release_ref text;
  give integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can return account credit.';
  end if;
  if p_client is null or source is null then
    return 0;
  end if;
  release_ref := 'release:' || source;
  if char_length(release_ref) > 200 then
    return 0;
  end if;

  perform 1 from public.clients where profile_id = p_client for update;
  if not found then
    return 0;
  end if;

  if exists (
    select 1 from public.client_balance_ledger
    where client_id = p_client and source_ref = release_ref
  ) then
    return 0;
  end if;

  select abs(delta_cents) into give
  from public.client_balance_ledger
  where client_id = p_client
    and source_ref = source
    and fee_type = 'adjustment'
    and delta_cents < 0
  limit 1;
  if give is null or give <= 0 then
    return 0;
  end if;

  insert into public.client_balance_ledger (
    client_id, fee_type, amount_cents, delta_cents, status,
    related_at, description, source_ref
  ) values (
    p_client, 'adjustment', give, give, 'posted',
    now(), 'Account credit returned', release_ref
  );

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) + give
   where profile_id = p_client;

  return give;
end;
$$;

revoke all on function public.release_account_credit(uuid, text) from public, anon, authenticated;
grant execute on function public.release_account_credit(uuid, text) to service_role;

-- ---------------------------------------------------------------------------
-- Dismiss Outstanding balance notices once nothing is owed
-- ---------------------------------------------------------------------------

create or replace function public.dismiss_settled_balance_notices()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if coalesce(new.balance_cents, 0) >= 0
     and coalesce(old.balance_cents, 0) < 0 then
    update public.client_notices
       set dismissed_at = now()
     where client_id = new.profile_id
       and kind = 'balance_due'
       and title = 'Outstanding balance'
       and dismissed_at is null;
  end if;
  return new;
end;
$$;

revoke all on function public.dismiss_settled_balance_notices() from public, anon, authenticated;

drop trigger if exists dismiss_settled_balance_notices on public.clients;
create trigger dismiss_settled_balance_notices
  after update of balance_cents on public.clients
  for each row execute function public.dismiss_settled_balance_notices();

-- People who already do not owe keep any old notice closed. This does not
-- change a balance and does not touch anyone who still owes.
update public.client_notices n
   set dismissed_at = now()
  from public.clients c
 where n.client_id = c.profile_id
   and n.kind = 'balance_due'
   and n.title = 'Outstanding balance'
   and n.dismissed_at is null
   and coalesce(c.balance_cents, 0) >= 0;

notify pgrst, 'reload schema';
