-- Fail-closed authorization, SECURITY DEFINER grants, and search_path.
-- Drafted 2026-12-25 from a read-only live audit of rivhgutksyddeckieknc.
-- This file is the migration. The pull request does not apply it live.
--
-- Rollback is listed at the bottom.

-- ---------------------------------------------------------------------------
-- 1. Role helpers fail closed when nobody is signed in.
--    is_owner() used to return NULL for anon, and IF NOT NULL skipped the
--    authorization RAISE.
-- ---------------------------------------------------------------------------

create or replace function public.current_user_role()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select p.role
  from public.profiles p
  where auth.uid() is not null
    and p.id = auth.uid()
    and p.deleted_at is null;
$$;

create or replace function public.is_owner()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select auth.uid() is not null
     and coalesce(public.current_user_role() = 'owner', false);
$$;

create or replace function public.is_coach()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select auth.uid() is not null
     and coalesce(public.current_user_role() = 'coach', false);
$$;

create or replace function public.is_staff()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select auth.uid() is not null
     and coalesce(public.current_user_role() in ('coach', 'owner'), false);
$$;

revoke all on function public.current_user_role() from public, anon;
revoke all on function public.is_owner() from public, anon;
revoke all on function public.is_coach() from public, anon;
revoke all on function public.is_staff() from public, anon;
grant execute on function public.current_user_role() to authenticated, service_role;
grant execute on function public.is_owner() to authenticated, service_role;
grant execute on function public.is_coach() to authenticated, service_role;
grant execute on function public.is_staff() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. The five named privileged functions.
-- ---------------------------------------------------------------------------

create or replace function public.archive_cancelled_booking(p_booking_id uuid)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  b        public.bookings%rowtype;
  is_staff boolean;
  hrs      numeric;
  until_h  numeric;
  st       text;
begin
  if auth.uid() is null and auth.role() is distinct from 'service_role' then
    raise exception 'Not allowed.';
  end if;

  select * into b from public.bookings where id = p_booking_id;
  if not found then return null; end if;

  is_staff := coalesce(public.is_staff(), false)
           or auth.role() = 'service_role';
  if not is_staff and b.client_id is distinct from auth.uid() then
    raise exception 'Not allowed.';
  end if;

  select coalesce((data -> 'scheduling' ->> 'lateCancellationHours')::numeric, 0) into hrs
    from public.platform_settings where id = 'global';
  hrs := coalesce(hrs, 0);
  until_h := extract(epoch from ((b.date::timestamp + make_interval(mins => b.slot_min)) at time zone 'UTC' - now())) / 3600;

  st := case when not is_staff and hrs > 0 and until_h <= hrs then 'late-cancel' else 'early-cancel' end;

  insert into public.cancelled_visits (booking_id, client_id, trainer_id, date, slot_min, session_type, discipline, status, cancelled_by)
  values (b.id, b.client_id, b.trainer_id, b.date, b.slot_min, b.session_type, b.discipline, st, auth.uid())
  on conflict (booking_id) do nothing;
  return st;
end;
$$;

create or replace function public.rename_package_category(p_old text, p_new text)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_trimmed text := btrim(p_new);
begin
  if auth.uid() is null or not coalesce(public.is_owner(), false) then
    raise exception 'Only the owner can rename a category.';
  end if;
  if v_trimmed = '' then
    raise exception 'A category needs a name.';
  end if;
  if p_old = v_trimmed then
    return;
  end if;
  if exists (
    select 1 from public.package_categories
    where lower(name) = lower(v_trimmed) and name <> p_old
  ) then
    raise exception 'There is already a category called "%".', v_trimmed;
  end if;

  update public.package_categories set name = v_trimmed where name = p_old;

  update public.membership_plans
     set data = jsonb_set(data, '{category}', to_jsonb(v_trimmed))
   where data->>'category' = p_old;

  update public.products
     set data = jsonb_set(data, '{category}', to_jsonb(v_trimmed))
   where data->>'category' = p_old;
end;
$$;

create or replace function public.log_activity(
  p_action text,
  p_entity text,
  p_entity_id text,
  p_subject text,
  p_summary text,
  p_details jsonb default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_actor uuid := auth.uid();
  v_name  text;
begin
  -- Direct anon calls are closed. Nested trigger / definer calls keep
  -- working after EXECUTE is revoked from authenticated. A signed-in
  -- staff member is not a direct caller of this helper.
  if auth.role() = 'anon'
     or (auth.uid() is null and auth.role() is distinct from 'service_role'
         and session_user not in ('postgres', 'supabase_admin')) then
    raise exception 'Not allowed.';
  end if;

  if v_actor is not null then
    select name into v_name from public.profiles where id = v_actor;
  end if;

  insert into public.activity_log (actor_id, actor_name, action, entity, entity_id, subject, summary, details)
  values (
    v_actor,
    coalesce(v_name, case when v_actor is null then 'System' else 'Staff' end),
    p_action, p_entity, p_entity_id, p_subject, p_summary, p_details
  );
end;
$$;

create or replace function public.activity_subject(p_client uuid)
returns text
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.role() = 'anon' then
    raise exception 'Not allowed.';
  end if;
  if auth.role() is distinct from 'service_role'
     and session_user not in ('postgres', 'supabase_admin')
     and not coalesce(public.is_staff(), false)
     and auth.uid() is distinct from p_client then
    raise exception 'Not allowed.';
  end if;
  return coalesce((select name from public.profiles where id = p_client), 'A client');
end;
$$;

create or replace function public.sync_squad_badge_for(p_client uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  in_any_squad boolean;
begin
  if auth.role() = 'anon' then
    raise exception 'Not allowed.';
  end if;
  if auth.role() is distinct from 'service_role'
     and session_user not in ('postgres', 'supabase_admin')
     and not coalesce(public.is_staff(), false) then
    raise exception 'Not allowed.';
  end if;

  select exists (
    select 1
    from public.squads s,
         jsonb_array_elements_text(coalesce(s.member_ids, '[]'::jsonb)) as m
    where m = p_client::text
  ) into in_any_squad;

  if in_any_squad then
    insert into public.merit_badges (client_id, badge_key, earned_method)
    values (p_client, 'squad', 'automatic')
    on conflict (client_id, badge_key) where revoked_at is null do nothing;
  else
    update public.merit_badges
       set revoked_at = now(),
           revoked_by_user_id = null
     where client_id = p_client
       and badge_key = 'squad'
       and revoked_at is null;
  end if;
end;
$$;

revoke all on function public.archive_cancelled_booking(uuid) from public, anon;
grant execute on function public.archive_cancelled_booking(uuid) to authenticated, service_role;

revoke all on function public.rename_package_category(text, text) from public, anon;
grant execute on function public.rename_package_category(text, text) to authenticated, service_role;

revoke all on function public.log_activity(text, text, text, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.log_activity(text, text, text, text, text, jsonb) to service_role;

revoke all on function public.activity_subject(uuid) from public, anon, authenticated;
grant execute on function public.activity_subject(uuid) to service_role;

revoke all on function public.sync_squad_badge_for(uuid) from public, anon, authenticated;
grant execute on function public.sync_squad_badge_for(uuid) to service_role;

-- ---------------------------------------------------------------------------
-- 3. Callable SECURITY DEFINER functions: fail closed on a NULL role.
-- ---------------------------------------------------------------------------

create or replace function public.append_workout_log(p_client uuid, p_entry jsonb)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  row_data jsonb;
  logs jsonb;
  entry_id text;
  i int;
  found boolean := false;
begin
  if auth.uid() is null
     or (
       auth.uid() is distinct from p_client
       and not coalesce(public.is_owner(), false)
       and not coalesce(public.coach_works_with_client(p_client), false)
     ) then
    raise exception 'Not allowed.';
  end if;
  if p_entry is null or coalesce(p_entry->>'id', '') = '' then
    raise exception 'A workout needs an id.';
  end if;

  select data into row_data from public.client_records where profile_id = p_client for update;
  if row_data is null then
    insert into public.client_records (profile_id, data)
    values (p_client, jsonb_build_object('workoutLogs', jsonb_build_array(p_entry)));
    return;
  end if;

  logs := coalesce(row_data->'workoutLogs', '[]'::jsonb);
  if jsonb_typeof(logs) <> 'array' then
    logs := '[]'::jsonb;
  end if;
  entry_id := p_entry->>'id';
  for i in 0 .. jsonb_array_length(logs) - 1 loop
    if logs->i->>'id' = entry_id then
      logs := jsonb_set(logs, array[i::text], p_entry);
      found := true;
      exit;
    end if;
  end loop;
  if not found then
    logs := logs || jsonb_build_array(p_entry);
  end if;
  update public.client_records
     set data = jsonb_set(row_data, '{workoutLogs}', logs, true)
   where profile_id = p_client;
end;
$$;

create or replace function public.close_recent_expired_session_runs()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  n integer;
begin
  if auth.uid() is null
     or coalesce(public.current_user_role(), '') not in ('coach', 'owner', 'client') then
    return 0;
  end if;
  update public.session_runs
     set ended_at = started_at + make_interval(mins => duration_min)
   where ended_at is null
     and started_at + make_interval(mins => duration_min) <= now()
     and started_at + make_interval(mins => duration_min) > now() - interval '36 hours'
     and (
       trainer_id = auth.uid()
       or coalesce(public.is_owner(), false)
       or exists (
         select 1 from public.bookings b
         where b.trainer_id = session_runs.trainer_id
           and b.date = session_runs.date
           and b.slot_min = session_runs.slot_min
           and b.client_id = auth.uid()
           and b.cancelled_at is null
       )
     );
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.coach_fee_notes_for(p_bookings uuid[])
returns table(booking_id uuid, body text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null
     or coalesce(public.current_user_role(), '') not in ('owner', 'coach') then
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

create or replace function public.end_live_logs(p_client uuid, p_date date, p_day text default null)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null
     or (
       auth.uid() is distinct from p_client
       and not coalesce(public.is_owner(), false)
       and not coalesce(public.coach_works_with_client(p_client), false)
     ) then
    raise exception 'Not allowed.';
  end if;
  if p_day is null then
    update public.live_set_logs set ended_at = now()
     where client_id = p_client and log_date = p_date and ended_at is null;
    update public.live_day_runs set ended_at = now()
     where client_id = p_client and log_date = p_date and ended_at is null;
    return;
  end if;
  update public.live_set_logs set ended_at = now()
   where client_id = p_client and log_date = p_date and day_id = p_day and ended_at is null;
  update public.live_day_runs set ended_at = now()
   where client_id = p_client and log_date = p_date and day_id = p_day and ended_at is null;
end;
$$;

create or replace function public.end_open_live_days(p_client uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null
     or (
       auth.uid() is distinct from p_client
       and not coalesce(public.is_owner(), false)
       and not coalesce(public.coach_works_with_client(p_client), false)
     ) then
    raise exception 'Not allowed.';
  end if;
  update public.live_day_runs
     set ended_at = now()
   where client_id = p_client
     and ended_at is null;
  update public.live_set_logs
     set ended_at = now()
   where client_id = p_client
     and ended_at is null
     and exercise_name in ('__day_started_coach__', '__day_started_client__');
end;
$$;

create or replace function public.patch_client_intake(p_client uuid, p_assessment text, p_entry jsonb)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  row_data jsonb;
  intake jsonb;
begin
  if auth.role() is distinct from 'service_role'
     and (
       auth.uid() is null
       or (
         auth.uid() is distinct from p_client
         and coalesce(public.current_user_role(), '') not in ('coach', 'owner')
       )
     ) then
    raise exception 'Not allowed.';
  end if;
  if btrim(coalesce(p_assessment, '')) = '' then
    raise exception 'Which form?';
  end if;

  select data into row_data from public.client_records where profile_id = p_client for update;
  if row_data is null then
    insert into public.client_records (profile_id, data)
    values (p_client, jsonb_build_object('intake', jsonb_build_object(p_assessment, p_entry)));
    return;
  end if;
  intake := row_data -> 'intake';
  if intake is null or jsonb_typeof(intake) <> 'object' then
    intake := '{}'::jsonb;
  end if;
  intake := jsonb_set(intake, array[p_assessment], coalesce(p_entry, '{}'::jsonb), true);
  update public.client_records
     set data = jsonb_set(coalesce(row_data, '{}'::jsonb), '{intake}', intake, true)
   where profile_id = p_client;
end;
$$;

create or replace function public.patch_client_record(p_client uuid, p_patch jsonb)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  row_data jsonb;
  k text;
begin
  if auth.role() is distinct from 'service_role'
     and (
       auth.uid() is null
       or (
         auth.uid() is distinct from p_client
         and coalesce(public.current_user_role(), '') not in ('coach', 'owner')
       )
     ) then
    raise exception 'Not allowed.';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'Nothing to save.';
  end if;
  p_patch := p_patch - 'signatures';
  if p_patch = '{}'::jsonb then
    return;
  end if;
  if p_patch ? 'foodLog'
     and auth.role() is distinct from 'service_role'
     and auth.uid() is distinct from p_client
     and coalesce(public.current_user_role(), '') is distinct from 'owner' then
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
      'foodLog', 'progressGoal', 'nutritionDisplay', 'healthDisplay',
      'habitSettings', 'habitLogs', 'comms', 'savedPrograms', 'programDays',
      'workoutLogs', 'challengeProgress', 'challengeBadges', 'programRefresh',
      'workoutCompleteSeen', 'reviewPromptConsidered', 'tourSeen'
    ) then
      raise exception 'That part of the record cannot be saved this way.';
    end if;
  end loop;

  select data into row_data
    from public.client_records
   where profile_id = p_client
   for update;
  if row_data is null then
    insert into public.client_records (profile_id, data) values (p_client, p_patch);
    return;
  end if;
  update public.client_records
     set data = coalesce(row_data, '{}'::jsonb) || p_patch
   where profile_id = p_client;
end;
$$;

create or replace function public.start_live_day(
  p_client uuid,
  p_date date,
  p_day text,
  p_program text,
  p_role text,
  p_trainer uuid
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  existing uuid;
  new_id uuid;
  marker text;
begin
  if auth.uid() is null then
    raise exception 'Not allowed.';
  end if;
  if p_role not in ('client', 'coach', 'owner') then
    raise exception 'Not allowed.';
  end if;
  if auth.uid() is distinct from p_client
     and not coalesce(public.is_owner(), false)
     and not coalesce(public.coach_works_with_client(p_client), false) then
    raise exception 'Not allowed.';
  end if;
  if p_role = 'client' and auth.uid() is distinct from p_client and not coalesce(public.is_owner(), false) then
    raise exception 'Not allowed.';
  end if;

  update public.live_day_runs
     set ended_at = now()
   where client_id = p_client
     and ended_at is null
     and (day_id is distinct from p_day or log_date is distinct from p_date);

  update public.live_set_logs
     set ended_at = now()
   where client_id = p_client
     and ended_at is null
     and exercise_name in ('__day_started_coach__', '__day_started_client__')
     and (day_id is distinct from p_day or log_date is distinct from p_date);

  select id into existing
  from public.live_day_runs
  where client_id = p_client and log_date = p_date and day_id = p_day and ended_at is null
  limit 1;
  if existing is not null then
    if p_role in ('coach', 'owner') then
      update public.live_day_runs
         set started_role = p_role,
             trainer_id = coalesce(p_trainer, trainer_id),
             started_by = auth.uid()
       where id = existing;
    end if;
    return existing;
  end if;

  insert into public.live_day_runs (
    client_id, log_date, day_id, program_id, started_by, started_role, trainer_id
  ) values (
    p_client, p_date, p_day, p_program, auth.uid(), p_role, p_trainer
  ) returning id into new_id;

  marker := case when p_role = 'client' then '__day_started_client__' else '__day_started_coach__' end;
  insert into public.live_set_logs (
    client_id, log_date, day_id, program_id, exercise_name, set_num, reps, reps_at, reps_by
  ) values (
    p_client, p_date, p_day, p_program, marker, 0, 0, now(), auth.uid()
  )
  on conflict (client_id, log_date, day_id, exercise_name, set_num)
  do update set ended_at = null, updated_at = now(), reps_at = now(), reps_by = auth.uid();

  return new_id;
end;
$$;

create or replace function public.join_challenge(p_challenge_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  me       text := auth.uid()::text;
  updated  jsonb;
begin
  if auth.uid() is null or me is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;

  update public.challenges c
     set participants = (
       select jsonb_agg(value order by ord)
       from (
         select value, ord
         from jsonb_array_elements_text(coalesce(c.participants, '[]'::jsonb))
              with ordinality as t(value, ord)
         union all
         select me, 1e9
         where not coalesce(c.participants, '[]'::jsonb) ? me
       ) merged
     )
   where c.id = p_challenge_id
     and c.end_date >= (now() at time zone 'utc')::date
  returning c.participants into updated;

  if updated is null then
    raise exception 'That challenge is not open to join.' using errcode = 'P0002';
  end if;
  return updated;
end;
$$;

revoke all on function public.join_challenge(text) from public, anon;
grant execute on function public.join_challenge(text) to authenticated, service_role;

-- Live set writes currently have no caller check and anon EXECUTE.
create or replace function public.upsert_live_set(
  p_client uuid,
  p_date date,
  p_day text,
  p_program text,
  p_exercise text,
  p_set integer,
  p_field text,
  p_value numeric,
  p_at timestamp with time zone
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null
     or (
       auth.uid() is distinct from p_client
       and not coalesce(public.is_owner(), false)
       and not coalesce(public.coach_works_with_client(p_client), false)
     ) then
    raise exception 'Not allowed.';
  end if;
  if p_field not in ('reps', 'weight') then
    raise exception 'unknown field %', p_field;
  end if;

  insert into public.live_set_logs (client_id, log_date, day_id, program_id, exercise_name, set_num)
  values (p_client, p_date, p_day, p_program, p_exercise, p_set)
  on conflict (client_id, log_date, day_id, exercise_name, set_num) do nothing;

  if p_field = 'reps' then
    update public.live_set_logs
       set reps = p_value::int, reps_at = p_at, reps_by = auth.uid(), updated_at = now()
     where client_id = p_client and log_date = p_date and day_id = p_day
       and exercise_name = p_exercise and set_num = p_set
       and (reps_at is null or reps_at < p_at);
  else
    update public.live_set_logs
       set weight = p_value, weight_at = p_at, weight_by = auth.uid(), updated_at = now()
     where client_id = p_client and log_date = p_date and day_id = p_day
       and exercise_name = p_exercise and set_num = p_set
       and (weight_at is null or weight_at < p_at);
  end if;
end;
$$;

revoke all on function public.upsert_live_set(uuid, date, text, text, text, integer, text, numeric, timestamp with time zone) from public, anon;
grant execute on function public.upsert_live_set(uuid, date, text, text, text, integer, text, numeric, timestamp with time zone) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Trigger functions never need PUBLIC / anon / authenticated EXECUTE.
-- ---------------------------------------------------------------------------

do $revoke_triggers$
declare
  rec record;
begin
  for rec in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prorettype = 'trigger'::regtype
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', rec.sig);
  end loop;
end
$revoke_triggers$;

-- anon may keep only the pre-sign-in coach-code check.
do $revoke_anon$
declare
  rec record;
begin
  for rec in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prosecdef
      and p.proname is distinct from 'coach_code_status'
  loop
    execute format('revoke execute on function %s from public, anon', rec.sig);
  end loop;
end
$revoke_anon$;

-- Internal helpers the app never calls directly.
do $revoke_internal$
declare
  rec record;
begin
  for rec in
    select * from (values
      ('public.contains_objectionable_text(text)'),
      ('public.objectionable_words(text)')
    ) as t(sig)
  loop
    if to_regprocedure(rec.sig) is null then
      continue;
    end if;
    execute format('revoke execute on function %s from public, anon, authenticated', rec.sig);
  end loop;
end
$revoke_internal$;

-- ---------------------------------------------------------------------------
-- 5. The 13 function_search_path_mutable warnings.
-- ---------------------------------------------------------------------------

alter function public.bookings_set_updated_at() set search_path = public, pg_temp;
alter function public.coach_name_key(text) set search_path = public, pg_temp;
alter function public.ensure_client_row() set search_path = public, pg_temp;
alter function public.phone_digits(text) set search_path = public, pg_temp;
alter function public.plan_visibility(jsonb) set search_path = public, pg_temp;
alter function public.prevent_membership_self_grant() set search_path = public, pg_temp;
alter function public.prevent_waiver_signature_change() set search_path = public, pg_temp;
alter function public.stamp_email_template_edit() set search_path = public, pg_temp;
alter function public.stamp_plan_session_override(jsonb, text, integer, text) set search_path = public, pg_temp;
alter function public.sync_membership_plan_visibility() set search_path = public, pg_temp;
alter function public.trainers_coach_name_unique() set search_path = public, pg_temp;
alter function public.upsert_live_set(uuid, date, text, text, text, integer, text, numeric, timestamp with time zone) set search_path = public, pg_temp;
alter function public.validate_email_template() set search_path = public, pg_temp;

notify pgrst, 'reload schema';

-- Rollback:
--   Restore each rewritten function from the previous live definition.
--   Drop public.is_staff() and public.is_coach() if nothing else uses them.
--   Re-GRANT EXECUTE as recorded in the 2026-12-25 audit report.
--   ALTER FUNCTION ... RESET search_path on the 13 functions above.
--   Do not apply this rollback on live without a backup.
