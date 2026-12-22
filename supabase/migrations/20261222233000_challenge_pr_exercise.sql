-- PR challenges are locked to one lift so the board compares the same
-- exercise for every participant. This file is in the repo only; it is
-- not applied to the live project from this change.
--
-- Until the column exists, the app stores the locked lift in `metric`
-- and reads `exercise_name` when the column is present.

alter table public.challenges
  add column if not exists exercise_name text;

comment on column public.challenges.exercise_name is
  'Locked exercise for a PR challenge. Null for every other challenge type.';
