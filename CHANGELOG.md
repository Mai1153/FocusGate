# Changelog

## [1.1.0]

- Menüleiste: „Alle beenden“ beendet alle laufenden Entsperrungen auf einmal (Cooldown startet sofort)
- Automatische Tests für Domain-Erkennung, Zeitpläne, Limits, Sperren und Block-Seiten-Server; der Build läuft nur, wenn alle Tests bestehen
- Release-Workflow kann zusätzlich manuell mit Versionsnummer gestartet werden

## [1.0.0]

Erste Version.

- Menüleisten-App, Dock-Symbol optional ein-/ausblendbar
- Blockiert Webseiten in **allen Browsern**: Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera, Firefox, Zen, LibreWolf, Floorp, Orion u. v. m. (unbekannte Browser werden automatisch erkannt)
- Blockierte Tabs werden **im selben Tab** auf eine lokale „Blockiert“-Seite umgeleitet
- **Vollständige Sperre** – dauerhaft oder nach Zeitplan (Wochentage + Uhrzeiten, auch über Mitternacht)
- **Zeitlimit** mit Entsperrung auf der Blockiert-Seite
  - vorgegebene Zeiten, selbst gewählte Dauer (mit Maximum) oder beides
  - Cooldown nach jeder Entsperrung
  - maximale Anzahl Entsperrungen pro Tag
  - Bedenkzeit vor dem Entsperren
  - Hinweis 1 Minute vor Ablauf
- **Sperren (Locks)** für Blocker und für die App selbst: Passwort, Timer, Zeitpunkt, Verzögerung
- Beenden der App wird verhindert, solange eine Sperre aktiv ist; nach Force-Quit startet die App automatisch neu
- Manipulationssichere Uhr, signierte Einstellungen, strenger Modus
