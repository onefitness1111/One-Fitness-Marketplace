-- Take the extra privileges off the squad chat heart tables.
--
-- 20261209233000_squad_chat_likes.sql is already applied live. It created
-- public.squad_chat_likes and public.squad_chat_like_seen and stated these
-- grants:
--   authenticated  select, insert, delete on squad_chat_likes
--   authenticated  select, insert, update on squad_chat_like_seen
--   anon           nothing
--   service_role   all
--
-- Default privileges on schema public grant authenticated every privilege
-- on a new table. On this Postgres 17 database, ALL includes MAINTAIN.
-- That grant lands when the table is created. The hearts migration then
-- revoked anon and public and granted the shorter list above. It never
-- revoked the extras from authenticated, so signed-in users can still
-- update, truncate, reference, trigger, and maintain squad_chat_likes,
-- and delete, truncate, reference, trigger, and maintain
-- squad_chat_like_seen.
--
-- This file revokes those extras and states the grants again. It does not
-- change ALTER DEFAULT PRIVILEGES, any other table, row security
-- policies, or the app. Running it again changes nothing: revoking a
-- privilege that is already gone, and granting one that is already held,
-- are no-ops.
--
-- Do not apply this file to the live database until the owner says so.
-- Take a backup first.

revoke update, truncate, references, trigger on table public.squad_chat_likes from authenticated;
revoke maintain on table public.squad_chat_likes from authenticated;

revoke delete, truncate, references, trigger on table public.squad_chat_like_seen from authenticated;
revoke maintain on table public.squad_chat_like_seen from authenticated;

grant select, insert, delete on table public.squad_chat_likes to authenticated;
grant all on table public.squad_chat_likes to service_role;

grant select, insert, update on table public.squad_chat_like_seen to authenticated;
grant all on table public.squad_chat_like_seen to service_role;

revoke all on table public.squad_chat_likes from public, anon;
revoke all on table public.squad_chat_like_seen from public, anon;

notify pgrst, 'reload schema';
