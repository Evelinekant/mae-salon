// MAE Salon – agenda-abonnement voor Apple Agenda (alleen goedgekeurde afspraken).
// ?link=1  (met de inlog van de app) -> geeft het geheime abonnementsadres terug
// ?t=<geheim>                       -> de agenda zelf (.ics), die Apple Agenda regelmatig ophaalt
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET,OPTIONS" };
const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...cors, "Content-Type": "application/json" } });
const DUUR: Record<string, number> = { "wb-verven": 15, "wb-hars": 20, "wb-ep": 20, "wp-verven": 15, "lash": 45, "lash-v": 60, "lip": 10, "kin": 10, "wangen": 10, "hals": 10 };
const NAMEN: Record<string, string> = { "wb-verven": "wenkbrauwen verven", "wb-hars": "wenkbrauwen harsen", "wb-ep": "wenkbrauwen epileren", "wp-verven": "wimpers verven", "lash": "lashlift", "lash-v": "lashlift met verven", "lip": "bovenlip", "kin": "kin", "wangen": "wangen", "hals": "hals" };
const esc = (s: string) => String(s || "").replace(/\\/g, "\\\\").replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\r?\n/g, "\\n");
const fold = (l: string) => { const out: string[] = []; let s = l; while (s.length > 70) { out.push(s.slice(0, 70)); s = " " + s.slice(70); } out.push(s); return out.join("\r\n"); };
const pad = (n: number) => String(n).padStart(2, "0");

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    let geheim = "";
    try { geheim = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch (_) { /* leeg */ }
    if (!geheim) geheim = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
    const base = Deno.env.get("SUPABASE_URL")!;
    const sb = createClient(base, geheim, { auth: { persistSession: false } });
    const url = new URL(req.url);

    // geheim token (eenmalig gemaakt)
    let { data: st } = await sb.from("mae_push_state").select("data").eq("id", "agenda").maybeSingle();
    if (!st) {
      const tok = Array.from(crypto.getRandomValues(new Uint8Array(24)), (b) => b.toString(16).padStart(2, "0")).join("");
      const { error } = await sb.from("mae_push_state").insert({ id: "agenda", data: { token: tok } });
      if (error) return json({ error: error.message }, 500);
      ({ data: st } = await sb.from("mae_push_state").select("data").eq("id", "agenda").maybeSingle());
    }
    const token = st!.data.token as string;

    if (url.searchParams.get("link")) {
      const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
      const { data: u, error } = await sb.auth.getUser(jwt);
      if (error || !u?.user?.email) return json({ error: "niet ingelogd" }, 401);
      const { data: ok } = await sb.from("toegang").select("email").ilike("email", u.user.email).maybeSingle();
      if (!ok) return json({ error: "geen toegang" }, 403);
      const https = `${base}/functions/v1/mae-agenda?t=${token}`;
      return json({ https, webcal: https.replace(/^https:/, "webcal:") });
    }

    if (url.searchParams.get("t") !== token) return new Response("Niet gevonden", { status: 404 });

    const { data: afs } = await sb.from("docs").select("id,data").eq("collection", "afspraken");
    const nu = new Date();
    const stamp = `${nu.getUTCFullYear()}${pad(nu.getUTCMonth() + 1)}${pad(nu.getUTCDate())}T${pad(nu.getUTCHours())}${pad(nu.getUTCMinutes())}00Z`;
    const regels = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//MAE Beaute//Salon//NL", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
      "X-WR-CALNAME:MAE Beauté afspraken", "X-WR-TIMEZONE:Europe/Amsterdam", "REFRESH-INTERVAL;VALUE=DURATION:PT15M", "X-PUBLISHED-TTL:PT15M"];
    for (const a of afs || []) {
      const d = a.data || {};
      if (!/^\d{4}-\d{2}-\d{2}$/.test(d.date || "") || !/^\d{2}:\d{2}$/.test(d.time || "")) continue;
      const items: string[] = Array.isArray(d.items) ? d.items : [];
      const duur = items.reduce((s, i) => s + (DUUR[i] || 0), 0) || 60;
      const [y, mo, da] = d.date.split("-").map(Number);
      const [h, mi] = d.time.split(":").map(Number);
      const start = new Date(Date.UTC(y, mo - 1, da, h, mi));
      const eind = new Date(start.getTime() + duur * 60000);
      const f = (x: Date) => `${x.getUTCFullYear()}${pad(x.getUTCMonth() + 1)}${pad(x.getUTCDate())}T${pad(x.getUTCHours())}${pad(x.getUTCMinutes())}00`;
      const wat = d.desc || items.map((i) => NAMEN[i] || i).join(" + ");
      regels.push("BEGIN:VEVENT", `UID:${a.id}@maebeaute.nl`, `DTSTAMP:${stamp}`, `DTSTART:${f(start)}`, `DTEND:${f(eind)}`,
        fold(`SUMMARY:${esc("MAE · " + (d.client || "Klant"))}`), fold(`DESCRIPTION:${esc(wat + (d.note ? "\n" + d.note : ""))}`), "END:VEVENT");
    }
    regels.push("END:VCALENDAR");
    return new Response(regels.join("\r\n") + "\r\n", { headers: { ...cors, "Content-Type": "text/calendar; charset=utf-8", "Cache-Control": "no-cache" } });
  } catch (e) {
    return json({ error: String(e) }, 500);
  }
});
