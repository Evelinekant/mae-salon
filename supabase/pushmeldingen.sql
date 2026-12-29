-- MAE Salon · pushmelding bij een nieuwe aanvraag via de website.
-- Verandert of verwijdert GEEN bestaande gegevens.
-- 1. Plek voor de sleutels en welke aanvragen al gemeld zijn (alleen de server kan erbij).
create table if not exists public.mae_push_state (id text primary key, data jsonb not null default '{}'::jsonb);
alter table public.mae_push_state enable row level security;
revoke all on public.mae_push_state from anon, authenticated;
-- 2. Bij een nieuwe aanvraag de functie mae-push aanroepen.
create extension if not exists pg_net;
create or replace function public.mae_push_notify()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.collection = 'aanvragen' then
    perform net.http_post(
      url := 'https://veaoqkfdjkhqngllkfxw.supabase.co/functions/v1/mae-push',
      body := '{}'::jsonb,
      headers := '{"Content-Type":"application/json"}'::jsonb);
  end if;
  return new;
end;
$$;
drop trigger if exists mae_push_trg on public.docs;
create trigger mae_push_trg after insert on public.docs
for each row execute function public.mae_push_notify();
-- 3. De pushfunctie (server) mag bij zijn eigen tabel en de aanvragen/aanmeldingen lezen.
grant select, insert, update on public.mae_push_state to service_role;
grant select, delete on public.docs to service_role;
-- 4. Agenda-abonnement (functie mae-agenda) mag controleren of iemand toegang heeft.
grant select on public.toegang to service_role;
