-- Coaches can see every workout template. Not applied to the live database.
-- Do not run this from an automated job, and do not apply it until the
-- owner says so.
--
-- The table was created by 20261205140000_workout_plan_templates.sql.
-- That file was applied on the live database and recorded as version
-- 20261205071301, not 20261205140000. This file does not rewrite that
-- history and does not edit the earlier migration. It only replaces the
-- select rule.
--
-- Who can do what after this file:
--   SELECT  any coach, or the owner (every row). A client matches neither.
--   INSERT  unchanged. A coach or the owner, and only with their own id.
--   UPDATE  unchanged. The coach who created the row, or the owner.
--   DELETE  unchanged. The coach who created the row, or the owner.
--
-- This file does not read or write primary_trainer_id.

drop policy if exists workout_plan_templates_select on public.workout_plan_templates;
create policy workout_plan_templates_select on public.workout_plan_templates
  for select to authenticated
  using (
    (select public.is_owner())
    or (select public.current_user_role()) = 'coach'
  );
