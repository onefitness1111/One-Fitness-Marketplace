-- DO NOT APPLY without the owner's okay.
--
-- This does not call Stripe, does not change what anyone is charged, and
-- does not touch freeze fields or proration. It only sets isCustomPrice on
-- plan entries that ALREADY store a priceCents different from that plan's
-- list price (an override typed on the client profile before this flag
-- existed).
--
-- Sales whose custom price lives only on the Stripe subscription are left
-- alone. The app reads that subscription price directly, so those clients
-- show the right amount without this migration.
--
-- Safe to run again: an entry already flagged, or one whose stored price
-- matches the list price, is not rewritten.
--
-- The guards that copy `plans` back unless the caller is service_role are
-- the same ones the session-override backfill steps around.

do $$
declare
  r record;
  plans jsonb;
  elem jsonb;
  next_plans jsonb;
  i integer;
  n integer;
  changed boolean;
  stored integer;
  list_price integer;
  plan_id text;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('request.jwt.claim.role', 'service_role', true);

  for r in
    select profile_id, coalesce(plans, '[]'::jsonb) as plans
    from public.clients
    where plans::text like '%priceCents%'
  loop
    plans := r.plans;
    n := jsonb_array_length(plans);
    next_plans := '[]'::jsonb;
    changed := false;

    for i in 0 .. n - 1 loop
      elem := plans -> i;
      stored := null;
      list_price := null;
      plan_id := elem->>'planId';

      if elem ? 'priceCents' and (elem->>'priceCents') ~ '^-?[0-9]+$' then
        stored := (elem->>'priceCents')::integer;
      end if;

      if plan_id is not null and stored is not null then
        begin
          select nullif(data->>'priceCents', '')::integer
            into list_price
            from public.membership_plans
            where id = plan_id;
        exception
          when others then
            list_price := null;
        end;
      end if;

      if stored is not null
         and list_price is not null
         and stored is distinct from list_price
         and coalesce(elem->>'isCustomPrice', '') is distinct from 'true' then
        elem := elem || jsonb_build_object('isCustomPrice', true);
        changed := true;
      end if;

      next_plans := next_plans || jsonb_build_array(elem);
    end loop;

    if changed then
      update public.clients
         set plans = next_plans
       where profile_id = r.profile_id;
    end if;
  end loop;
end $$;
