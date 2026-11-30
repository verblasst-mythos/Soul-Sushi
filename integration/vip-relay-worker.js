// Soul Sushi – Cloudflare Worker für VIP-Anträge (Webhook-Relay).
// Supabase ruft diesen Worker auf (POST /notify, Geheimwort im Header), der Worker baut die Discord-Nachricht
// und schickt sie an den geheimen Webhook des VIP-Kanals. Die Webhook-URL steht NUR hier (Secret), nie in der Datenbank.
// Secrets (Worker -> Settings -> Variables and Secrets):
//   DISCORD_WEBHOOK_URL = Webhook-URL des neuen VIP-Kanals
//   RELAY_SECRET        = langer Zufallswert (derselbe wie 'relay_secret' in Supabase)
//   TEAM_ROLE_ID        = optional, Rolle die bei neuen Anträgen gepingt wird

const COLORS = { Offen: 0xf5c77e, Akzeptiert: 0x2ecc71, Warteliste: 0xe67e22, Abgelehnt: 0xc82333 };
const clip = (s, n) => String(s == null ? '' : s).slice(0, n);

function embed(r, extraFooter) {
  return {
    title: `📝 VIP-Antrag #${r.id}`,
    color: COLORS[r.status] || COLORS.Offen,
    fields: [
      { name: 'Kunde', value: clip(r.username, 100) || '–', inline: true },
      { name: 'Stufe', value: clip(r.tier, 100) || '–', inline: true },
      { name: 'Handy', value: clip(r.phone, 60) || '–', inline: true },
      { name: 'Status', value: clip(r.status, 40) || '–', inline: false }
    ],
    footer: { text: extraFooter || 'Bearbeiten & chatten: Staff-Bereich der Website → Tab „💬 VIP-Anträge“' },
    timestamp: new Date().toISOString()
  };
}

export default {
  async fetch(req, env) {
    if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });
    if (new URL(req.url).pathname !== '/notify') return new Response('Not found', { status: 404 });
    if (req.headers.get('X-Relay-Secret') !== env.RELAY_SECRET) return new Response('Forbidden', { status: 403 });
    const d = await req.json().catch(() => null);
    if (!d || !d.request) return new Response('Bad request', { status: 400 });
    const r = d.request;
    const msg = d.message || {};
    let body;

    if (d.event === 'new') {
      body = { content: env.TEAM_ROLE_ID ? `<@&${env.TEAM_ROLE_ID}> neuer VIP-Antrag` : undefined,
               allowed_mentions: env.TEAM_ROLE_ID ? { roles: [env.TEAM_ROLE_ID] } : { parse: [] },
               embeds: [embed(r)] };
    } else if (d.event === 'msg') {
      body = { content: clip(`💬 **${clip(msg.author, 60)}** (Antrag #${r.id}, ${clip(r.tier, 40)}): ${msg.body}`, 1900), allowed_mentions: { parse: [] } };
    } else if (d.event === 'team_msg') {
      body = { content: clip(`🛠️ **${clip(msg.author, 60)}** an ${clip(r.username, 60)} (Antrag #${r.id}): ${msg.body}`, 1900), allowed_mentions: { parse: [] } };
    } else if (d.event === 'decision') {
      body = { embeds: [embed(r, `Entschieden von ${clip(d.by, 60) || 'Team'}${r.status === 'Akzeptiert' ? ' – VIP-Stufe noch im Staff-Bereich eintragen' : ''}`)], allowed_mentions: { parse: [] } };
    } else {
      return new Response('Unknown event', { status: 400 });
    }

    body.username = 'Soul Sushi VIP';
    const res = await fetch(env.DISCORD_WEBHOOK_URL, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    return new Response(res.ok ? 'ok' : 'discord ' + res.status, { status: res.ok ? 200 : 502 });
  }
};
