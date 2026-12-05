-- Workout plan templates. Not applied to the live database.
-- Do not run this from an automated job, and do not apply it until the
-- owner says so. Take a backup first.
--
-- A coach saves the structure of a program (days, exercises, set and round
-- counts, boxing blocks) without that client's name, notes, or logs, and
-- without times, rest, or weights. The app writes that structure into
-- `structure`. This file only creates the table and the row rules.
--
-- Who can do what:
--   SELECT  the coach who owns the row, or the owner (every row).
--           A client matches neither check.
--   INSERT  a coach or the owner, and only with coach_id = their own id.
--   UPDATE  a coach, their own row, still under their own id. The owner,
--           any row.
--   DELETE  a coach, their own row. The owner, any row.
--
-- The owner check is public.is_owner(), the same role check used elsewhere.
-- This file does not read or write primary_trainer_id.

create table if not exists public.workout_plan_templates (
  id text primary key,
  coach_id uuid not null references public.profiles(id) on delete cascade,
  coach_name text,
  name text not null,
  note text,
  structure jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint workout_plan_templates_name_not_blank check (length(btrim(name)) > 0)
);

create index if not exists workout_plan_templates_coach_id_idx
  on public.workout_plan_templates (coach_id);

alter table public.workout_plan_templates enable row level security;

revoke all on table public.workout_plan_templates from public, anon;
grant select, insert, update, delete on table public.workout_plan_templates to authenticated;
grant all on table public.workout_plan_templates to service_role;

drop policy if exists workout_plan_templates_select on public.workout_plan_templates;
create policy workout_plan_templates_select on public.workout_plan_templates
  for select to authenticated
  using (
    (select public.is_owner())
    or (
      coach_id = (select auth.uid())
      and (select public.current_user_role()) = 'coach'
    )
  );

drop policy if exists workout_plan_templates_insert on public.workout_plan_templates;
create policy workout_plan_templates_insert on public.workout_plan_templates
  for insert to authenticated
  with check (
    coach_id = (select auth.uid())
    and (
      (select public.is_owner())
      or (select public.current_user_role()) = 'coach'
    )
  );

drop policy if exists workout_plan_templates_update on public.workout_plan_templates;
create policy workout_plan_templates_update on public.workout_plan_templates
  for update to authenticated
  using (
    (select public.is_owner())
    or (
      coach_id = (select auth.uid())
      and (select public.current_user_role()) = 'coach'
    )
  )
  with check (
    (select public.is_owner())
    or (
      coach_id = (select auth.uid())
      and (select public.current_user_role()) = 'coach'
    )
  );

drop policy if exists workout_plan_templates_delete on public.workout_plan_templates;
create policy workout_plan_templates_delete on public.workout_plan_templates
  for delete to authenticated
  using (
    (select public.is_owner())
    or (
      coach_id = (select auth.uid())
      and (select public.current_user_role()) = 'coach'
    )
  );
