# Kundenbereich: Funktionen, die noch Backend-Arbeit brauchen (Freigabe nötig)

| Funktion | Benötigt |
| --- | --- |
| Bestellhistorie | SQL-Funktion für eigene Bestellungen; Bestellungen sicher dem Konto zuordnen |
| Reservierungshistorie | Konto an der Reservierung speichern, SQL-Funktion zum Abrufen |
| Lieferadressen | Felder am Kundenkonto, Lese-/Schreibfunktion |
| Sammelpunkte, Belohnungen, Fortschrittsbalken | Regeln festlegen, serverseitige Gutschrift |
| Geburtstagsvorteile | Geburtsdatum (besser nur Tag/Monat) und Regel |
| Favoriten auf allen Geräten | Feld am Kundenkonto (derzeit nur im Browser) |
| Eigene VIP-Angebote | Verwaltung und Abruf der Angebote |
| Gespeicherte Zahlungsmethoden | Zahlungsanbieter; nicht empfohlen |

Vorher empfohlen: Sitzungs-Token statt Passwort im sessionStorage.
