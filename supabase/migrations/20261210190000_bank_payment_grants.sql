-- Do not apply this to the live database until the owner says so.
-- Take a backup first. This does not call Stripe and does not change a
-- client's plans by itself.
--
-- A bank payment stays "processing" for days. The webhook grants the plan
-- immediately and writes one row here so a later failure can remove only
-- that grant. The row stores the PaymentIntent id, the plan id, and a
-- snapshot of the plan fields that grant changed. It does not store an
-- email, phone, or address.
--
-- Signed-in users do not read this table. The profile shows "Bank payment
-- processing" from clients.plans, which the app already loads. Default
-- privileges on this database grant anon and authenticated extra rights
-- on a new table, including MAINTAIN. Those are revoked below. There is
-- no policy: with row security on and no policy, anon and authenticated
-- cannot see a row even if a grant is added later by mistake. service_role
-- (the webhook) bypasses row security.

create table if not exists public.plan_payment_grants (
  payment_intent_id text primary key,
  profile_id uuid not null references public.profiles (id) on delete cascade,
  plan_id text not null,
  status text not null,
  snapshot jsonb not null default '{}'::jsonb,
  granted_at timestamptz,
  settled_at timestamptz,
  created_at timestamptz not null default now(),
  constraint plan_payment_grants_intent_len check (char_length(payment_intent_id) between 1 and 255),
  constraint plan_payment_grants_plan_len check (char_length(plan_id) between 1 and 200),
  constraint plan_payment_grants_status check (status in ('processing', 'succeeded', 'revoked'))
);

comment on table public.plan_payment_grants is
  'Links a plan grant to the Stripe PaymentIntent that paid for it. No email, phone, or address is stored here.';

create index if not exists plan_payment_grants_processing_idx
  on public.plan_payment_grants (profile_id, plan_id)
  where status = 'processing';

alter table public.plan_payment_grants enable row level security;

revoke all on table public.plan_payment_grants from public, anon, authenticated;
revoke maintain on table public.plan_payment_grants from anon, authenticated;
grant all on table public.plan_payment_grants to service_role;

notify pgrst, 'reload schema';
