-- Do not apply this to the live database until the owner says so.
-- Take a backup first. This does not call Stripe and does not charge anyone.
-- It does not change automatic late-cancel or no-show fees.
--
-- A staff fee sent to a saved US bank account stays "processing" for a few
-- business days. This row remembers that PaymentIntent so the webhook can
-- mark the fee paid when the bank accepts it, or put it on the client's
-- balance when the bank declines. It does not store an account number,
-- routing number, last 4, bank name, email, phone, or address.
--
-- Signed-in users do not read this table. Default privileges on this
-- database grant anon and authenticated extra rights on a new table,
-- including MAINTAIN. Those are revoked below, from public as well as
-- anon and authenticated. There is no policy: with row security on and
-- no policy, those roles cannot see a row even if a grant is added later
-- by mistake. service_role (charge-client and the webhook) bypasses row
-- security.

create table if not exists public.fee_bank_charges (
  payment_intent_id text primary key,
  client_id uuid not null references public.profiles (id) on delete cascade,
  fee_kind text not null,
  amount_cents integer not null,
  payment_method_id text,
  ledger_id uuid,
  status text not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  settled_at timestamptz,
  constraint fee_bank_charges_intent_len check (char_length(payment_intent_id) between 1 and 255),
  constraint fee_bank_charges_kind check (fee_kind in ('late', 'close', 'noshow')),
  constraint fee_bank_charges_amount check (amount_cents > 0),
  constraint fee_bank_charges_status check (status in ('processing', 'succeeded', 'failed')),
  constraint fee_bank_charges_method_len check (
    payment_method_id is null or char_length(payment_method_id) between 1 and 255
  )
);

comment on table public.fee_bank_charges is
  'A staff fee sent to a saved US bank account. No account number, last 4, email, phone, or address is stored here.';

create unique index if not exists fee_bank_charges_one_open_ledger
  on public.fee_bank_charges (ledger_id)
  where ledger_id is not null and status = 'processing';

create index if not exists fee_bank_charges_client_processing_idx
  on public.fee_bank_charges (client_id)
  where status = 'processing';

alter table public.fee_bank_charges enable row level security;

revoke all on table public.fee_bank_charges from public, anon, authenticated;
revoke maintain on table public.fee_bank_charges from public, anon, authenticated;
grant all on table public.fee_bank_charges to service_role;

-- One transaction marks the bank fee finished and writes the fee record.
-- A second caller waits on the row lock, sees the finished status, and
-- does not write it again. processing is not a finished status.
create or replace function public.complete_staff_bank_fee(
  p_intent text,
  p_status text,
  p_client uuid,
  p_kind text,
  p_amount_cents integer,
  p_payment_method text,
  p_ledger uuid,
  p_created_by uuid
)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  row public.fee_bank_charges%rowtype;
  v_ledger uuid;
  v_name text;
  v_type text;
  v_desc text;
  v_recorded jsonb;
  v_balance integer;
  v_existed boolean;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Only the server can record a bank fee.';
  end if;
  if p_status not in ('succeeded', 'failed') then
    raise exception 'That status is not a finished bank fee.';
  end if;
  if p_client is null or p_kind not in ('late', 'close', 'noshow') then
    raise exception 'That fee charge could not be recorded.';
  end if;
  if p_amount_cents is null or p_amount_cents <= 0 then
    raise exception 'The fee amount is missing.';
  end if;
  if p_intent is null or char_length(p_intent) < 1 or char_length(p_intent) > 255 then
    raise exception 'That payment could not be recorded.';
  end if;

  insert into public.fee_bank_charges (
    payment_intent_id, client_id, fee_kind, amount_cents, payment_method_id,
    ledger_id, status, created_by
  ) values (
    p_intent, p_client, p_kind, p_amount_cents, nullif(p_payment_method, ''),
    p_ledger, 'processing', p_created_by
  )
  on conflict (payment_intent_id) do nothing;

  select * into row
  from public.fee_bank_charges
  where payment_intent_id = p_intent
  for update;

  if not found then
    raise exception 'That fee charge could not be recorded.';
  end if;

  if row.client_id is distinct from p_client
     or row.fee_kind is distinct from p_kind
     or row.amount_cents is distinct from p_amount_cents then
    raise exception 'The fee charge does not match.';
  end if;

  v_ledger := coalesce(row.ledger_id, p_ledger);

  if row.status = 'succeeded' and p_status = 'failed' then
    return jsonb_build_object('outcome', 'ignored', 'notify', false, 'charged', true, 'balanceRecorded', false);
  end if;
  if row.status = 'failed' and p_status = 'succeeded' then
    return jsonb_build_object('outcome', 'ignored', 'notify', false, 'charged', false, 'balanceRecorded', true);
  end if;

  if row.status = 'processing' then
    update public.fee_bank_charges
       set status = p_status,
           settled_at = now(),
           ledger_id = v_ledger
     where payment_intent_id = p_intent;
  end if;

  if p_status = 'succeeded' and row.status in ('processing', 'succeeded') then
    select coalesce(name, '') into v_name from public.profiles where id = p_client;
    v_type := case when p_kind = 'late' then 'late' else 'noshow' end;
    v_desc := case p_kind
      when 'close' then 'Short-notice cancellation fee'
      when 'noshow' then 'No-show fee'
      else 'Late cancellation fee' end;
    if not exists (
      select 1 from public.charges where stripe_payment_intent_id = p_intent
    ) then
      insert into public.charges (
        client_id, client_name, type, date, at, amount, category, description,
        trainer_id, payment_method_id, stripe_payment_intent_id
      ) values (
        p_client, coalesce(v_name, ''), v_type,
        (now() at time zone 'utc')::date,
        to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        p_amount_cents::numeric / 100, 'fee', v_desc, row.created_by,
        nullif(p_payment_method, ''), p_intent
      );
    end if;
    if v_ledger is not null then
      perform public.settle_ledger_paid(v_ledger, p_intent, nullif(p_payment_method, ''));
    end if;
    return jsonb_build_object(
      'outcome', 'paid',
      'notify', row.status = 'processing',
      'charged', true,
      'balanceRecorded', false,
      'amountCents', p_amount_cents
    );
  end if;

  if p_status = 'failed' and row.status in ('processing', 'failed') then
    if v_ledger is not null then
      select coalesce(balance_cents, 0) into v_balance
      from public.clients where profile_id = p_client;
      return jsonb_build_object(
        'outcome', 'failed',
        'notify', false,
        'charged', false,
        'balanceRecorded', true,
        'alreadyRecorded', true,
        'ledgerId', v_ledger,
        'balanceCents', coalesce(v_balance, 0),
        'amountCents', p_amount_cents
      );
    end if;

    select exists (
      select 1 from public.client_balance_ledger
      where stripe_payment_intent_id = p_intent
        and status = 'unpaid'
    ) into v_existed;

    if v_existed then
      select coalesce(balance_cents, 0) into v_balance
      from public.clients where profile_id = p_client;
      return jsonb_build_object(
        'outcome', 'failed',
        'notify', false,
        'charged', false,
        'balanceRecorded', true,
        'alreadyRecorded', true,
        'balanceCents', coalesce(v_balance, 0),
        'amountCents', p_amount_cents
      );
    end if;

    v_recorded := public.record_unpaid_fee(
      p_client, p_kind, p_amount_cents, null, row.created_by, p_intent, nullif(p_payment_method, '')
    );
    if nullif(v_recorded->>'ledgerId', '') is not null then
      update public.fee_bank_charges
         set ledger_id = (v_recorded->>'ledgerId')::uuid
       where payment_intent_id = p_intent
         and ledger_id is null;
    end if;
    return jsonb_build_object(
      'outcome', 'failed',
      'notify', row.status = 'processing' and coalesce((v_recorded->>'alreadyRecorded')::boolean, false) = false,
      'charged', false,
      'balanceRecorded', true,
      'alreadyRecorded', coalesce((v_recorded->>'alreadyRecorded')::boolean, false),
      'ledgerId', nullif(v_recorded->>'ledgerId', ''),
      'balanceCents', v_recorded->'balanceCents',
      'amountCents', p_amount_cents
    );
  end if;

  return jsonb_build_object('outcome', 'ignored', 'notify', false, 'charged', false, 'balanceRecorded', false);
end;
$$;

revoke all on function public.complete_staff_bank_fee(text, text, uuid, text, integer, text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.complete_staff_bank_fee(text, text, uuid, text, integer, text, uuid, uuid) to service_role;

notify pgrst, 'reload schema';
