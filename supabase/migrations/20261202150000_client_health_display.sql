-- Lets a client rearrange and hide the blocks on Log Progress > Overview.
-- The choice is one object on the client record:
--
--   client_records.data.healthDisplay = {
--     "layout": {
--       "order": ["flags", "steps", "activeCal", "restingHr", "sleep", "hrv", "heartRate", "trends", "workouts"],
--       "hidden": []
--     }
--   }
--
-- No new column. Existing rows are not rewritten. A missing object means
-- today's order with nothing hidden. Sharing with a coach stays on
-- health_connections.share_with_coach and is not part of this object.
--
-- The locked save replaces a whole top-level key, so the app writes the
-- full healthDisplay object every time.
--
-- Not applied to the live database by this change. Apply this file when
-- the health layout update goes live, so the locked save accepts the new
-- key. Until then a save of this object is rejected and the choice stays
-- on the phone for that visit only.

create or replace function public.patch_client_record(p_client uuid, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  row_data jsonb;
  k text;
begin
  if auth.role() is distinct from 'service_role'
     and auth.uid() is distinct from p_client
     and public.current_user_role() not in ('coach', 'owner') then
    raise exception 'Not allowed.';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'Nothing to save.';
  end if;
  if p_patch ? 'foodLog'
     and auth.role() is distinct from 'service_role'
     and auth.uid() is distinct from p_client
     and public.current_user_role() is distinct from 'owner' then
    raise exception 'Only the client can update their food log.';
  end if;
  if p_patch ? 'nutritionDisplay'
     and jsonb_typeof(p_patch->'nutritionDisplay') is distinct from 'object' then
    raise exception 'Nothing to save.';
  end if;
  if p_patch ? 'healthDisplay'
     and jsonb_typeof(p_patch->'healthDisplay') is distinct from 'object' then
    raise exception 'Nothing to save.';
  end if;
  for k in select jsonb_object_keys(p_patch) loop
    if k not in (
      'nutrition', 'myMeals', 'savedNutritionPrograms',
      'measurements', 'trainerNotes', 'photos', 'intake',
      'foodLog', 'progressGoal', 'nutritionDisplay', 'healthDisplay'
    ) then
      raise exception 'That part of the record cannot be saved this way.';
    end if;
  end loop;

  select data into row_data from public.client_records where profile_id = p_client for update;
  if row_data is null then
    insert into public.client_records (profile_id, data) values (p_client, p_patch);
    return;
  end if;
  update public.client_records
     set data = coalesce(row_data, '{}'::jsonb) || p_patch
   where profile_id = p_client;
end;
$$;

revoke all on function public.patch_client_record(uuid, jsonb) from public, anon;
grant execute on function public.patch_client_record(uuid, jsonb) to authenticated, service_role;
