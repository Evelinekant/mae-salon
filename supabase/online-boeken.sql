-- MAE Beauté · online boeken via de website
-- Plak dit één keer in Supabase > SQL Editor > New query en klik op Run.
-- Het verandert of verwijdert GEEN bestaande gegevens. Het voegt alleen functies toe.
--
-- Hoe het werkt:
--  * In de MAE Salon-app zet Eveline dagen open (collectie 'dagen' in de tabel docs):
--      { date: '2027-01-12', from: '09:00', to: '17:00', max: 2 }   (max leeg = geen maximum)
--  * Elke behandeling heeft een duur (zie mae_duur). Klanten kunnen elk kwartier beginnen,
--    zolang de behandeling binnen de open tijd past en niet botst met een afspraak of aanvraag.
--    Tussen twee klanten zit altijd minimaal 30 minuten (opruimen; er is geen wachtkamer).
--  * Staat het maximum aantal klanten voor die dag vol, dan is de hele dag dicht.
--  * Bezoekers van de website mogen ALLEEN:
--      1. de open dagen zien met de bezette tijdvakken (geen namen);
--      2. een aanvraag sturen (komt in collectie 'aanvragen').
--  * Verder kunnen bezoekers niets lezen of veranderen; de tabel docs blijft afgeschermd.

-- 0. Hulpjes: duur van behandelingen (minuten) en 'HH:MM' naar minuten.
create or replace function public.mae_duur(p_items jsonb)
returns int
language sql
immutable
as $$
  select coalesce(nullif(sum(d.m), 0), 60)::int
  from jsonb_array_elements_text(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end) i(id)
  left join (values ('wb-verven',15),('wb-hars',20),('wb-ep',20),('wp-verven',15),('lash',45),('lash-v',60),
                    ('lip',10),('kin',10),('wangen',10),('hals',10)) d(id, m) on d.id = i.id;
$$;

create or replace function public.mae_min(p text)
returns int
language sql
immutable
as $$
  select case when p ~ '^\d{2}:\d{2}$' then split_part(p, ':', 1)::int * 60 + split_part(p, ':', 2)::int end;
$$;

-- 1. Agenda: open dagen (vanaf morgen, max. 6 maanden vooruit) met bezette tijdvakken en of de dag vol is.
create or replace function public.mae_agenda()
returns table(datum text, van text, tot text, bezet jsonb, vol boolean)
language sql
stable
security definer
set search_path = public
as $$
  with dg as (
    select s.data->>'date' as datum, s.data->>'from' as van, s.data->>'to' as tot,
           case when (s.data->>'max') ~ '^\d+$' then (s.data->>'max')::int end as mx
    from public.docs s
    where s.collection = 'dagen'
      and (s.data->>'date') >  to_char((now() at time zone 'Europe/Amsterdam')::date, 'YYYY-MM-DD')
      and (s.data->>'date') <= to_char((now() at time zone 'Europe/Amsterdam')::date + 186, 'YYYY-MM-DD')
      and public.mae_min(s.data->>'from') < public.mae_min(s.data->>'to')
  ),
  bz as (
    select f.data->>'date' as datum, public.mae_min(f.data->>'time') as b, public.mae_duur(f.data->'items') as d
    from public.docs f where f.collection = 'afspraken'
    union all
    select a.data->>'date', public.mae_min(a.data->>'time'), public.mae_duur(a.data->'items')
    from public.docs a where a.collection = 'aanvragen' and a.data->>'status' = 'nieuw'
  )
  select dg.datum, dg.van, dg.tot,
         coalesce((select jsonb_agg(jsonb_build_array(bz.b, bz.b + bz.d) order by bz.b)
                   from bz where bz.datum = dg.datum and bz.b is not null), '[]'::jsonb),
         (dg.mx is not null and (select count(*) from bz where bz.datum = dg.datum) >= dg.mx)
  from dg
  order by 1;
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
  v_start int := public.mae_min(p_tijd);
  v_duur int;
  v_dag record;
begin
  if length(v_naam) < 2 or length(v_naam) > 60 then raise exception 'naam'; end if;
  if v_tel !~ '^(06[0-9]{8}|\+316[0-9]{8}|00316[0-9]{8})$' then raise exception 'telefoon'; end if;
  if coalesce(array_length(p_items, 1), 0) not between 1 and 8
     or not (p_items <@ array['wb-verven','wb-hars','wb-ep','wp-verven','lash','lash-v','lip','kin','wangen','hals'])
  then raise exception 'behandeling'; end if;
  if length(v_not) > 300 then raise exception 'notitie'; end if;
  if v_start is null or v_start % 15 <> 0 then raise exception 'bezet'; end if;
  v_duur := public.mae_duur(to_jsonb(p_items));

  -- één aanvraag tegelijk verwerken, zodat niemand dezelfde tijd dubbel boekt
  perform pg_advisory_xact_lock(hashtext('mae_boeken'));

  select * into v_dag from public.mae_agenda() g where g.datum = p_datum;
  if not found or v_dag.vol
     or v_start < public.mae_min(v_dag.van)
     or v_start + v_duur > public.mae_min(v_dag.tot)
     or exists (select 1 from jsonb_array_elements(v_dag.bezet) b
                where v_start < (b->>1)::int + 30 and (b->>0)::int < v_start + v_duur + 30)
  then raise exception 'bezet'; end if;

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
revoke all on function public.mae_agenda() from public;
revoke all on function public.mae_vraag_aan(text, text, text[], text, text, text) from public;
grant execute on function public.mae_agenda() to anon, authenticated;
grant execute on function public.mae_vraag_aan(text, text, text[], text, text, text) to anon, authenticated;
