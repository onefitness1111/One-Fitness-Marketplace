-- Turns on the automatic 48-hour no-show. Apply ONLY after
-- 20261201014000_session_fee_48h_rules.sql is applied and the
-- auto-noshow-48h function is deployed and checked.
--
-- 1. Saves the go-live time. Only sessions that START at or after this moment
--    are ever marked and charged automatically. Running this again keeps the
--    first time (nothing is moved later or earlier).
-- 2. Starts a timer every 15 minutes that calls auto-noshow-48h with the
--    Vault cron secret, the same way as waitlist-sweep. If the job already
--    exists it is left alone.
--
-- Nothing is charged by running this. Nothing is dropped.

insert into public.session_fee_rule_dates (rule, starts_at)
values ('auto_noshow', now())
on conflict (rule) do nothing;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    if not exists (select 1 from cron.job where jobname = 'auto-noshow-48h') then
      perform cron.schedule(
        'auto-noshow-48h',
        '*/15 * * * *',
        $cron$
        select net.http_post(
          url := 'https://rivhgutksyddeckieknc.supabase.co/functions/v1/auto-noshow-48h',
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
    raise notice 'pg_cron or pg_net is not enabled, so auto-noshow-48h was not scheduled.';
  end if;
end $$;
