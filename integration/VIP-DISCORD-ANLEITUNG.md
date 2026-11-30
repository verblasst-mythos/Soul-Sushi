# VIP-Anträge → Discord (Webhook über Cloudflare) – Einrichtung

Ablauf: Kunde beantragt VIP / schreibt im Chat → Supabase schickt die Meldung an deinen Cloudflare Worker → der Worker kennt als einziger die geheime Webhook-URL und postet in den neuen VIP-Kanal. Es gibt keinen Bot und keine Buttons: Antworten, Chat und Entscheidungen laufen im Staff-Bereich der Website (Tab „💬 VIP-Anträge“). Der alte Reservierungs-Webhook bekommt keine VIP-Anträge mehr.

## 1. Datenbank
`supabase_vip_chat.sql` im Supabase SQL Editor ausführen (rote Fehler bitte melden).

## 2. Webhook für den neuen Kanal
Discord: Kanal (nur für die berechtigten Ränge sichtbar) → Einstellungen → Integrationen → Webhooks → Neuer Webhook → URL kopieren.

## 3. Cloudflare Worker
1. Workers & Pages → Create → Worker → Deploy → **Edit code**.
2. Inhalt von `integration/vip-relay-worker.js` einfügen → **Deploy**.
3. Settings → Variables and Secrets (Typ *Secret*):

| Name | Wert |
|---|---|
| `DISCORD_WEBHOOK_URL` | Webhook-URL aus Schritt 2 |
| `RELAY_SECRET` | langer Zufallswert (ca. 40 Zeichen, selbst ausdenken) |
| `TEAM_ROLE_ID` | optional: Rollen-ID, die bei neuen Anträgen gepingt wird |

## 4. Supabase mit dem Worker verbinden
Im SQL Editor (`relay_secret` = derselbe Wert wie `RELAY_SECRET`):
```sql
insert into public.bot_config (key, value) values
  ('worker_url', 'https://DEIN-WORKER.DEIN-ACCOUNT.workers.dev'),
  ('relay_secret', 'DEIN-LANGER-ZUFALLSWERT')
on conflict (key) do update set value = excluded.value;
```
(Du kannst auch den Worker vom Reservierungs-Relay getrennt lassen: dieser hier ist ein eigener Worker mit eigenem Webhook.)

## 5. Testen
1. Als Kunde VIP beantragen → Embed im neuen Kanal, Popup im Staff-Bereich.
2. Im Staff-Bereich dem Kunden im Chat antworten → Meldung im Kanal, Nachricht im Profil des Kunden.
3. Als Kunde im Profil antworten → Meldung im Kanal.
4. Akzeptieren/Ablehnen → Status-Embed im Kanal. „Akzeptieren“ setzt nur den Status, die Stufe wird per Button „VIP jetzt eintragen“ gesetzt.

## Wenn nichts im Kanal ankommt
Antrag und Chat funktionieren auch ohne Discord. Prüfen: `bot_config` ausgefüllt? Secret in Supabase = `RELAY_SECRET`? Worker → Logs (Antwort `403` = falsches Geheimwort, `discord 4xx` = Webhook-URL falsch/gelöscht).
