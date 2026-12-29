# MAE Salon – administratie-app van Eveline (MAE Beauté)

Schrijf en praat altijd in het Nederlands, kort en duidelijk. De gebruiker is Eveline (geen programmeur).

## Wat dit is
Een salon-app (PWA) voor MAE Beauté, schoonheidssalon van Eveline in Rijswijk (Noord-Brabant).
Gemaakte behandelingen, klanten met notities en telefoonnummer, cadeaubonnen, uitgaven, aankomende afspraken,
herinneringen (WhatsApp-tekst en agenda-melding via .ics), prijsopgaves voor klanten, fooi, KOR-meter en Excel-export.

## Techniek
- Alles staat in één bestand: `index.html` (HTML, CSS en JavaScript, geen build-stap, geen frameworks).
- Iconen: `icon-180.png` (iPhone), `icon-192.png`, `icon-512.png`; app-instellingen in `manifest.webmanifest`.
- Database: Supabase, één tabel `public.docs (collection, id, data jsonb)`. Collecties: `tx` (behandelingen/uitgaven,
  kind `in`/`out`/`noshow`), `klanten`, `afspraken`, `bonnen`, `aanvragen` (van de website), `dagen` (open dagen met
  tijdblokken) en `instellingen` (`rooster` = vaste weekdagen, `boeken` = hoe ver van tevoren, `minv`). In `index.html` zit een klein laagje (`makeDb()`)
  dat de database aanspreekt via de Supabase REST-API.
- Inloggen via Supabase Auth (e-mail + wachtwoord). Alleen e-mailadressen in tabel `public.toegang` mogen data zien (RLS).
- De Supabase-URL en de **publishable** key staan bovenin `index.html` (CFG_URL / CFG_KEY). Die mogen openbaar zijn.
  Zet NOOIT de secret/service_role key of het databasewachtwoord in deze repo.
- Prijzen: `PRICES` in index.html. Tot en met 31 december 2026 gelden de prijzen van 2026, vanaf 1 januari 2027 de nieuwe. De prijs hangt af van de datum van de afspraak (ook als die al in 2026 is ingepland); uitzonderingen past Eveline bij het afrekenen zelf aan.

## Online zetten
Netlify is gekoppeld aan deze GitHub-repo. Een push naar `main` zet de app automatisch online, maar alleen als de app-bestanden in de hoofdmap veranderen (zie `ignore` in `netlify.toml`). Elke online-zetting kost 15 van de 300 gratis credits per maand: verzamel app-wijzigingen en push ze in één keer. Wijzigingen in `website/` en `supabase/` zetten de app niet online.

De website (`website/`) staat op GitHub Pages op https://maebeaute.nl (gratis, geen credits):
`.github/workflows/website.yml` zet hem online bij elke push die iets in `website/` verandert.
Controleer na een push of de workflow gelukt is (GitHub > Actions). De oude Netlify-site `maebeaute` staat stil.

## Pushmeldingen
Nieuwe aanvraag via de website -> trigger `mae_push_trg` op `docs` -> Supabase Edge Function `mae-push`
(code in `supabase/functions/mae-push`, SQL in `supabase/pushmeldingen.sql`) -> melding op Eveline's telefoon.
Aanmeldingen van toestellen staan in collectie `push`. De sleutels staan in tabel `mae_push_state` (alleen server).
`sw.js` in de hoofdmap toont de melding.

## Apple Agenda
Edge Function `mae-agenda` (code in `supabase/functions/mae-agenda`) geeft een .ics-agenda met goedgekeurde afspraken.
Het geheime adres (token in `mae_push_state`, id `agenda`) haalt de app op via de knop "Koppelen" (alleen ingelogd).

## Werkwijze
- Verander alleen wat gevraagd wordt; laat bestaande functies werken.
- Controleer na een wijziging of het script geen syntaxfouten heeft.
- Verander of verwijder nooit gegevens in de database zonder dat Eveline daar eerst toestemming voor geeft.
- Na een push: vertel Eveline dat ze de app even moet sluiten en opnieuw openen. Een nieuw app-icoon verschijnt pas
  als ze de app van het beginscherm haalt en opnieuw toevoegt.
