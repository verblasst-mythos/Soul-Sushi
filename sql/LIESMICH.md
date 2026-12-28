# SQL einspielen (Supabase → SQL Editor)

Empfohlen: **nur `00_ALLES_IN_EINEM.sql`** komplett einfügen und "Run" drücken. Vorher ein Backup ziehen:
`create table private.state_backup as select * from private.state;`

Alternativ 01 bis 08 einzeln, genau in dieser Reihenfolge. Nach jeder Teildatei immer auch 08 ausführen.

09 ist optional (Warteschlange für einen Cloudflare-Worker, braucht `public.reservations`).

Die alten Funktionen aus dem Abschnitt "November 2026" sind bewusst weggelassen: Sie hätten News, Jobs, Termine und Rabattcodes wieder entfernt. Nur die Avatar-Bereinigung daraus steht in 07.

Diesen Ordner und `all sql.txt` nie ins öffentliche Repository laden: Sie enthalten die Start-PIN.
