-- Latest owner update announcement, so a client who opens the app still
-- sees the in-app notice even if they never tapped the push.
-- Not applied to the live database by this change.
-- Run after 20261223174500_app_config_platform_versions.sql.
--
-- Anyone who can already read app_config can read these columns, including
-- someone signed out, because the update sheet already loads that row.
-- Only the announce-app-update function (service role) writes them.

alter table public.app_config
  add column if not exists announcement_id text,
  add column if not exists announcement_message text,
  add column if not exists announcement_url text,
  add column if not exists announcement_sent_at timestamptz;

comment on column public.app_config.announcement_id is
  'Id of the latest owner update announcement. Clients skip a notice by this id.';
comment on column public.app_config.announcement_message is
  'Message shown on the in-app update notice and in the push body.';
comment on column public.app_config.announcement_url is
  'http(s) link opened by Update now on the latest announcement.';
comment on column public.app_config.announcement_sent_at is
  'When the owner last sent an update announcement.';

notify pgrst, 'reload schema';
