-- MAE Beauté · online boeken via de website
-- Plak dit één keer in Supabase > SQL Editor > New query en klik op Run.
-- Het verandert of verwijdert GEEN bestaande gegevens. Het voegt alleen twee functies toe.
--
-- Hoe het werkt:
--  * In de MAE Salon-app zet Eveline tijden open (collectie 'tijden' in de tabel docs).
--  * Bezoekers van de website mogen ALLEEN:
--      1. zien welke tijden vrij zijn (datum + tijd, geen namen);
--      2. een aanvraag sturen (komt in collectie 'aanvragen').
--  * Verder kunnen bezoekers niets lezen of veranderen; de tabel docs blijft afgeschermd.

-- 1. Vrije tijden: open gezet, vanaf morgen, max. 60 dagen vooruit,
--    niet al aangevraagd en er staat nog geen afspraak op dat moment.
create or replace function public.mae_vrije_tijden()
returns table(datum text, tijd text)
language sql
stable
security definer
set search_path = public
as $$
  select s.data->>'date', s.data->>'time'
  from public.docs s
  where s.collection = 'tijden'
    and (s.data->>'date') >  to_char((now() at time zone 'Europe/Amsterdam')::date, 'YYYY-MM-DD')
    and (s.data->>'date') <= to_char((now() at time zone 'Europe/Amsterdam')::date + 60, 'YYYY-MM-DD')
    and not exists (
      select 1 from public.docs a
      where a.collection = 'aanvragen'
        and a.data->>'status' = 'nieuw'
        and a.data->>'date' = s.data->>'date'
        and a.data->>'time' = s.data->>'time')
    and not exists (
      select 1 from public.docs f
      where f.collection = 'afspraken'
        and f.data->>'date' = s.data->>'date'
        and f.data->>'time' = s.data->>'time')
  order by 1, 2;
$$;

-- 2. Afspraak aanvragen vanaf de website.
create or replace function public.mae_vraag_aan(
  p_naam text, p_tel text, p_items text[], p_datum text, p_tijd text, p_notitie text default '')
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_naam text := btrim(coalesce(p_naam, ''));
  v_tel  text := regexp_replace(coalesce(p_tel, ''), '[^0-9+]', '', 'g');
  v_not  text := btrim(coalesce(p_notitie, ''));
begin
  if length(v_naam) < 2 or length(v_naam) > 60 then raise exception 'naam'; end if;
  if v_tel !~ '^(06[0-9]{8}|\+316[0-9]{8}|00316[0-9]{8})$' then raise exception 'telefoon'; end if;
  if coalesce(array_length(p_items, 1), 0) not between 1 and 8
     or not (p_items <@ array['wb-verven','wb-hars','wb-ep','wp-verven','lash','lash-v','lip','kin','wangen','hals'])
  then raise exception 'behandeling'; end if;
  if length(v_not) > 300 then raise exception 'notitie'; end if;

  -- één aanvraag tegelijk verwerken, zodat niemand dezelfde tijd dubbel boekt
  perform pg_advisory_xact_lock(hashtext('mae_boeken'));

  if not exists (select 1 from public.mae_vrije_tijden() v where v.datum = p_datum and v.tijd = p_tijd) then
    raise exception 'bezet';
  end if;
  -- tegen spam: max. 2 open aanvragen per telefoonnummer en 40 in totaal
  if (select count(*) from public.docs where collection = 'aanvragen' and data->>'status' = 'nieuw' and data->>'phone' = v_tel) >= 2
     or (select count(*) from public.docs where collection = 'aanvragen' and data->>'status' = 'nieuw') >= 40
  then raise exception 'teveel'; end if;

  insert into public.docs (collection, id, data, updated_at)
  values ('aanvragen', gen_random_uuid()::text,
          jsonb_build_object('name', v_naam, 'phone', v_tel, 'items', to_jsonb(p_items),
                             'date', p_datum, 'time', p_tijd, 'note', v_not,
                             'status', 'nieuw', 'created', now()),
          now());
  return 'ok';
end;
$$;

-- 3. Alleen deze twee functies mogen door de website gebruikt worden.
revoke all on function public.mae_vrije_tijden() from public;
revoke all on function public.mae_vraag_aan(text, text, text[], text, text, text) from public;
grant execute on function public.mae_vrije_tijden() to anon, authenticated;
grant execute on function public.mae_vraag_aan(text, text, text[], text, text, text) to anon, authenticated;
