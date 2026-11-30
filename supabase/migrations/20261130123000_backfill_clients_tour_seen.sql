-- Backfill clients.tour_seen from client_records.data.tourSeen.
--
-- The app used to write the how-to "seen" flags only into the JSON blob.
-- The clients.tour_seen column, which is returned on the first dashboard
-- paint, stayed empty, so the tours could replay on every open. The app
-- now writes both places. This copies any flags already stored in the blob.
-- Do not apply this without the owner's okay.

update public.clients as c
set tour_seen = coalesce(c.tour_seen, '{}'::jsonb)
  || coalesce(r.data->'tourSeen', '{}'::jsonb)
from public.client_records as r
where r.profile_id = c.profile_id
  and r.data ? 'tourSeen'
  and coalesce(c.tour_seen, '{}'::jsonb)
    is distinct from (
      coalesce(c.tour_seen, '{}'::jsonb)
      || coalesce(r.data->'tourSeen', '{}'::jsonb)
    );
