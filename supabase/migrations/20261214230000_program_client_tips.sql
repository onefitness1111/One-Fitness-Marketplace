-- Coach-written tips on a workout program and a nutrition plan.
--
-- Do not apply this to the live database until the owner says so.
-- Take a backup first. Safe to run more than once. It does not copy any
-- existing text, and it does not send mail.
--
-- There is no workout-program table and no nutrition-plan table. After
-- inspecting the schema, the documents live here:
--   programs_library          one row per saved workout or nutrition program
--   client_records.data       the client's copy
--     .nutrition              the nutrition plan (one object)
--     .savedPrograms          workout programs (many per client)
--     .savedNutritionPrograms nutrition program entries
--
-- The app reads and writes a tips field on those documents. This file adds
-- a nullable text column beside each place that is one row per document,
-- and a column for the client's one nutrition plan and for the first
-- active workout program. A trigger copies tips from the document. It
-- never reads guidelines. A blank value is stored as null.
--
-- The columns start null. They fill the next time that row's document is
-- saved. Nothing here rewrites existing rows.
--
-- This file creates no new table. Default privileges on schema public
-- would grant anon and authenticated every privilege on a new table, and
-- on this Postgres 17 database that includes MAINTAIN. There is no new
-- table, so there is no MAINTAIN grant to revoke. The new functions do
-- get EXECUTE for public, anon, and authenticated. Those grants are
-- revoked below. This file does not change ALTER DEFAULT PRIVILEGES.
-- It does not grant anything on profiles, clients, or trainers. It does
-- not grant SELECT on email, phone, name, first_name, or last_name.
-- It does not read or write primary_trainer_id.

alter table public.programs_library
  add column if not exists tips text;

comment on column public.programs_library.tips is
  'Hand-written tips for this library program. Null when blank. Not guidelines.';

alter table public.client_records
  add column if not exists nutrition_tips text;

alter table public.client_records
  add column if not exists workout_tips text;

comment on column public.client_records.nutrition_tips is
  'Hand-written tips on data.nutrition. Null when blank. Not guidelines.';

comment on column public.client_records.workout_tips is
  'Hand-written tips on the first active workout program in data.savedPrograms. Null when blank. Not guidelines.';

create or replace function public.programs_library_copy_tips()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  -- Workout programs store tips on the document. Nutrition programs store
  -- them on data.plan. guidelines is a different field and is not read.
  if new.data->>'type' = 'nutrition' then
    new.tips := nullif(btrim(new.data->'plan'->>'tips'), '');
  else
    new.tips := nullif(btrim(new.data->>'tips'), '');
  end if;
  return new;
end;
$$;

comment on function public.programs_library_copy_tips() is
  'Copies the tips field onto programs_library.tips. Does not read guidelines.';

revoke all on function public.programs_library_copy_tips() from public;
revoke all on function public.programs_library_copy_tips() from anon;
revoke all on function public.programs_library_copy_tips() from authenticated;

drop trigger if exists programs_library_copy_tips on public.programs_library;
create trigger programs_library_copy_tips
  before insert or update of data on public.programs_library
  for each row
  execute function public.programs_library_copy_tips();

create or replace function public.client_records_copy_tips()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_workout text;
begin
  new.nutrition_tips := null;
  new.workout_tips := null;
  if new.data is null then
    return new;
  end if;

  if jsonb_typeof(new.data->'nutrition') = 'object' then
    new.nutrition_tips := nullif(btrim(new.data->'nutrition'->>'tips'), '');
  end if;

  v_workout := null;
  if jsonb_typeof(new.data->'savedPrograms') = 'array' then
    select nullif(btrim(elem->>'tips'), '')
      into v_workout
      from jsonb_array_elements(new.data->'savedPrograms') with ordinality as t(elem, ord)
     where coalesce(elem->>'status', '') = 'active'
       and coalesce(elem->>'type', 'workout') is distinct from 'nutrition'
     order by ord
     limit 1;
  end if;
  new.workout_tips := v_workout;
  return new;
end;
$$;

comment on function public.client_records_copy_tips() is
  'Copies tips from the nutrition plan and the first active workout program. Does not read guidelines.';

revoke all on function public.client_records_copy_tips() from public;
revoke all on function public.client_records_copy_tips() from anon;
revoke all on function public.client_records_copy_tips() from authenticated;

drop trigger if exists client_records_copy_tips on public.client_records;
create trigger client_records_copy_tips
  before insert or update of data on public.client_records
  for each row
  execute function public.client_records_copy_tips();

-- Fail this file if it opened a contact column. Adding columns on
-- programs_library and client_records must not grant profiles.email,
-- profiles.phone, or a name column.
do $check$
begin
  if has_column_privilege('authenticated', 'public.profiles'::regclass, 'email', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'phone', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'name', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'first_name', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles'::regclass, 'last_name', 'SELECT')
     or has_column_privilege('anon', 'public.profiles'::regclass, 'email', 'SELECT')
     or has_column_privilege('anon', 'public.profiles'::regclass, 'phone', 'SELECT')
  then
    raise exception 'program tips migration must not make profile contact columns readable';
  end if;
end
$check$;

notify pgrst, 'reload schema';
