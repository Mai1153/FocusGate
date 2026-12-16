# Changelog

## [1.5.0]

- **Sperren greifen automatisch wieder:** Entsperren (Passwort, abgelaufener Countdown oder erreichter Zeitpunkt) öffnet eine Sperre nur noch **vorübergehend**. Sie wird automatisch wieder aktiv, sobald das FocusGate-Fenster nicht mehr aktiv ist (App- oder Fensterwechsel, Menüleisten-Menü, Minimieren, Space-Wechsel, Bildschirmsperre, Ruhezustand), du einen anderen Blocker bzw. die Einstellungen öffnest oder FocusGate neu startet. Gilt für Blocker und den App-Schutz.
- Solange eine Sperre geöffnet ist, gibt es „Wieder sperren“ und „Sperre dauerhaft entfernen“. Nur so wird eine Sperre endgültig aufgehoben.
- Sperren bis zu einem Zeitpunkt werden nach Ablauf nicht mehr automatisch gelöscht, sondern lassen sich per „Sperre öffnen“ vorübergehend öffnen.
- Die Browser-Überwachung ist unverändert (wie in 1.0.0 / 1.4.0).

## [1.4.0]

Basiert wieder auf **Version 1.0.0** – nur mit dem neuen Timer aus 1.3.0.

- Die Browser-Überwachung ist wieder exakt die aus 1.0.0. Die Änderungen aus 1.2.0 (Schließen von Bild-in-Bild-Fenstern, Erkennung von Firefox-Hintergrund-Tabs über die Sitzungsdatei) sind entfernt, weil die Blockierung damit in manchen Browsern unzuverlässig wurde.
- Der Button „Alle beenden“ aus 1.1.0 ist ebenfalls entfernt.
- **Beibehalten aus 1.3.0:** Der Countdown einer Timer-Sperre (für Blocker und App-Schutz) läuft nur, solange das FocusGate-Fenster vorne und aktiv ist, und beginnt bei jedem App- oder Fensterwechsel, beim Minimieren, Space-Wechsel, Sperren des Bildschirms oder Ruhezustand wieder von vorne. Er startet automatisch, sobald die Sperre im Fenster angezeigt wird. Alte Timer-Sperren werden automatisch umgestellt.

## [1.3.0]

- **Timer-Sperre läuft nur noch im Vordergrund:** Der Countdown zum Aufheben einer Timer-Sperre (für Blocker und für den App-Schutz) läuft nur, solange das FocusGate-Fenster vorne und aktiv ist. Wechselst du die App oder das Fenster, öffnest das Menüleisten-Menü, minimierst das Fenster, wechselst den Space, sperrst den Bildschirm oder der Mac schläft, beginnt er wieder **von vorne**. Nebenbei etwas anderes am Computer machen ist damit nicht mehr möglich.
- Der Countdown startet automatisch, sobald die Sperre im Fenster angezeigt wird und das Fenster vorne ist.
- Bestehende Timer-Sperren werden automatisch umgestellt: Ihre ursprüngliche Dauer wird zur Länge des Countdowns.
- Die Sperr-Art „Wartezeit“ ist in „Timer“ aufgegangen (bestehende Wartezeit-Sperren funktionieren weiter wie Timer).

## [1.2.0]

- **Entsperr-Countdown nur im Vordergrund:** Bei Sperren der Art „Wartezeit“ (früher „Verzögerung“) läuft der Countdown nur noch, solange das FocusGate-Fenster vorne ist. Sobald du die App oder das Fenster wechselst, das Fenster minimierst, den Bildschirm sperrst, den Space wechselst oder der Mac schläft, beginnt er von vorne. Bestehende Sperren dieser Art verhalten sich automatisch so.
- **Bild-in-Bild:** Wird ein Tab blockiert, schließt FocusGate zusätzlich die Bild-in-Bild-Fenster dieses Browsers (auch das systemweite Bild-in-Bild von Safari). Videos blockierter Seiten laufen so nicht weiter.
- **Firefox, Zen, LibreWolf, Waterfox, Floorp – Hintergrund-Tabs:** Bisher wurde nur der sichtbare Tab erkannt. Jetzt liest FocusGate die Sitzungsdatei des Browsers und findet auch blockierte Seiten in Hintergrund-Tabs (z. B. ein YouTube-Video, das im Bild-in-Bild-Fenster weiterläuft). Solche Tabs werden nach vorne geholt und umgeleitet (Verzögerung bis ca. 15 Sekunden; private Fenster sind davon ausgenommen).
- Weitere Tests (Firefox-Sitzungsdatei, Sperren)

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
