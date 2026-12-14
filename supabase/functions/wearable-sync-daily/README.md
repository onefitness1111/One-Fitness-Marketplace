# wearable-sync-daily

Catch-up sync for every active WHOOP link. Webhooks can be missed, so this
walks `wearable_links` and runs the same merge as `wearable-sync`.

No schedule is installed. This folder does not enable pg_cron, and the
migration does not create a job. Leave it that way until the owner says to
schedule it.

The function is deployed with `verify_jwt` off, because a timer has no user
token. It accepts either:

- header `x-cron-secret` equal to the Vault secret `apply_requests_cron`
  (the same secret the other timers use), or
- a signed-in owner session.

When the owner wants a daily run, a later migration can call this function
with pg_net. A reasonable time is 6:00am America/Los_Angeles. That job is
not part of this change and must not be added without his okay.

Webhook URL, for the WHOOP app, is separate:

`https://rivhgutksyddeckieknc.supabase.co/functions/v1/whoop-webhook`

Use webhook model version v2.
