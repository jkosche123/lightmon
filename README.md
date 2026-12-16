# LightMon

Leichtgewichtiger Systemmonitor fürs Panel von KDE Plasma und Cinnamon (Linux Mint): CPU, RAM, CPU-Temperatur, optional Netzwerk.
Liest pro Takt einmal `/proc` und `/sys` – unter Plasma per `cat` ohne ksystemstats, unter Cinnamon direkt im Panel-Prozess ohne Hilfsprozesse.

**Klick aufs Widget** öffnet ein Popup mit:

- Kennzahlen: CPU (mit Load), RAM, Temperatur (mit Swap), Netz ↓/↑, jeweils mit Verlaufskurve der letzten Minute
- Umschalter für das Energieprofil
- **Top-10-Prozesse** mit PID, Name, CPU und RAM, sortierbar per Klick auf „CPU“ bzw. „RAM“
  - CPU = aktueller Anteil an der Gesamt-CPU (alle Kerne) seit der letzten Messung, nicht der Durchschnitt seit Prozessstart
  - Maus über einer Zeile zeigt die vollständige Befehlszeile
  - Rechtsklick (Cinnamon: Klick) auf eine Zeile: *PID kopieren* oder *Beenden…* (SIGTERM, mit Bestätigung; fremde Prozesse scheitern mit „keine Berechtigung“)
- Knopf *Systemüberwachung* öffnet plasma-systemmonitor bzw. unter Cinnamon gnome-system-monitor

**Energieprofil:** Das aktive Profil steht immer als Symbol im Panel (Blatt = Energiesparen, Halbkreis = Ausgewogen, Rakete = Leistung; grün, neutral bzw. orange) und mit Namen im Tooltip. **Linksklick aufs Symbol** schaltet reihum zum nächsten Profil, **Rechtsklick aufs Widget** bietet alle zur Auswahl. Voraussetzung ist der `power-profiles-daemon` (oder `tuned-ppd`); angeboten werden nur Profile, die der Rechner unterstützt. Ohne den Dienst zeigt LightMon nur den Namen des CPU-Governors an, denn den darf nur root ändern.

**Akkubetrieb:** Neben dem Symbol steht der aktuelle Verbrauch in Watt, sofern der Akku ihn meldet (abschaltbar).

**Was wohin:** In den Einstellungen legst du fest, welche Werte im Panel und im Popup stehen und in welcher Reihenfolge. Vier Vorlagen gibt es zum Anklicken – „Standard“, „Kompakt“ (nur Balken, Temperatur und Symbol; die Zahlen stehen im Tooltip), „Nur Text“ und „Alles“ –, darunter lässt sich jeder Wert einzeln ein- und ausschalten und verschieben. Im Popup gilt die Reihenfolge für die Kacheln, die Prozessliste steht immer unten. Jeder Wert hat einen festen Platz, damit im Panel nichts springt.

Die Prozessliste wird nur gelesen, solange das Popup offen ist, und auch dann nur etwa alle 4 Sekunden – im Panel bleibt es unter Plasma bei einem `cat` pro Takt. Das Energieprofil fragt Plasma alle 10 Sekunden per `busctl` ab (und sofort beim Öffnen des Popups), Cinnamon wird vom Dienst benachrichtigt.

| Verzeichnis | Ziel |
|---|---|
| `plasma5/` | Plasma 5.27 (Qt 5) |
| `plasma6/` | Plasma 6 (Qt 6) |
| `cinnamon/lightmon@local/` | Cinnamon (Linux Mint) |
| `packaging/arch/` | PKGBUILD für CachyOS / Arch |
| `po/` | Sprachbundles (gettext), gemeinsam für alle Versionen |
| `tools/` | `build-locale.py`: kompiliert die Sprachbundles |
| `tests/` | Tests für `parse.js` und die Sprachbundles |

## Bauen und testen

```bash
node --test
./build.sh
```

`build.sh` erzeugt in `dist/`: `lightmon-plasma{5,6}-<ver>.plasmoid`, `lightmon-plasma{5,6}_<ver>_all.deb`, `lightmon-cinnamon-<ver>.zip` und `lightmon-cinnamon_<ver>_all.deb`.

## Installieren

**Jede Distribution (empfohlen):** `.plasmoid` über *Miniprogramme hinzufügen → Neue Miniprogramme holen → Aus lokaler Datei installieren*, oder:

```bash
kpackagetool6 -t Plasma/Applet -i dist/lightmon-plasma6-1.4.plasmoid   # Plasma 6
kpackagetool5 -t Plasma/Applet -i dist/lightmon-plasma5-1.4.plasmoid   # Plasma 5
```

Update: `-u` statt `-i`.

**Debian / Ubuntu / KDE neon (systemweit):**

```bash
sudo apt install ./dist/lightmon-plasma6_1.4_all.deb
```

**CachyOS / Arch (systemweit):**

```bash
./build.sh && cd packaging/arch && makepkg -si
```

Danach `plasmashell` neu starten (bzw. ab- und anmelden) und das Widget „LightMon“ ins Panel ziehen.

**Linux Mint / Cinnamon:**

```bash
sudo apt install ./dist/lightmon-cinnamon_1.4_all.deb
```

oder ohne Root das Zip nach `~/.local/share/` entpacken (enthält Applet und Sprachdateien):

```bash
unzip dist/lightmon-cinnamon-1.4.zip -d ~/.local/share/
```

Danach Rechtsklick aufs Panel → *Applets* → „LightMon“ hinzufügen. Einstellungen über Rechtsklick aufs Applet → *Konfigurieren*.

## Sprachen

Standardsprache ist Englisch. Mitgeliefert sind Deutsch (`de`), Spanisch (`es`), Französisch (`fr`) und Italienisch (`it`). Die Sprache richtet sich nach der Systemsprache, ohne passendes Bundle erscheint Englisch.

Neue Sprache ergänzen:

1. `po/lightmon.pot` nach `po/<sprache>.po` kopieren, `"Language: <sprache>\n"` im Kopf ergänzen und alle `msgstr` übersetzen. Platzhalter wie `%1` müssen erhalten bleiben.
2. In `plasma5/metadata.json` und `plasma6/metadata.json` die Zeile `"Description[<sprache>]"` ergänzen.
3. `node --test` prüft Vollständigkeit und Platzhalter, `./build.sh` packt das Bundle in alle Pakete (braucht `python3`).

Neue Texte stehen im Code auf Englisch in `i18n("…")` (Plasma) bzw. `_("…")` (Cinnamon) und müssen in `lightmon.pot` und alle `.po`-Dateien. Aus dem Quellordner statt aus `dist/` installiert, ist LightMon nur englisch.

## Hinweise

- `plasma5/`, `plasma6/` und `cinnamon/` sind getrennte Pakete mit gleichem Verhalten. `parse.js` muss in allen dreien identisch sein (prüfen `build.sh` und die Tests); `FullView.qml` unterscheidet sich nur in den Import-Zeilen und der Signal-Handler-Syntax.
- Ubuntu sperrt plasmashell per AppArmor ein. Wird plasmashell aus einer Umgebung mit gesetztem *no_new_privs* gestartet (z. B. aus einer Sandbox), darf es keine Programme mehr starten und LightMon zeigt 0 %. Neustart deshalb über `systemctl --user restart plasma-plasmashell.service`.

## Lizenz

GPL-2.0-or-later: GNU General Public License, Version 2 oder (nach Wahl) jede spätere Version. Der Text steht in [LICENSE](LICENSE).
