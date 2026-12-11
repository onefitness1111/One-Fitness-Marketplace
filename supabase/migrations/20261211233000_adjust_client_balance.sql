-- Adjust a client's balance by adding an amount, instead of replacing it.
--
-- The owner's Adjust balance dialog sends only the change (the amount
-- they typed, as owes or as credit). This function adds that change to
-- the balance already stored. It locks the client's row, writes the
-- history line, then adds in one update:
--
--   balance_cents = balance_cents + change
--
-- Two saves at the same time both count. Neither one overwrites the other.
-- The phone does not read the balance and write a new total.
--
-- A negative change means the client owes more. A positive change is
-- credit. Credit that passes zero is credit on the account. While the
-- balance stays below zero, booking stays closed, the same as today.
--
-- Fees, card charges, bank payments, waives, and webhooks are not in
-- this file. set_client_balance still sets an exact total for anything
-- that already calls it.
--
-- The history row stores the change, the person who saved it, and the
-- note if they typed one. Only the owner can run this. Signed-in users
-- cannot write the history table themselves, so this function runs with
-- the owner's check inside it, the same way set_client_balance does.
--
-- Do not apply this file to the live database until the owner says so.
-- Take a backup first. Running it again replaces this function only.

create or replace function public.adjust_client_balance(
  p_client uuid,
  p_delta_cents integer,
  p_note text default null
)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_note text;
  v integer;
begin
  if public.current_user_role() is distinct from 'owner' then
    raise exception 'Only the owner can change a balance.';
  end if;
  if p_client is null then
    raise exception 'Choose a client.';
  end if;
  if p_delta_cents is null or p_delta_cents = 0 then
    raise exception 'Enter an amount greater than zero.';
  end if;

  v_note := nullif(btrim(coalesce(p_note, '')), '');
  if v_note is not null and char_length(v_note) > 200 then
    raise exception 'Keep the note under 200 characters.';
  end if;

  -- Hold the row so the next save waits, then adds to the result of this one.
  perform 1
  from public.clients
  where profile_id = p_client
  for update;
  if not found then
    raise exception 'That client was not found.';
  end if;

  -- History first, then the balance. The safety net that fills a missing
  -- history row sees this line already, so it does not write the same
  -- change a second time.
  insert into public.client_balance_ledger (
    client_id,
    fee_type,
    amount_cents,
    delta_cents,
    created_by,
    status,
    related_at,
    description
  ) values (
    p_client,
    case when p_delta_cents > 0 then 'credit' else 'adjustment' end,
    p_delta_cents,
    p_delta_cents,
    auth.uid(),
    'posted',
    now(),
    coalesce(v_note, case when p_delta_cents > 0 then 'Manual credit' else 'Manual adjustment' end)
  );

  update public.clients
     set balance_cents = coalesce(balance_cents, 0) + p_delta_cents
   where profile_id = p_client
  returning balance_cents into v;

  if not found then
    raise exception 'That client was not found.';
  end if;
  return v;
end;
$$;

revoke all on function public.adjust_client_balance(uuid, integer, text) from public, anon, authenticated;
grant execute on function public.adjust_client_balance(uuid, integer, text) to authenticated;
grant execute on function public.adjust_client_balance(uuid, integer, text) to service_role;

comment on function public.adjust_client_balance(uuid, integer, text) is
  'Owner only. Adds p_delta_cents to the client balance under a row lock and writes one history row. Negative means they owe more.';

notify pgrst, 'reload schema';
