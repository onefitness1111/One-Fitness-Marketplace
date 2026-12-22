-- Owner/admin retries of a failed Stripe invoice.
--
-- Do not apply this to the live database until go-live. Safe to run more
-- than once. It does not call Stripe and does not charge anyone.
--
-- invoice_retry_locks stops two retries of the same invoice from running
-- at the same time. A lock older than two minutes is treated as stale.
-- invoice_payment_retry_audit records who retried, when (UTC), which
-- invoice and client, and the outcome.
--
-- Signed-in users do not read these tables. Default privileges on this
-- database grant anon and authenticated extra rights on a new table,
-- including MAINTAIN. Those are revoked below. Row security is on and
-- there is no policy, so a later grant still shows them nothing.
-- service_role (the retry-invoice-payment function) bypasses row security.

create table if not exists public.invoice_retry_locks (
  invoice_id text primary key,
  locked_by uuid not null references public.profiles (id) on delete cascade,
  locked_at timestamptz not null default timezone('utc', now()),
  constraint invoice_retry_locks_id_len check (char_length(invoice_id) between 3 and 255)
);

comment on table public.invoice_retry_locks is
  'One in-flight owner/admin retry per Stripe invoice. No contact details.';

alter table public.invoice_retry_locks enable row level security;

revoke all on table public.invoice_retry_locks from public, anon, authenticated;
revoke maintain on table public.invoice_retry_locks from anon, authenticated;
grant all on table public.invoice_retry_locks to service_role;

create table if not exists public.invoice_payment_retry_audit (
  id uuid primary key default gen_random_uuid(),
  invoice_id text not null,
  client_id uuid not null references public.profiles (id) on delete cascade,
  admin_user_id uuid not null references public.profiles (id) on delete restrict,
  admin_name text,
  outcome text not null,
  decline_reason text,
  hosted_invoice_url text,
  stripe_payment_intent_id text,
  created_at timestamptz not null default timezone('utc', now()),
  constraint invoice_payment_retry_audit_invoice_len check (char_length(invoice_id) between 3 and 255),
  constraint invoice_payment_retry_audit_outcome check (outcome in (
    'succeeded',
    'declined',
    'processing',
    'needs_customer_action',
    'rejected'
  ))
);

comment on table public.invoice_payment_retry_audit is
  'Who retried a failed Stripe invoice, when (UTC), and the outcome. No card numbers.';

comment on column public.invoice_payment_retry_audit.admin_name is
  'Display name of the owner or admin who triggered the retry. Not a client contact field.';

comment on column public.invoice_payment_retry_audit.created_at is
  'UTC timestamp of the retry attempt.';

create index if not exists invoice_payment_retry_audit_invoice_idx
  on public.invoice_payment_retry_audit (invoice_id, created_at desc);

create index if not exists invoice_payment_retry_audit_client_idx
  on public.invoice_payment_retry_audit (client_id, created_at desc);

alter table public.invoice_payment_retry_audit enable row level security;

revoke all on table public.invoice_payment_retry_audit from public, anon, authenticated;
revoke maintain on table public.invoice_payment_retry_audit from anon, authenticated;
grant all on table public.invoice_payment_retry_audit to service_role;
