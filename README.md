# LightMon

Leichtgewichtiger Systemmonitor fürs Panel von KDE Plasma und Cinnamon (Linux Mint): CPU, RAM, CPU-Temperatur, optional Netzwerk.
Liest pro Takt einmal `/proc` und `/sys` – unter Plasma per `cat` ohne ksystemstats, unter Cinnamon direkt im Panel-Prozess ohne Hilfsprozesse.

**Klick aufs Widget** öffnet ein Popup mit:

- Kennzahlen: CPU (mit Load), RAM, Temperatur (mit Swap), Netz ↓/↑
- **Top-10-Prozesse** mit PID, Name, CPU und RAM, sortierbar per Klick auf „CPU“ bzw. „RAM“
  - CPU = aktueller Anteil an der Gesamt-CPU (alle Kerne) seit der letzten Messung, nicht der Durchschnitt seit Prozessstart
  - Maus über einer Zeile zeigt die vollständige Befehlszeile
  - Rechtsklick (Cinnamon: Klick) auf eine Zeile: *PID kopieren* oder *Beenden…* (SIGTERM, mit Bestätigung; fremde Prozesse scheitern mit „keine Berechtigung“)
- Knopf *Systemüberwachung* öffnet plasma-systemmonitor bzw. unter Cinnamon gnome-system-monitor

Die Prozessliste wird nur gelesen, solange das Popup offen ist – im Panel bleibt es bei einem `cat` pro Takt.

| Verzeichnis | Ziel |
|---|---|
| `plasma5/` | Plasma 5.27 (Qt 5) |
| `plasma6/` | Plasma 6 (Qt 6) |
| `cinnamon/lightmon@local/` | Cinnamon (Linux Mint) |
| `packaging/arch/` | PKGBUILD für CachyOS / Arch |
| `tests/` | Tests für `parse.js` |

## Bauen und testen

```bash
node --test
./build.sh
```

`build.sh` erzeugt in `dist/`: `lightmon-plasma{5,6}-<ver>.plasmoid`, `lightmon-plasma{5,6}_<ver>_all.deb`, `lightmon-cinnamon-<ver>.zip` und `lightmon-cinnamon_<ver>_all.deb`.

## Installieren

**Jede Distribution (empfohlen):** `.plasmoid` über *Miniprogramme hinzufügen → Neue Miniprogramme holen → Aus lokaler Datei installieren*, oder:

```bash
kpackagetool6 -t Plasma/Applet -i dist/lightmon-plasma6-1.1.plasmoid   # Plasma 6
kpackagetool5 -t Plasma/Applet -i dist/lightmon-plasma5-1.1.plasmoid   # Plasma 5
```

Update: `-u` statt `-i`.

**Debian / Ubuntu / KDE neon (systemweit):**

```bash
sudo apt install ./dist/lightmon-plasma6_1.1_all.deb
```

**CachyOS / Arch (systemweit):**

```bash
./build.sh && cd packaging/arch && makepkg -si
```

Danach `plasmashell` neu starten (bzw. ab- und anmelden) und das Widget „LightMon“ ins Panel ziehen.

**Linux Mint / Cinnamon:**

```bash
sudo apt install ./dist/lightmon-cinnamon_1.1_all.deb
```

oder ohne Root das Zip nach `~/.local/share/cinnamon/applets/` entpacken:

```bash
unzip dist/lightmon-cinnamon-1.1.zip -d ~/.local/share/cinnamon/applets/
```

Danach Rechtsklick aufs Panel → *Applets* → „LightMon“ hinzufügen. Einstellungen über Rechtsklick aufs Applet → *Konfigurieren*.

## Hinweise

- `plasma5/`, `plasma6/` und `cinnamon/` sind getrennte Pakete mit gleichem Verhalten. `parse.js` muss in allen dreien identisch sein (prüfen `build.sh` und die Tests); `FullView.qml` unterscheidet sich nur in den Import-Zeilen und der Signal-Handler-Syntax.
- Ubuntu sperrt plasmashell per AppArmor ein. Wird plasmashell aus einer Umgebung mit gesetztem *no_new_privs* gestartet (z. B. aus einer Sandbox), darf es keine Programme mehr starten und LightMon zeigt 0 %. Neustart deshalb über `systemctl --user restart plasma-plasmashell.service`.

## Lizenz

GPL-2.0-or-later: GNU General Public License, Version 2 oder (nach Wahl) jede spätere Version. Der Text steht in [LICENSE](LICENSE).
