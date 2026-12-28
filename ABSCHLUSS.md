# Soul Sushi – Abschluss (Phase 9, 27.12.2026)

## 1. Geänderte Dateien
Geändert: index.html, staff.html, app.js, staff.js, api.js, fx.js
Neu: home.css, staff-dash.css, effects.css, effects.js, bilder.js, ERWEITERUNGEN.md, SICHERHEIT.md, ABSCHLUSS.md
Unverändert: Datenbank/SQL, config.js, floorplan.js, übrige Stylesheets, Discord-Relay.

## 2. Verbesserungen
Startseite im japanischen Stil, Öffnungszeiten, Seigaiha-Hintergrund, Produktkarten mit Details und Favoriten, neuer Warenkorb, Kunden-Dashboard, Mitarbeiter-Dashboard, VIP-Stufen-Formular, Responsive, Loader, Blüten, optionaler Ton, Vorschauangaben beim Teilen.

## 3. Behobene Fehler
- Ausführbarer Code über Bestellpositionen im Mitarbeiterbereich.
- Fehlende API-Routen für VIP-Stufen und fehlendes Formular.
- Meldung "Gelöscht" auch bei fehlgeschlagenem Löschen einer VIP-Stufe.
- Kaputte Bestellungen konnten die Küchenansicht lahmlegen.
- Grüner Statuspunkt trotz "GESCHLOSSEN".
- Mobil abgeschnittener Warenkorb-Button und überlagernde Navigation.
- Speisekarte wurde alle 5 Sekunden neu gezeichnet.

## 4. Offene Probleme
- Server nimmt manipulierte Bestellungen und Summen an (SICHERHEIT.md).
- SQL-Stand der Datenbank ist ungeprüft.
- VIP-Karten der Startseite sind fest eingetragen.
- Produktfotos für 19 Speisen und Getränke (Wikimedia Commons, bilder.js; Laden noch live zu prüfen), kein Benachrichtigungscenter mit Verlauf.
- Impressum/Datenschutz fehlen (Roleplay-Projekt).
- Weitere Wunschfunktionen: ERWEITERUNGEN.md.

## 5. Testergebnisse (Chromium, simuliertes Backend)
Ohne JavaScript-Fehler: Bestellung, Favoriten, Warenkorb, Reservierungsfenster, Hamburger-Menü, Kundenlogin/-logout, VIP-Antrag, Stempeln, Laden öffnen, Bestellung fertig, Kasse, Kundenstatus, VIP-Stufe anlegen. Breiten 320 bis 1920 px ohne seitliches Überlaufen (in früheren Phasen geprüft). Alle per Klick aufgerufenen Funktionen und lokalen Dateien vorhanden.
Nicht getestet: echtes Supabase, Discord, Registrierung, Absenden von Reservierung und Termin, Mitarbeiter-PIN-Login, Konten/Rollen/Rabattcodes/News/Jobs/Speisekarte bearbeiten, Safari/Firefox, Performance-Messung, Klang.

## 6. Auswirkungen auf bestehendes Verhalten
- Profilfenster ist jetzt ein Dashboard; Fenster schließen mit Escape.
- Kategorien am Desktop seitlich; Navigation mobil im Menü.
- Favoriten und Toneinstellung werden im Browser gespeichert.

## 7. Lokal testen
Im Projektordner `python -m http.server 8000` starten, http://localhost:8000 öffnen.
Achtung: Das nutzt die echte Datenbank aus config.js. Test-Bestellungen landen dort und ggf. in Discord.

## 8. Livegang
1. Bisherigen Stand sichern.
2. Alle Dateien ins Repository laden, **ohne `all sql.txt`** (sonst öffentlich abrufbar).
3. Mit Strg+F5 neu laden, dann Punkt 4 aus GO-LIVE.md abarbeiten.
4. Bei Problemen die gesicherte Version zurückspielen.

## Nachtrag 28.12.2026
- Logo (effects.js): `logo.png` im Projektordner, sonst Imgur-Bild.
- D’Antonio Special (nicht käuflich; Vergabe: Geschäftsführung, Manager, Developer) und VIP-Laufzeit 1 Monat.
- SQL zerlegt und zusammengeführt (Ordner sql/, siehe LIESMICH.md); in Postgres 16 zweimal fehlerfrei ausgeführt, pg_net dabei simuliert.
