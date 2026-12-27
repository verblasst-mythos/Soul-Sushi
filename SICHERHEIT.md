# Sicherheitsstand

## Im Frontend erledigt
- Bestellpositionen werden im Mitarbeiterbereich maskiert (vorher ausführbarer Code möglich).
- Referrer-Regel gesetzt; Mitarbeiterseite bleibt auf noindex.

## Offen, nur mit SQL-Änderung und Freigabe
Zuerst den aktuellen Funktionsstand aus Supabase holen (Abfrage im Phase-0-Bericht).

| Risiko | Stufe | Betroffen | Vorschlag | Auswirkung |
| --- | --- | --- | --- | --- |
| Bestellpositionen ungeprüft | hoch | api_place_order | Typen, Längen, Mengen prüfen | Ungültige Bestellungen werden abgelehnt |
| Summe kommt vom Browser | hoch | api_place_order, order_create | Summe aus Speisekarte und Rabatt berechnen | Rabatt braucht Kundenanmeldung in der Anfrage |
| Keine Spam-Bremse | mittel | öffentliche Funktionen | Turnstile plus prüfender Worker | Neuer Dienst nötig |
| Passwort im sessionStorage | mittel | api.js, app.js, Kunden-Funktionen | Sitzungs-Token | Kunden müssen sich neu anmelden |
| Alle Mitarbeiter erhalten Kundendaten | mittel | api_staff_state | Nach Rolle filtern | VIP-Übersicht braucht eigene Liste |
| Standard-PIN 1234 | mittel | staff_add | PIN verpflichtend | Konto ohne PIN nicht möglich |
| Vierstellige Bestellnummern | niedrig | api_place_order | Fortlaufende Nummer | Längere Nummern |
| Eine Datenbankzeile | niedrig | private.state | Später aufteilen | Eigenes Projekt |
