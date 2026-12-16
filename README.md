# FocusGate

Ein Website-Blocker für macOS für deinen Social-Media-Detox – inspiriert vom Prinzip von ScreenZen, aber für den Mac und **für alle Browser**.

FocusGate lebt in der Menüleiste. Ruft ein Tab eine blockierte Seite auf, wird er sofort – **im selben Tab** – auf eine „Blockiert“-Seite umgeleitet. Bei Blockern mit Zeitlimit kannst du dort entscheiden, ob du die Seite für eine begrenzte Zeit entsperren willst.

## Download

Die fertig kompilierte App findest du unter **[Releases](../../releases)** (`FocusGate-x.y.z.dmg`). Jede Version ist ein eigener Release.

1. DMG öffnen und **FocusGate** in den Ordner **Programme** ziehen (wichtig – sonst funktioniert der automatische Neustart nicht).
2. FocusGate starten. Da die App nicht von Apple notarisiert ist, blockiert macOS den ersten Start:
   **Systemeinstellungen → Datenschutz & Sicherheit → ganz unten „Dennoch öffnen“**.
   Alternativ im Terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/FocusGate.app
   ```
3. Berechtigungen erteilen (FocusGate führt dich beim ersten Start durch):
   - **Bedienungshilfen** – für Firefox, Zen, LibreWolf, Floorp, Orion und unbekannte Browser
   - **Automation** – pro Browser für Safari, Chrome, Brave, Edge, Arc, Vivaldi, Opera …

> Nach einem Update auf eine neue Version musst du die Berechtigungen ggf. neu erteilen (alten Eintrag entfernen, neu hinzufügen), weil die App nur ad-hoc signiert ist.

Voraussetzung: macOS 15 oder neuer (getestet für macOS 26/27), Apple Silicon oder Intel.

## Funktionen

### Zwei Arten von Blockern

**Vollständig blockieren**
- Die Seite ist komplett gesperrt.
- Optional nur an bestimmten **Wochentagen und Uhrzeiten** (mehrere Zeitfenster, auch über Mitternacht, z. B. Mo–Fr 09:00–17:00 und täglich 22:00–06:00).

**Zeitlimit**
- Die Seite ist gesperrt, kann aber auf der Blockiert-Seite entsperrt werden.
- **Entsperrdauer:** vorgegebene Zeiten (z. B. 5 / 10 / 15 Min), **selbst festlegen** (mit einstellbarem Maximum) oder beides – in den Einstellungen wählbar.
- **Cooldown:** Nach Ablauf (z. B. 10 Min) ist die Seite für eine einstellbare Zeit (z. B. 3 Stunden) gesperrt.
- **Maximale Anzahl Entsperrungen pro Tag.**
- **Bedenkzeit:** Ein paar Sekunden Pause mit Atem-Animation, bevor sich entsperren lässt.
- Benachrichtigung 1 Minute vor Ablauf; Entsperrung jederzeit vorzeitig über die Menüleiste beendbar.
- Optional ebenfalls mit Zeitplan kombinierbar.

Subdomains werden automatisch mit blockiert (`youtube.com` sperrt auch `m.youtube.com`). Es lassen sich auch Pfade sperren, z. B. `youtube.com/shorts`.

### Sperren (Locks)

Jeder Blocker kann **gesperrt** werden – dann lässt er sich nicht mehr bearbeiten, deaktivieren oder löschen:

| Art | Entsperrung |
|---|---|
| Passwort | nur mit Passwort (am besten von einer anderen Person festgelegt) |
| Timer | Countdown, der **nur läuft, solange das FocusGate-Fenster vorne ist** – bei jedem App- oder Fensterwechsel beginnt er von vorne |
| Zeitpunkt | erst zu einem festgelegten Datum/Uhrzeit – stärkste Variante |

**Entsperren öffnet eine Sperre nur vorübergehend.** Sie greift automatisch wieder, sobald das FocusGate-Fenster nicht mehr aktiv ist (App- oder Fensterwechsel, Menüleisten-Menü, Minimieren, Bildschirmsperre, Ruhezustand), du einen anderen Blocker öffnest oder FocusGate neu startet. Dauerhaft entfernen lässt sich eine Sperre nur, während sie geöffnet ist – über „Sperre dauerhaft entfernen“.

Der **App-Schutz** nutzt dieselben Optionen und verhindert, dass FocusGate beendet wird. Auch solange irgendein Blocker gesperrt ist, lässt sich die App nicht beenden.

### Schutz vor Umgehung

- **Automatischer Neustart:** FocusGate läuft über einen launchd-Agent. Wird die App per „Sofort beenden“ oder `kill` beendet, startet macOS sie sofort neu. Normales Beenden (wenn nichts gesperrt ist) wird respektiert.
- **Manipulationssichere Uhr:** Sperren, Cooldowns und Limits laufen auf einer eigenen, monotonen Uhr, die mit der Internetzeit abgeglichen wird. Das Verstellen der Systemzeit hilft nicht.
- **Signierte Einstellungen:** Die Konfiguration ist mit einer HMAC-Signatur geschützt und dreifach gespeichert. Manuelle Änderungen oder Löschen werden erkannt und rückgängig gemacht.
- **Privates Surfen** (Inkognito / Privates Fenster) wird ebenfalls blockiert.
- **Strenger Modus:** Browser, die FocusGate nicht überwachen kann (z. B. weil die Berechtigung entzogen wurde), werden sofort beendet.
- **Unbekannte Browser** (alle Apps, die Web-Links öffnen können) werden automatisch erkannt und über die Bedienungshilfen überwacht.

**Ehrlicher Hinweis:** Ohne Administratorrechte kann keine App sich zu 100 % gegen ihren eigenen Benutzer schützen. Wer z. B. per Terminal den launchd-Agent entlädt, die App löscht oder in den Systemeinstellungen Berechtigungen bzw. das Hintergrundobjekt deaktiviert, kann FocusGate umgehen. Ziel ist, die Hürde so hoch zu machen, dass der Impuls vorbeigeht, bevor die Umgehung gelingt.

## Wie es technisch funktioniert

- **Safari & Chromium-Browser:** FocusGate liest per AppleScript die Adressen aller Tabs (auch Hintergrund-Tabs) und setzt bei blockierten Seiten die URL des Tabs auf die Blockiert-Seite.
- **Firefox-basierte & andere Browser:** Über die Bedienungshilfen-API wird die angezeigte Adresse gelesen; zum Umleiten wird die Adresse der Blockiert-Seite in die Adressleiste eingegeben.
- **Blockiert-Seite:** Ein winziger HTTP-Server läuft nur lokal auf `127.0.0.1` und liefert die Seite inkl. Entsperr-Buttons aus.
- Der Vordergrund-Browser wird 4× pro Sekunde geprüft, Hintergrund-Browser alle 1,5 Sekunden.

## Selbst kompilieren

Benötigt Xcode 16 oder neuer.

```bash
scripts/build_app.sh 1.0.0
```

Ergebnis: `build/FocusGate.app`, `build/FocusGate-1.0.0.dmg` und `.zip`.

Releases entstehen per GitHub Actions: entweder durch Pushen eines Tags `vX.Y.Z` oder über *Actions → Release → Run workflow* mit der Versionsnummer (siehe `.github/workflows/release.yml`).

## Deinstallieren

1. Alle Sperren ablaufen lassen bzw. aufheben, FocusGate über die Menüleiste beenden.
2. ```bash
   rm ~/Library/LaunchAgents/com.focusgate.app.agent.plist
   ```
3. ```bash
   rm -rf ~/Library/Application\ Support/FocusGate
   ```
4. `FocusGate.app` aus „Programme“ löschen.
