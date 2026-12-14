-- Delivery status for a chat text. Do not apply this to the live database
-- until the owner says so. Take a backup first. Safe to run more than once.
-- It does not send a text and it does not change Twilio.
--
-- sms_log.message_id ties a carrier id to the chat message it came from.
-- Null on texts that are not a 1:1 chat message. The column is an id only.
-- chat_auto_reply_sms gains the carrier id, the delivery status, and when
-- that status last moved forward. The sender can already read this table.
-- The new columns ride that same select policy. No phone number, email, or
-- message text is added.
--
-- chat_delivery_status is a narrow read of those three fields for messages
-- the caller sent, or for the owner. It does not read contact columns.
--
-- This migration creates no table. Default privileges on this database
-- grant anon and authenticated extra rights on a new table, and on this
-- Postgres 17 database ALL includes MAINTAIN. There is no new table, so
-- there is no MAINTAIN grant to revoke. The new function does get EXECUTE
-- for public, anon, and authenticated from default privileges. Those are
-- revoked below, then execute is granted back to authenticated only.

alter table public.sms_log
  add column if not exists message_id uuid;

alter table public.sms_log
  drop constraint if exists sms_log_message_id_fkey;

alter table public.sms_log
  add constraint sms_log_message_id_fkey
  foreign key (message_id) references public.messages (id) on delete set null;

create index if not exists sms_log_message_id_idx
  on public.sms_log (message_id);

comment on column public.sms_log.message_id is
  'Chat message this text belongs to, when it was sent from a 1:1 chat. Null for other texts. An id only. No contact details.';

alter table public.chat_auto_reply_sms
  add column if not exists sms_sid text;

alter table public.chat_auto_reply_sms
  add column if not exists sms_status text;

alter table public.chat_auto_reply_sms
  add column if not exists sms_status_at timestamptz;

alter table public.chat_auto_reply_sms
  drop constraint if exists chat_auto_reply_sms_sms_sid_len;

alter table public.chat_auto_reply_sms
  add constraint chat_auto_reply_sms_sms_sid_len
  check (sms_sid is null or char_length(sms_sid) between 10 and 64);

alter table public.chat_auto_reply_sms
  drop constraint if exists chat_auto_reply_sms_sms_status_check;

alter table public.chat_auto_reply_sms
  add constraint chat_auto_reply_sms_sms_status_check
  check (
    sms_status is null
    or sms_status in (
      'accepted',
      'queued',
      'sending',
      'sent',
      'delivered',
      'undelivered',
      'failed',
      'canceled'
    )
  );

create unique index if not exists chat_auto_reply_sms_sms_sid_uidx
  on public.chat_auto_reply_sms (sms_sid)
  where sms_sid is not null;

comment on column public.chat_auto_reply_sms.sms_sid is
  'Carrier id for the text of this chat message. Not a contact detail.';

comment on column public.chat_auto_reply_sms.sms_status is
  'Carrier delivery status. Moves forward only: queued, then sent, then delivered. undelivered, failed, and canceled stay. Not a read receipt.';

comment on column public.chat_auto_reply_sms.sms_status_at is
  'When sms_status last moved forward.';

-- Narrow read. The table select policy already lets the sender (and the
-- owner) read the row. This returns only the delivery fields.
create or replace function public.chat_delivery_status(p_message_ids uuid[])
returns table (
  message_id uuid,
  sms_status text,
  sms_status_at timestamptz
)
language sql
stable
security definer
set search_path to 'public'
as $$
  select c.message_id, c.sms_status, c.sms_status_at
  from public.chat_auto_reply_sms c
  join public.messages m on m.id = c.message_id
  where (select auth.uid()) is not null
    and p_message_ids is not null
    and c.message_id = any (p_message_ids[1:200])
    and (
      m.sender_id = (select auth.uid())
      or (select public.is_owner())
    );
$$;

comment on function public.chat_delivery_status(uuid[]) is
  'Delivery status for texts the caller sent, or all of them when the caller is the owner. Returns message id, status, and time. No contact details and no message text.';

revoke all on function public.chat_delivery_status(uuid[]) from public;
revoke all on function public.chat_delivery_status(uuid[]) from anon;
revoke all on function public.chat_delivery_status(uuid[]) from authenticated;
grant execute on function public.chat_delivery_status(uuid[]) to authenticated;

notify pgrst, 'reload schema';
