-- Cash payments recorded at the desk.
--
-- Do not apply this to the live database until go-live. Safe to run more
-- than once. It does not call Stripe and does not change anyone's plan
-- by itself.
--
-- charges.payment_method is how a row was paid: card, bank, cash, or comp.
-- Older rows stay null. Cash is money handed over, not a Stripe charge.
-- Comp is a free giveaway and stays at $0.
-- recorded_by is the staff user id. It is not a contact detail.
-- idempotency_key stops the same cash payment from being written twice.
--
-- cash_purchase_receipts is the lock for that key. Signed-in users do not
-- read it. The app shows the charge, which they can already read when it
-- is theirs. Default privileges on this database grant anon and
-- authenticated extra rights on a new table, including MAINTAIN. Those
-- are revoked below. Row security is on and there is no policy, so a
-- later grant still shows them nothing. service_role (the record-cash
-- function) bypasses row security.

alter table public.charges
  add column if not exists payment_method text;

alter table public.charges
  drop constraint if exists charges_payment_method_check;

alter table public.charges
  add constraint charges_payment_method_check
  check (payment_method is null or payment_method in ('card', 'bank', 'cash', 'comp'));

alter table public.charges
  add column if not exists recorded_by uuid references public.profiles (id) on delete set null;

alter table public.charges
  add column if not exists idempotency_key text;

alter table public.charges
  drop constraint if exists charges_idempotency_key_len;

alter table public.charges
  add constraint charges_idempotency_key_len
  check (idempotency_key is null or char_length(idempotency_key) between 8 and 80);

create unique index if not exists charges_idempotency_key_uidx
  on public.charges (idempotency_key)
  where idempotency_key is not null;

comment on column public.charges.payment_method is
  'card, bank, cash, or comp. Null on older rows. Cash was handed over at the desk. Comp was given free and is $0.';

comment on column public.charges.recorded_by is
  'Staff user who recorded a cash payment. An id only. No contact details.';

comment on column public.charges.idempotency_key is
  'Stops one cash payment from being recorded twice.';

create table if not exists public.cash_purchase_receipts (
  idempotency_key text primary key,
  client_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text,
  amount_cents integer not null,
  recorded_by uuid not null,
  granted boolean not null default false,
  charge_id uuid,
  result jsonb,
  created_at timestamptz not null default now(),
  constraint cash_purchase_receipts_key_len check (char_length(idempotency_key) between 8 and 80),
  constraint cash_purchase_receipts_amount check (amount_cents > 0)
);

comment on table public.cash_purchase_receipts is
  'One row per cash payment attempt, keyed so a retry cannot grant the plan twice. No contact details.';

alter table public.cash_purchase_receipts enable row level security;

revoke all on table public.cash_purchase_receipts from public, anon, authenticated;
revoke maintain on table public.cash_purchase_receipts from anon, authenticated;
grant all on table public.cash_purchase_receipts to service_role;

-- A cash membership that has come due cannot be booked until it is paid
-- again. The check reads the plan entry only. It does not read contact
-- columns or which coach a client is assigned to.
create or replace function public.reject_lapsed_cash_membership()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  due text;
  today date := (timezone('America/Los_Angeles', now()))::date;
begin
  if new.plan_id is null or new.plan_id like 'single:%' then
    return new;
  end if;
  select e->>'renewalDueOn' into due
  from public.clients c
  cross join lateral jsonb_array_elements(coalesce(c.plans, '[]'::jsonb)) e
  where c.profile_id = new.client_id
    and e->>'planId' = new.plan_id
    and coalesce(e->>'status', '') = 'active'
    and e->>'paymentMethod' = 'cash'
  limit 1;
  if due is not null and btrim(due) <> '' and due::date <= today then
    raise exception 'This membership is unpaid. Record the cash, or have them pay in the app, before booking.';
  end if;
  return new;
end;
$$;

revoke all on function public.reject_lapsed_cash_membership() from public, anon, authenticated;

drop trigger if exists trg_reject_lapsed_cash_membership on public.bookings;
create trigger trg_reject_lapsed_cash_membership
  before insert on public.bookings
  for each row
  execute function public.reject_lapsed_cash_membership();

-- A cash single session is paid, same as a card single session: it counts
-- toward coach pay and it is not the one free add. Replaces the previous
-- body of book_single_session. service_role is the only caller.
create or replace function public.book_single_session(
  p_credit_id uuid,
  p_trainer_id uuid,
  p_date date,
  p_slot integer,
  p_session_type text,
  p_discipline text,
  p_location_name text
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  c public.single_session_credits%rowtype;
  new_id uuid := gen_random_uuid();
  creator_role text;
  week_start date;
  used_count integer;
  pay_it boolean := true;
  owed integer := 0;
  grace_used boolean := false;
  eff_actor_id uuid;
  eff_actor_role text;
  bal_check record;
  should_consume_grace boolean := false;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_trainer_id::text || p_date::text || p_slot::text, 0));
  select * into c from public.single_session_credits where id = p_credit_id for update;
  if not found then return jsonb_build_object('status', 'error', 'message', 'Credit not found.'); end if;
  if c.status = 'refunded' then return jsonb_build_object('status', 'error', 'message', 'This session was refunded.'); end if;
  if c.booking_id is not null then
    return jsonb_build_object('status', 'booked', 'booking_id', c.booking_id);
  end if;

  if c.source not in ('purchase', 'staff_charge', 'staff_cash') then
    select coalesce(cl.balance_cents, 0), coalesce(cl.grace_booking_used, false)
      into owed, grace_used
    from public.clients cl
    where cl.profile_id = c.client_id
    for update;

    if not found then
      owed := 0;
      grace_used := false;
    end if;

    if auth.uid() is not null then
      eff_actor_id := auth.uid();
      eff_actor_role := public.current_user_role();
    elsif c.source = 'staff_free' and c.created_by is not null then
      select p.role into creator_role from public.profiles p where p.id = c.created_by;
      eff_actor_id := c.created_by;
      eff_actor_role := creator_role;
    else
      eff_actor_id := c.client_id;
      eff_actor_role := 'client';
    end if;

    select * into bal_check
    from public.unpaid_balance_rule(owed, grace_used, c.client_id, eff_actor_id, eff_actor_role, 'booking');

    if not bal_check.allowed then
      return jsonb_build_object(
        'status', 'error',
        'code', bal_check.code,
        'message', bal_check.code || ': ' || bal_check.message
      );
    end if;
    should_consume_grace := coalesce(bal_check.consume_grace, false);
  end if;

  if c.source = 'staff_free' then
    pay_it := false;
    select role into creator_role from public.profiles where id = c.created_by;
    if creator_role is distinct from 'owner' then
      week_start := date_trunc('week', timezone('America/Los_Angeles', now()))::date;
      select count(*) into used_count
      from public.single_session_credits sc
      join public.bookings b on b.plan_id = 'single:' || sc.id::text
      where sc.source = 'staff_free'
        and sc.created_by = c.created_by
        and sc.id <> c.id
        and sc.purchased_at >= (week_start::timestamp at time zone 'America/Los_Angeles')
        and sc.purchased_at < ((week_start + 7)::timestamp at time zone 'America/Los_Angeles');
      if used_count >= 1 then
        return jsonb_build_object(
          'status', 'error',
          'code', 'FREE_ADD_LIMIT',
          'message', 'This coach already used the one free session add for this week. Ask the owner to approve another.'
        );
      end if;
    end if;
  end if;

  begin
    insert into public.bookings (
      id, client_id, trainer_id, date, slot_min, session_type, discipline, location, plan_id, counts_toward_pay
    )
    values (
      new_id, c.client_id, p_trainer_id, p_date, p_slot, p_session_type, p_discipline,
      case when p_location_name is null or p_location_name = '' then null else jsonb_build_object('name', p_location_name) end,
      'single:' || p_credit_id::text,
      pay_it
    );
  exception
    when others then
      if sqlerrm like '%BALANCE_GRACE_USED%' or sqlerrm like '%BALANCE_DUE%' then
        return jsonb_build_object('status', 'error', 'code', case when sqlerrm like '%BALANCE_GRACE_USED%' then 'BALANCE_GRACE_USED' else 'BALANCE_DUE' end, 'message', sqlerrm);
      end if;
      if sqlerrm like '%capacity%' or sqlerrm like '%overlaps%' or sqlerrm like '%restricted%' or sqlerrm like '%unpaid%' then
        return jsonb_build_object('status', 'full', 'message', sqlerrm);
      end if;
      return jsonb_build_object('status', 'error', 'message', sqlerrm);
  end;

  if should_consume_grace then
    perform set_config('app.allow_grace', '1', true);
    update public.clients
       set grace_booking_used = true
     where profile_id = c.client_id
       and coalesce(balance_cents, 0) < 0
       and grace_booking_used = false;
  end if;

  return jsonb_build_object('status', 'booked', 'booking_id', new_id);
end;
$function$;

revoke all on function public.book_single_session(uuid, uuid, date, integer, text, text, text) from public, anon, authenticated;
grant execute on function public.book_single_session(uuid, uuid, date, integer, text, text, text) to service_role;

notify pgrst, 'reload schema';
