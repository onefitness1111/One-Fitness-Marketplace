-- O5 follow-up: account deletion no longer touches the old coach-assignment
-- column on clients.
--
-- Clients are not assigned to a coach. delete-account and
-- delete-coach-account used to clear that column by hand before deleting a
-- coach, only because its foreign key to trainers was NO ACTION and would
-- otherwise block the delete. This makes the key ON DELETE SET NULL so the
-- database clears a leftover value itself, and the functions never read or
-- write the column.
--
-- Nothing is dropped and no row is changed. The column stays until the
-- owner okays the separate manual drop in supabase/manual/.
--
-- Order: apply this BEFORE deploying the delete-account and
-- delete-coach-account versions that stop clearing the column. Without it,
-- deleting a coach who is still listed on a client row would fail on the
-- foreign key.

do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'clients' and column_name = 'primary_trainer_id'
  ) then
    alter table public.clients drop constraint if exists clients_primary_trainer_id_fkey;
    alter table public.clients
      add constraint clients_primary_trainer_id_fkey
      foreign key (primary_trainer_id) references public.trainers(profile_id)
      on delete set null;
  end if;
end;
$$;
