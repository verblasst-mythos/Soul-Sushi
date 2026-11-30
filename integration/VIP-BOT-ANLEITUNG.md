# VIP-Antrags-Bot (Discord) über Cloudflare – Einrichtung

So läuft es: Kunde beantragt VIP → Datenbank speichert den Antrag → ruft deinen Cloudflare Worker auf → der Bot postet den Antrag im Team-Kanal (Buttons: Akzeptieren / Warteliste / Ablehnen / Antworten). Klicks und Antworten gehen über denselben Worker zurück in die Datenbank und erscheinen im Chat auf der Website. Der alte Reservierungs-Webhook bekommt keine VIP-Anträge mehr.

## 1. Datenbank
Im Supabase SQL Editor `supabase_vip_chat.sql` ausführen (rote Fehler bitte melden).

## 2. Discord-Bot anlegen
1. https://discord.com/developers/applications → **New Application** (Name z. B. „Soul Sushi VIP“).
2. **Bot** → **Reset Token** → Token kopieren (= `DISCORD_BOT_TOKEN`, geheim halten!).
3. **General Information** → **Public Key** kopieren (= `DISCORD_PUBLIC_KEY`) und **Application ID** merken.
4. Bot einladen (APPLICATION_ID ersetzen):  
   `https://discord.com/oauth2/authorize?client_id=APPLICATION_ID&scope=bot&permissions=84992`
5. Privaten Team-Kanal anlegen (z. B. `#vip-anträge`), nur Team + Bot dürfen ihn sehen – **jeder mit Zugriff kann die Buttons benutzen**. Discord → Einstellungen → Erweitert → Entwicklermodus an → Rechtsklick auf den Kanal → **Kanal-ID kopieren** (= `VIP_CHANNEL_ID`).
6. Optional: Rechtsklick auf die Team-Rolle → ID kopieren (= `TEAM_ROLE_ID`, wird bei neuen Anträgen gepingt).

## 3. Cloudflare Worker
1. Cloudflare → Workers & Pages → **Create** → Worker → Namen vergeben → Deploy → **Edit code**.
2. Den kompletten Inhalt von `integration/vip-bot-worker.js` einfügen → **Deploy**.
3. Worker → **Settings → Variables and Secrets** (Typ *Secret*):

| Name | Wert |
|---|---|
| `DISCORD_BOT_TOKEN` | Bot-Token |
| `DISCORD_PUBLIC_KEY` | Public Key |
| `VIP_CHANNEL_ID` | Kanal-ID |
| `BOT_SECRET` | langer Zufallswert (ca. 40 Zeichen, selbst ausdenken) |
| `SUPABASE_URL` | dieselbe URL wie in `config.js` |
| `SUPABASE_ANON_KEY` | derselbe öffentliche Key wie in `config.js` |
| `TEAM_ROLE_ID` | optional |

## 4. Discord mit dem Worker verbinden
Discord Developer Portal → General Information → **Interactions Endpoint URL**:  
`https://DEIN-WORKER.DEIN-ACCOUNT.workers.dev/interactions` → Save. Discord prüft die Adresse sofort; wenn das fehlschlägt, stimmt `DISCORD_PUBLIC_KEY` nicht oder der Worker ist nicht deployed.

## 5. Datenbank mit dem Worker verbinden
Im Supabase SQL Editor (Werte anpassen, `bot_secret` = derselbe Wert wie `BOT_SECRET`):
```sql
insert into public.bot_config (key, value) values
  ('worker_url', 'https://DEIN-WORKER.DEIN-ACCOUNT.workers.dev'),
  ('bot_secret', 'DEIN-LANGER-ZUFALLSWERT')
on conflict (key) do update set value = excluded.value;
```

## 6. Testen
1. Als Kunde einen VIP-Antrag stellen → Embed mit Buttons erscheint im Kanal.
2. „💬 Antworten“ klicken → Text eingeben → erscheint im Profil des Kunden unter **VIP-Anträge**.
3. Als Kunde im Profil antworten → Nachricht steht im Discord-Kanal als Antwort auf den Antrag.
4. Im Staff-Bereich: Popup „Neuer VIP-Antrag“, Tab **💬 VIP-Anträge** mit Chat.
5. „Akzeptieren“ (Discord oder Website) setzt nur den Status. Die Stufe trägt die Führungsebene im Staff-Bereich ein (Button „VIP jetzt beim Kunden eintragen“).

## Wenn etwas nicht klappt
- Kein Beitrag im Kanal: `bot_config` ausgefüllt? Bot hat Rechte im Kanal? Worker → Logs ansehen. Der Antrag selbst und der Chat funktionieren auch ohne Bot.
- Button-Klick „Interaktion fehlgeschlagen“: Interactions Endpoint URL (Schritt 4) und Secrets prüfen.
- Alte Anträge (vor dem Umbau) bleiben im alten Bereich „Verwaltung → VIP-Anträge“ sichtbar, neue erscheinen nur im neuen Tab.
