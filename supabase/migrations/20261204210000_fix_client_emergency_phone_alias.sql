-- Fix missing table alias in client_emergency_phone.
-- The privacy-fix migration selected c.emergency_contact_phone without
-- aliasing public.clients as c, so self and owner calls raised
-- "missing FROM-clause entry for table c". Access logic is unchanged:
-- the client themselves, the owner, or the service role get the value;
-- everyone else gets null.

create or replace function public.client_emergency_phone(p_client uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  found text;
begin
  if auth.role() is distinct from 'service_role'
     and p_client is distinct from (select auth.uid())
     and (select public.current_user_role()) is distinct from 'owner' then
    return null;
  end if;
  select c.emergency_contact_phone into found
  from public.clients c
  where c.profile_id = p_client;
  return found;
end;
$$;

revoke all on function public.client_emergency_phone(uuid) from public, anon;
grant execute on function public.client_emergency_phone(uuid) to authenticated, service_role;
