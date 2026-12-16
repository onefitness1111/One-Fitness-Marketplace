-- Close a client's waiting booking-by-text question when a coach or the
-- owner writes to that client, or books that client.
--
-- Not applied to the live database by this change. Do not run it until
-- the owner says so. Safe to run more than once. It does not rewrite
-- existing rows and it does not charge a card. An old open question is
-- closed by chat-auto-reply-sms the next time that client messages.
--
-- The chat function also closes the question when it sees a staff
-- message. This trigger is what covers an in-app message, which does not
-- always call that function, and a booking the app inserts directly.
-- Automatic notes (who = 'auto') are the business's own booking replies,
-- so they do not close the question they just opened.

create or replace function public.close_text_booking_on_staff_message()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor text;
begin
  if new.client_id is null or new.sender_id is null then
    return new;
  end if;
  if new.who = 'auto' then
    return new;
  end if;
  if new.sender_id = new.client_id then
    return new;
  end if;
  select p.role into actor
  from public.profiles p
  where p.id = new.sender_id
    and p.deleted_at is null;
  if actor is distinct from 'coach' and actor is distinct from 'owner' then
    return new;
  end if;
  update public.text_booking_offers
     set status = 'superseded',
         resolved_at = now(),
         outcome = 'coach_replied'
   where client_id = new.client_id
     and status = 'open';
  return new;
end;
$$;

revoke all on function public.close_text_booking_on_staff_message() from public, anon, authenticated;
grant execute on function public.close_text_booking_on_staff_message() to service_role;

drop trigger if exists trg_close_text_booking_on_staff_message on public.messages;
create trigger trg_close_text_booking_on_staff_message
  after insert on public.messages
  for each row
  execute function public.close_text_booking_on_staff_message();

create or replace function public.close_text_booking_on_staff_booking()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  actor text;
begin
  if new.client_id is null or new.cancelled_at is not null then
    return new;
  end if;
  select p.role into actor
  from public.profiles p
  where p.id = auth.uid()
    and p.deleted_at is null;
  if actor is distinct from 'coach' and actor is distinct from 'owner' then
    return new;
  end if;
  update public.text_booking_offers
     set status = 'superseded',
         resolved_at = now(),
         outcome = 'coach_booked'
   where client_id = new.client_id
     and status = 'open';
  return new;
end;
$$;

revoke all on function public.close_text_booking_on_staff_booking() from public, anon, authenticated;
grant execute on function public.close_text_booking_on_staff_booking() to service_role;

drop trigger if exists trg_close_text_booking_on_staff_booking on public.bookings;
create trigger trg_close_text_booking_on_staff_booking
  after insert on public.bookings
  for each row
  execute function public.close_text_booking_on_staff_booking();
