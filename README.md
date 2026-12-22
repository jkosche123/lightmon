# LightMon

Leichtgewichtiger Systemmonitor fürs Panel von KDE Plasma und Cinnamon (Linux Mint): CPU, RAM, CPU-Temperatur, optional Netzwerk.
Liest pro Takt einmal `/proc` und `/sys` – unter Plasma per `cat` ohne ksystemstats, unter Cinnamon direkt im Panel-Prozess ohne Hilfsprozesse (nur der Lüfterbereich ruft `curl` für CoolerControl auf).

**Klick aufs Widget** öffnet ein Popup mit (von oben nach unten; die Prozessliste lässt sich in den Einstellungen unter *Prozessliste* auch nach unten stellen):

- **Top-10-Prozesse** mit PID, Name, CPU und RAM, sortierbar per Klick auf eine Spaltenüberschrift; ein zweiter Klick kehrt die Reihenfolge um. Ausgewählt werden immer die zehn Prozesse mit der meisten CPU (bei „RAM“ mit dem meisten Speicher), „PID“ und „Prozess“ ordnen nur diese um
  - CPU = aktueller Anteil an der Gesamt-CPU (alle Kerne) seit der letzten Messung, nicht der Durchschnitt seit Prozessstart
  - Maus über einer Zeile zeigt die vollständige Befehlszeile
  - Klick auf eine Zeile: *PID kopieren*, *Namen kopieren*, *Befehlszeile kopieren*, *Liste kopieren* (alle angezeigten Prozesse als Text mit Tabs: PID, Name, CPU, RAM) oder *Beenden…* (SIGTERM, mit Bestätigung; fremde Prozesse scheitern mit „keine Berechtigung“)
- Kennzahlen: CPU (mit Load), RAM, Temperatur (mit Swap), Netz ↓/↑, jeweils mit Verlaufskurve der letzten Minute
- Umschalter für das Energieprofil, auch mit Automatik nach CPU-Last
- **Lüfter** (optional, über [CoolerControl](https://gitlab.com/coolercontrol/coolercontrol)): Modus Leise / Normal / Kühl / Automatik, Drehzahl und Tastgrad von CPU- und Gehäuselüftern
- Die Abschnitte *Lüfter* und *Top-10-Prozesse* lassen sich per Klick auf ihre Überschrift ein- und ausklappen. Eingeklappt liest LightMon die Prozesse gar nicht. Sortierung und eingeklappte Abschnitte bleiben über Neustarts erhalten
- Knopf *Systemüberwachung* öffnet plasma-systemmonitor bzw. unter Cinnamon gnome-system-monitor

**Energieprofil:** Das aktive Profil steht immer als Symbol im Panel (Blatt = Energiesparen, Halbkreis = Ausgewogen, Rakete = Leistung; grün, neutral bzw. orange) und mit Namen im Tooltip. **Linksklick aufs Symbol** schaltet reihum zum nächsten Profil, **Rechtsklick aufs Widget** bietet alle zur Auswahl. Voraussetzung ist der `power-profiles-daemon` (oder `tuned-ppd`); angeboten werden nur Profile, die der Rechner unterstützt. Ohne den Dienst zeigt LightMon nur den Namen des CPU-Governors an, denn den darf nur root ändern.

**Automatik:** Als vierter Eintrag neben den drei Profilen (im Popup, im Rechtsklick-Menü und beim Durchklicken des Symbols: Automatik → Energiesparen → Ausgewogen → Leistung → Automatik) wählt LightMon das Profil selbst nach der CPU-Last. Im Panel trägt das Symbol dann ein kleines „A“, Tooltip und Popup zeigen z. B. „Automatik → Leistung (CPU 63 %)“.

| Lage | Profil |
|---|---|
| keine Last: alle Kerne zusammen unter 10 % und kein Kern über 60 % | Energiesparen |
| ab 10 % gesamt oder ein Kern ab 60 %, 4 s lang | Ausgewogen |
| ab 40 % gesamt oder ein Kern ab 90 %, 6 s lang | Leistung |

- **Hysterese:** Hoch geht es nach 4 bzw. 6 s anhaltender Last, kurze Spitzen (z. B. ein Programmstart) schalten nichts um. Leistung bleibt 30 s nach der letzten hohen Messung, danach kommt Ausgewogen. Energiesparen folgt erst nach 60 s ohne Last. Der Grund zeigt währenddessen einen Countdown („Nachlauf noch 14 s“).
- **Ein Kern reicht:** Auf vielen Kernen (24 Threads beim Ryzen 9 5900X) macht ein voll ausgelasteter Thread nur gut 4 % Gesamtlast aus. Deshalb zählt auch der am stärksten ausgelastete Kern, der Grund lautet dann z. B. „ein Kern bei 97 %“.
- **Aus:** Ein von Hand gewähltes Profil schaltet die Automatik aus. Das gilt auch, wenn ein anderes Programm (z. B. Plasmas Energieverwaltung) das Profil umstellt: LightMon merkt das bei der nächsten Abfrage (unter Plasma spätestens nach 10 s), schaltet die Automatik aus und meldet es.
- Die Einstellung bleibt über Neustarts erhalten. Lässt sich das Profil nicht setzen (z. B. weil die Sitzung gerade nicht aktiv ist), versucht es die Automatik nach 30 s still erneut.
- Schwellen und Zeiten stehen in `parse.js` in `autoConfig`, die Entscheidung trifft `autoStep()`. Die Tests spielen Lastverläufe ohne echten Rechner durch.
- Mehrere LightMon-Widgets mit eingeschalteter Automatik stören sich: Der erste Wechsel des einen schaltet die Automatik des anderen aus. Also nur in einem Widget einschalten.

*Warum im Widget und nicht als systemd-User-Dienst?* Der power-profiles-daemon erlaubt jedem Benutzer der aktiven Sitzung den Wechsel ohne Passwort (polkit `switch-profile`: `allow_active=yes`). Root braucht also keiner der beiden Wege, auch ein User-Dienst dürfte umschalten (geprüft mit `systemd-run --user`). Für das Widget spricht:

- LightMon liest `/proc/stat` ohnehin in jedem Takt. Die Automatik kostet keinen zusätzlichen Prozess und keine zweite Messung.
- Keine Installation neben dem `.plasmoid`, keine Unit-Dateien.
- Dieselbe getestete `parse.js` gilt für Plasma 5, Plasma 6 und Cinnamon. Ein Dienst bräuchte die Logik ein zweites Mal in einer anderen Sprache.
- Ein- und Ausschalten und Anzeige bleiben an einer Stelle.

Ein User-Dienst liefe ebenfalls nur, solange du angemeldet bist. Er brächte nur dann etwas, wenn plasmashell abstürzt oder das Widget nicht im Panel steht. Dann bleibt einfach das zuletzt gesetzte Profil aktiv, bis das Widget wieder läuft.

**Akkubetrieb:** Neben dem Symbol steht der aktuelle Verbrauch in Watt, sofern der Akku ihn meldet (abschaltbar).

**Was wohin:** In den Einstellungen legst du fest, welche Werte im Panel und im Popup stehen und in welcher Reihenfolge. Vier Vorlagen gibt es zum Anklicken – „Standard“, „Kompakt“ (nur Balken, Temperatur und Symbol; die Zahlen stehen im Tooltip), „Nur Text“ und „Alles“ –, darunter lässt sich jeder Wert einzeln ein- und ausschalten und verschieben. Im Popup gilt die Reihenfolge für die Kacheln, die Prozessliste steht je nach Einstellung *Prozessliste: Oben/Unten* über oder unter allem anderen. Lüfter und Prozessliste gibt es nur im Popup. Jeder Wert hat einen festen Platz, damit im Panel nichts springt. Das gilt auch beim Wechsel des Energieprofils und der Automatik: Das Symbol behält seinen Platz, bis zur ersten Abfrage als leerer Platzhalter. Das „A“ der Automatik liegt über dem Symbol und braucht keinen eigenen Platz. Ohne power-profiles-daemon ist der Governor-Text so breit wie der längste Name („conservative“), die Temperatur zeigt vor der ersten Messung „–°“. Ausgeblendet wird nur, was es gar nicht gibt (kein Sensor), und der Verbrauch, solange der Akku nicht entlädt.

Die Prozessliste wird nur gelesen, solange das Popup offen ist, und auch dann nur etwa alle 4 Sekunden – im Panel bleibt es unter Plasma bei einem `cat` pro Takt. Das Energieprofil fragt Plasma alle 10 Sekunden per `busctl` ab (und sofort beim Öffnen des Popups), Cinnamon wird vom Dienst benachrichtigt. Die Lüfter liest LightMon nur, solange das Popup offen ist, der Tooltip angezeigt wird oder die Lüfter-Automatik läuft, dann mit einem einzigen `grep` pro Takt. CoolerControl fragt es nur bei offenem Popup oder laufender Automatik ab (alle 30 s). Gemessen am Ryzen 9 5900X: ein Takt ohne Lüfter etwa 1,6 ms, mit Lüftern 2,6 ms (vorher 3,9 ms), eine CoolerControl-Abfrage rund 55 ms.

| Verzeichnis | Ziel |
|---|---|
| `plasma5/` | Plasma 5.27 (Qt 5) |
| `plasma6/` | Plasma 6 (Qt 6) |
| `cinnamon/lightmon@local/` | Cinnamon (Linux Mint) |
| `packaging/arch/` | PKGBUILD für CachyOS / Arch |
| `po/` | Sprachbundles (gettext), gemeinsam für alle Versionen |
| `tools/` | `build-locale.py`: kompiliert die Sprachbundles; `fans-setup.sh`: Lüftermodi in CoolerControl einrichten |
| `tests/` | Tests für `parse.js`, den Lüfterbereich und die Sprachbundles |

## Lüfter

Der Lüfterbereich steht im Popup unter dem Energieprofil und im Rechtsklick-Menü. Im Panel erscheint er nicht, der Tooltip zeigt Modus und Drehzahlen. Er erscheint nur, wenn der Rechner einen Super-I/O-Chip von Nuvoton (`nct67xx`, Treiber `nct6775`) hat. Geschaltet wird über die REST-API von CoolerControl (getestet mit 5.1.1, `https://127.0.0.1:11987`), gemessen direkt in `/sys/class/hwmon`.

- **CPU-Lüfter** = Kanal 2 (`fan2`/`pwm2`), **Gehäuselüfter** = Kanäle 3 und 4. Kanal 1 (beim MSI B450 Tomahawk die Pumpe) fasst LightMon nie an. Andere Belegungen stehen in `parse.js` (`fanCpuChannel`, `fanCaseChannels`) und in `tools/fans-setup.sh`.
- Die Kurven legt `tools/fans-setup.sh setup` als Profile in CoolerControl an (°C → Tastgrad). Gehäuse = das Höhere aus einer Kurve auf die CPU-Temperatur und einer auf den GPU-Hotspot.

| Modus | CPU-Lüfter | Gehäuse (CPU-Anteil) | Gehäuse (GPU-Hotspot) |
|---|---|---|---|
| Leise | 20 % bis 50 °C, 45 % bei 75 °C, 100 % ab 88 °C | 30 % bis 60 °C, 80 % bei 88 °C | 30 % bis 65 °C, 90 % bei 98 °C |
| Normal | 25 % bis 40 °C, 50 % bei 70 °C, 100 % ab 88 °C | 30 % bis 50 °C, 80 % bei 85 °C | 30 % bis 60 °C, 90 % bei 95 °C |
| Kühl | 35 % bis 40 °C, 60 % bei 65 °C, 100 % ab 82 °C | 40 % bis 40 °C, 100 % ab 85 °C | 40 % bis 50 °C, 100 % ab 95 °C |

**Automatik:** Sie wählt nur zwischen Normal und Kühl, nie Leise:

| Lage | Modus |
|---|---|
| GPU rechnet: ein ROCm-Prozess (z. B. Ollama) läuft und die GPU ist zu mindestens 50 % ausgelastet, 4 s lang – oder die Automatik von GPU-Modus hat „KI“ gewählt | Kühl |
| CPU-Temperatur ab 75 °C, eine Minute lang | Kühl |
| 2 Minuten nach dem letzten Anlass | zurück auf Normal |

- ROCm-Prozesse listet der Kernel für jeden lesbar unter `/sys/class/kfd/kfd/proc`. Ein geladenes Modell allein reicht nicht: Ollama hält die GPU auch im Leerlauf offen, deshalb zählt erst die Auslastung (`gpu_busy_percent`).
- Popup und Tooltip zeigen z. B. „Automatik → Kühl (ollama rechnet, GPU 97 %)“, „CPU seit einer Minute 80 °C“ oder „Nachlauf noch 87 s“.
- Ein von Hand gewählter Modus schaltet die Automatik aus. Wird der Modus in der CoolerControl-Oberfläche umgestellt, merkt LightMon das bei der nächsten Abfrage (alle 30 s und beim Öffnen des Popups), schaltet die Automatik aus und meldet es.
- Schwellen und Zeiten stehen in `parse.js` in `fanAutoConfig`, die Entscheidung trifft `fanAutoStep()`. Sie läuft wie die Energie-Automatik im Widget, ohne eigenen Dienst (Begründung oben). Ohne laufendes Widget bleibt der zuletzt gesetzte Modus aktiv, und die Kurven selbst regelt CoolerControl ohnehin weiter.

**Einrichten (einmalig, ohne root):**

1. CoolerControl installieren und starten (`coolercontrold`), die Lüfter müssen dort steuerbar sein.
2. In der CoolerControl-Oberfläche (`https://127.0.0.1:11987` oder die App) im Schloss-Menü **Access Protection** → **Access Tokens** einen neuen Token anlegen. Einen Namen eingeben (z. B. „LightMon“) und **Schreibrecht** wählen (nicht *Read-only*, damit können keine Modi umgeschaltet werden). Den angezeigten Token (`cc_…`) kopieren, er erscheint nur einmal.
3. Token ablegen. Das Skript fragt ihn verdeckt ab und speichert ihn in `~/.config/lightmon/coolercontrol-token` mit Rechten `600`, nur für dich lesbar. Er gehört nicht ins Repository, und LightMon speichert und fragt kein Passwort:

   ```bash
   tools/fans-setup.sh token
   ```

4. Kurven und die drei Modi „LightMon: Quiet“, „LightMon: Normal“, „LightMon: Cool“ in CoolerControl anlegen (erneut aufgerufen, aktualisiert es sie). Danach ist Normal aktiv:

   ```bash
   tools/fans-setup.sh setup
   ```

`tools/fans-setup.sh status` zeigt den aktiven Modus, die Temperatur und die Lüfter. `tools/fans-setup.sh quiet|normal|cool` schaltet wie die Knöpfe. Das Skript braucht `curl` und `jq`, das Widget nur `curl`. Den Token gibt LightMon über stdin an curl (`-H @-`), damit er nicht in der Prozessliste steht. CoolerControl prüft ihn bei jeder Anfrage. Fehlt er, ist er abgelaufen, nur lesend oder fehlen die Modi, zeigt das Popup den Grund an.

## Bauen und testen

```bash
node --test
./build.sh
```

`build.sh` erzeugt in `dist/`: `lightmon-plasma{5,6}-<ver>.plasmoid`, `lightmon-plasma{5,6}_<ver>_all.deb`, `lightmon-cinnamon-<ver>.zip` und `lightmon-cinnamon_<ver>_all.deb`.

## Installieren

**Jede Distribution (empfohlen):** `.plasmoid` über *Miniprogramme hinzufügen → Neue Miniprogramme holen → Aus lokaler Datei installieren*, oder:

```bash
kpackagetool6 -t Plasma/Applet -i dist/lightmon-plasma6-1.6.plasmoid   # Plasma 6
kpackagetool5 -t Plasma/Applet -i dist/lightmon-plasma5-1.6.plasmoid   # Plasma 5
```

Update: `-u` statt `-i`.

**Debian / Ubuntu / KDE neon (systemweit):**

```bash
sudo apt install ./dist/lightmon-plasma6_1.6_all.deb
```

**CachyOS / Arch (systemweit):**

```bash
./build.sh && cd packaging/arch && makepkg -si
```

Danach `plasmashell` neu starten (bzw. ab- und anmelden) und das Widget „LightMon“ ins Panel ziehen.

**Linux Mint / Cinnamon:**

```bash
sudo apt install ./dist/lightmon-cinnamon_1.6_all.deb
```

oder ohne Root das Zip nach `~/.local/share/` entpacken (enthält Applet und Sprachdateien):

```bash
unzip dist/lightmon-cinnamon-1.6.zip -d ~/.local/share/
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
