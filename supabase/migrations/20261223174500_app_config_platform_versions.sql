-- Per-platform force-update versions for the mobile apps.
-- Shared min_supported_version, latest_version, and force_update stay in
-- place so older app builds keep working. This file does not change those
-- shared values, or any existing force-update flags. Coach Chris will set
-- the new version numbers when ready.
-- Not applied to the live database by this change.

alter table public.app_config
  add column if not exists ios_min_supported_version text,
  add column if not exists ios_latest_version text,
  add column if not exists android_min_supported_version text,
  add column if not exists android_latest_version text,
  add column if not exists ios_force_update boolean,
  add column if not exists android_force_update boolean;

comment on column public.app_config.ios_min_supported_version is
  'iOS installs below this version are blocked. Null falls back to min_supported_version.';
comment on column public.app_config.ios_latest_version is
  'Current iOS store version. Null falls back to latest_version.';
comment on column public.app_config.android_min_supported_version is
  'Android installs below this version are blocked. Null falls back to min_supported_version.';
comment on column public.app_config.android_latest_version is
  'Current Android store version. Null falls back to latest_version.';
comment on column public.app_config.ios_force_update is
  'When set, iOS uses this instead of force_update for optional-vs-blocking behind latest.';
comment on column public.app_config.android_force_update is
  'When set, Android uses this instead of force_update for optional-vs-blocking behind latest.';

-- Fill the Play Store listing only when it has never been saved.
update public.app_config
set play_store_url = 'https://play.google.com/store/apps/details?id=com.fitnessworkout.onefitness'
where id = 'mobile'
  and play_store_url is null;

notify pgrst, 'reload schema';
