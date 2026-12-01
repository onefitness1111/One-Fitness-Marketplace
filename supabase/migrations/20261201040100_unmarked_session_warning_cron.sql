-- Starts the 15-minute check that sends the unmarked-session warning.
--
-- DO NOT APPLY until Coach Chris says so.
-- Apply only after 20261201040000_unmarked_session_warning.sql is applied
-- and the unmarked-session-warning function is deployed.
--
-- This file only adds the timer, and only if that timer is not already
-- there. It does not set the automatic no-show go-live time, does not mark
-- attendance, does not charge anyone, and does not change late cancel.
-- Nothing is sent by running this on its own: the warning stays quiet
-- until the go-live time exists, and the function has to be deployed or
-- the timer has nowhere to call.
--
-- Nothing is dropped. Running it again leaves the existing timer alone.

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    if not exists (select 1 from cron.job where jobname = 'unmarked-session-warning') then
      perform cron.schedule(
        'unmarked-session-warning',
        '*/15 * * * *',
        $cron$
        select net.http_post(
          url := 'https://rivhgutksyddeckieknc.supabase.co/functions/v1/unmarked-session-warning',
          headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-cron-secret', (select public.cron_vault_secret())
          ),
          body := '{}'::jsonb,
          timeout_milliseconds := 30000
        );
        $cron$
      );
    end if;
  else
    raise notice 'pg_cron or pg_net is not enabled, so unmarked-session-warning was not scheduled.';
  end if;
end $$;
