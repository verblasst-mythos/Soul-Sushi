// Soul Sushi – Discord-Bot für VIP-Anträge als Cloudflare Worker (ohne Server, nur HTTP).
// Der Worker macht zwei Dinge:
//   POST /notify        <- kommt von der Datenbank (neuer Antrag, Chat-Nachricht, Statusänderung) -> postet/aktualisiert die Discord-Nachricht
//   POST /interactions  <- kommt von Discord (Button-Klicks, Antwort-Fenster) -> trägt Status/Antworten in die Datenbank ein
// Secrets (Worker -> Settings -> Variables and Secrets), Anleitung in VIP-BOT-ANLEITUNG.md:
//   DISCORD_BOT_TOKEN, DISCORD_PUBLIC_KEY, VIP_CHANNEL_ID, BOT_SECRET, SUPABASE_URL, SUPABASE_ANON_KEY
//   optional: TEAM_ROLE_ID  (Rolle, die bei neuen Anträgen gepingt wird)

const API = 'https://discord.com/api/v10';
const COLORS = { Offen: 0xf5c77e, Akzeptiert: 0x2ecc71, Warteliste: 0xe67e22, Abgelehnt: 0xc82333 };
const STATUS_BY_ACTION = { accept: 'Akzeptiert', wait: 'Warteliste', reject: 'Abgelehnt' };

export default {
  async fetch(req, env, ctx) {
    if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });
    const path = new URL(req.url).pathname;
    if (path === '/notify') return notify(req, env);
    if (path === '/interactions') return interactions(req, env, ctx);
    return new Response('Not found', { status: 404 });
  }
};

const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { 'Content-Type': 'application/json' } });
const clip = (s, n) => String(s || '').slice(0, n);

function embed(r) {
  const accepted = r.status === 'Akzeptiert';
  return {
    title: `📝 VIP-Antrag #${r.id}`,
    color: COLORS[r.status] || COLORS.Offen,
    fields: [
      { name: 'Kunde', value: clip(r.username, 100), inline: true },
      { name: 'Stufe', value: clip(r.tier, 100), inline: true },
      { name: 'Handy', value: clip(r.phone, 60), inline: true },
      { name: 'Status', value: r.status + (r.decidedBy ? ` (${clip(r.decidedBy, 50)})` : ''), inline: false }
    ],
    footer: { text: accepted ? 'Wichtig: VIP noch im Staff-Bereich der Website beim Kunden eintragen.' : 'Chat mit dem Kunden: Button „Antworten“ oder Staff-Bereich der Website.' }
  };
}

function buttons(id, status) {
  const reply = { type: 2, style: 1, label: '💬 Antworten', custom_id: `vip:reply:${id}` };
  if (status === 'Akzeptiert' || status === 'Abgelehnt') return [{ type: 1, components: [reply] }];
  return [{ type: 1, components: [
    { type: 2, style: 3, label: 'Akzeptieren', custom_id: `vip:accept:${id}` },
    { type: 2, style: 2, label: 'Warteliste', custom_id: `vip:wait:${id}` },
    { type: 2, style: 4, label: 'Ablehnen', custom_id: `vip:reject:${id}` },
    reply
  ] }];
}

async function discord(env, method, path, body) {
  const r = await fetch(API + path, {
    method,
    headers: { Authorization: `Bot ${env.DISCORD_BOT_TOKEN}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined
  });
  return r.ok ? r.json().catch(() => ({})) : null;
}

async function rpc(env, fn, args) {
  const r = await fetch(`${env.SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: `Bearer ${env.SUPABASE_ANON_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args)
  });
  return r.json().catch(() => null);
}

function reply(env, r, text) {
  const body = { content: clip(text, 1900), allowed_mentions: { parse: [] } };
  if (r.discordMessageId) body.message_reference = { message_id: r.discordMessageId, fail_if_not_exists: false };
  return discord(env, 'POST', `/channels/${r.discordChannelId || env.VIP_CHANNEL_ID}/messages`, body);
}

async function notify(req, env) {
  if (req.headers.get('X-Bot-Secret') !== env.BOT_SECRET) return new Response('Forbidden', { status: 403 });
  const d = await req.json().catch(() => null);
  if (!d || !d.request) return new Response('Bad request', { status: 400 });
  const r = d.request;

  if (d.event === 'new') {
    const m = await discord(env, 'POST', `/channels/${env.VIP_CHANNEL_ID}/messages`, {
      content: env.TEAM_ROLE_ID ? `<@&${env.TEAM_ROLE_ID}> neuer VIP-Antrag` : undefined,
      allowed_mentions: env.TEAM_ROLE_ID ? { roles: [env.TEAM_ROLE_ID] } : { parse: [] },
      embeds: [embed(r)], components: buttons(r.id, r.status)
    });
    if (m && m.id) await rpc(env, 'api_bot_vip_set_discord', { p_secret: env.BOT_SECRET, p_request_id: r.id, p_message_id: m.id, p_channel_id: m.channel_id });
  } else if (d.event === 'msg') {
    await reply(env, r, `💬 **${clip(d.message.author, 60)}:** ${d.message.body}`);
  } else if (d.event === 'team_msg') {
    await reply(env, r, `🛠️ **Team (${clip(d.message.author, 60)}) via Website:** ${d.message.body}`);
  } else if (d.event === 'decision' && r.discordMessageId) {
    await discord(env, 'PATCH', `/channels/${r.discordChannelId || env.VIP_CHANNEL_ID}/messages/${r.discordMessageId}`,
      { embeds: [embed({ ...r, decidedBy: d.by })], components: buttons(r.id, r.status) });
  }
  return new Response('ok');
}

async function verify(publicKeyHex, sigHex, message) {
  const hex = h => Uint8Array.from(h.match(/.{2}/g).map(b => parseInt(b, 16)));
  const data = new TextEncoder().encode(message);
  for (const alg of [{ name: 'Ed25519' }, { name: 'NODE-ED25519', namedCurve: 'NODE-ED25519' }]) {
    try {
      const key = await crypto.subtle.importKey('raw', hex(publicKeyHex), alg, false, ['verify']);
      return await crypto.subtle.verify(alg.name, key, hex(sigHex), data);
    } catch (e) { /* nächste Variante probieren */ }
  }
  return false;
}

async function interactions(req, env, ctx) {
  const sig = req.headers.get('X-Signature-Ed25519'), ts = req.headers.get('X-Signature-Timestamp');
  const raw = await req.text();
  if (!sig || !ts || !(await verify(env.DISCORD_PUBLIC_KEY, sig, ts + raw))) return new Response('Invalid signature', { status: 401 });
  const i = JSON.parse(raw);
  if (i.type === 1) return json({ type: 1 });                                   // PING

  const u = i.member && i.member.user;
  const by = u ? (i.member.nick || u.global_name || u.username) : 'Discord';
  const ephemeral = content => json({ type: 4, data: { content, flags: 64 } });
  const [ns, action, idStr] = String((i.data && i.data.custom_id) || '').split(':');
  const id = Number(idStr);
  if (ns !== 'vip' || !id) return ephemeral('❌ Unbekannte Aktion.');

  if (i.type === 3) {                                                           // Button
    if (action === 'reply') {
      return json({ type: 9, data: {
        custom_id: `vip:modal:${id}`, title: 'Antwort an den Antragsteller',
        components: [{ type: 1, components: [{ type: 4, custom_id: 'text', style: 2, label: 'Nachricht (sieht der Kunde im Chat)', min_length: 1, max_length: 1000, required: true }] }]
      } });
    }
    const status = STATUS_BY_ACTION[action];
    if (!status) return ephemeral('❌ Unbekannte Aktion.');
    const res = await rpc(env, 'api_bot_vip_decide', { p_secret: env.BOT_SECRET, p_request_id: id, p_status: status, p_by: by });
    if (!res || res.error) return ephemeral('❌ ' + ((res && res.error) || 'Datenbank nicht erreichbar'));
    return json({ type: 7, data: { embeds: [embed(res.request)], components: buttons(id, res.request.status) } });
  }

  if (i.type === 5 && action === 'modal') {                                     // Antwort-Fenster abgeschickt
    const text = clip(i.data.components[0].components[0].value, 1000).trim();
    const res = await rpc(env, 'api_bot_vip_message', { p_secret: env.BOT_SECRET, p_request_id: id, p_author: by, p_body: text });
    if (!res || res.error) return ephemeral('❌ ' + ((res && res.error) || 'Datenbank nicht erreichbar'));
    if (i.message) ctx.waitUntil(discord(env, 'POST', `/channels/${i.channel_id}/messages`, {
      content: clip(`🛠️ **Team (${by}):** ${text}`, 1900), allowed_mentions: { parse: [] },
      message_reference: { message_id: i.message.id, fail_if_not_exists: false }
    }));
    return ephemeral('✅ Nachricht an den Kunden gesendet.');
  }
  return ephemeral('❌ Unbekannte Aktion.');
}
