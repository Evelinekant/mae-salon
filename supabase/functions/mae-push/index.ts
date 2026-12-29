// MAE Salon – pushmelding naar Eveline's telefoon bij een nieuwe aanvraag via de website.
// Wordt aangeroepen door een database-trigger (nieuwe rij in docs, collectie 'aanvragen').
// ?key=1  -> geeft de publieke sleutel (voor 'Meldingen aanzetten' in de app)
// ?test=1 -> stuurt een testmelding, alleen naar een toestel dat zich al heeft aangemeld
// ?backup=1 -> maandelijkse back-up-herinnering (alleen met het geheime cron-token, via pg_cron)
// De sleutels worden de eerste keer zelf gemaakt en staan in tabel mae_push_state (alleen voor de server leesbaar).
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET,POST,OPTIONS" };
const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const DAG = new Intl.DateTimeFormat("nl-NL", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
const NAMEN: Record<string, string> = { "wb-verven": "wenkbrauwen verven", "wb-hars": "wenkbrauwen harsen", "wb-ep": "wenkbrauwen epileren", "wp-verven": "wimpers verven", "lash": "lashlift", "lash-v": "lashlift met verven", "lip": "bovenlip", "kin": "kin", "wangen": "wangen", "hals": "hals" };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    let geheim = "";
    try { geheim = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch (_) { /* leeg */ }
    if (!geheim) geheim = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, geheim, { auth: { persistSession: false } });
    let { data: k, error: fout } = await sb.from("mae_push_state").select("data").eq("id", "vapid").maybeSingle();
    if (fout) return json({ error: "lezen: " + fout.message }, 500);
    if (!k) {
      const v = webpush.generateVAPIDKeys();
      const { error: f2 } = await sb.from("mae_push_state").insert({ id: "vapid", data: v });
      if (f2) return json({ error: "opslaan: " + f2.message }, 500);
      ({ data: k } = await sb.from("mae_push_state").select("data").eq("id", "vapid").maybeSingle());
    }
    const keys = k!.data as { publicKey: string; privateKey: string };
    const url = new URL(req.url);
    if (url.searchParams.get("key")) return json({ key: keys.publicKey });
    webpush.setVapidDetails("https://maebeaute.nl", keys.publicKey, keys.privateKey);

    const { data: subs } = await sb.from("docs").select("id,data").eq("collection", "push");
    let doelen = (subs || []).filter((s) => s.data && s.data.sub && s.data.sub.endpoint);
    const berichten: { title: string; body: string; tag?: string }[] = [];

    if (url.searchParams.get("backup")) {
      const body = await req.json().catch(() => ({}));
      const { data: c } = await sb.from("mae_push_state").select("data").eq("id", "cron").maybeSingle();
      if (!c || !body.token || body.token !== c.data.token) return json({ error: "nee" }, 403);
      berichten.push({ title: "Back-up maken 💾", body: "Het is de 1e van de maand. Open de MAE-app en tik op Download back-up.", tag: "backup" });
    } else if (url.searchParams.get("test")) {
      const body = await req.json().catch(() => ({}));
      doelen = doelen.filter((s) => s.data.sub.endpoint === body.endpoint);
      if (!doelen.length) return json({ error: "onbekend toestel" }, 403);
      berichten.push({ title: "MAE Salon", body: "Meldingen staan aan ✓ Je krijgt voortaan een melding bij elke nieuwe aanvraag." });
    } else {
      const { data: av } = await sb.from("docs").select("id,data").eq("collection", "aanvragen");
      const { data: st } = await sb.from("mae_push_state").select("data").eq("id", "sent").maybeSingle();
      const sent: string[] = (st && st.data && st.data.ids) || [];
      const nieuw = (av || []).filter((a) => a.data && a.data.status === "nieuw" && !sent.includes(a.id));
      for (const a of nieuw) {
        const d = a.data;
        let wanneer = "";
        try { wanneer = DAG.format(new Date(d.date + "T00:00:00Z")) + " " + (d.time || ""); } catch (_) { wanneer = d.date || ""; }
        const wat = (Array.isArray(d.items) ? d.items : []).map((i: string) => NAMEN[i] || i).join(" + ");
        berichten.push({ title: "Nieuwe aanvraag 📅", body: `${d.name || "Iemand"} · ${wanneer}${wat ? "\n" + wat : ""}`, tag: a.id });
      }
      if (nieuw.length) {
        const ids = [...sent, ...nieuw.map((a) => a.id)].slice(-300);
        await sb.from("mae_push_state").upsert({ id: "sent", data: { ids } });
      }
    }

    let ok = 0;
    for (const s of doelen) for (const m of berichten) {
      try { await webpush.sendNotification(s.data.sub, JSON.stringify({ ...m, url: "./" })); ok++; }
      catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        if (code === 404 || code === 410) await sb.from("docs").delete().eq("collection", "push").eq("id", s.id);
      }
    }
    return json({ berichten: berichten.length, verstuurd: ok });
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
