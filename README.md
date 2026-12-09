# LightMon

Leichtgewichtiger Systemmonitor fürs Plasma-Panel: CPU, RAM, CPU-Temperatur, optional Netzwerk.
Liest pro Takt einmal `/proc` und `/sys` per `cat` – kein ksystemstats.

| Verzeichnis | Ziel |
|---|---|
| `plasma5/` | Plasma 5.27 (Qt 5) |
| `plasma6/` | Plasma 6 (Qt 6) |
| `packaging/arch/` | PKGBUILD für CachyOS / Arch |

## Bauen

```bash
./build.sh
```

Erzeugt in `dist/`: `lightmon-plasma{5,6}-<ver>.plasmoid` und `lightmon-plasma{5,6}_<ver>_all.deb`.

## Installieren

**Jede Distribution (empfohlen):** `.plasmoid` über *Miniprogramme hinzufügen → Neue Miniprogramme holen → Aus lokaler Datei installieren*, oder:

```bash
kpackagetool6 -t Plasma/Applet -i dist/lightmon-plasma6-1.0.plasmoid   # Plasma 6
kpackagetool5 -t Plasma/Applet -i dist/lightmon-plasma5-1.0.plasmoid   # Plasma 5
```

Update: `-u` statt `-i`.

**Debian / Ubuntu / KDE neon (systemweit):**

```bash
sudo apt install ./dist/lightmon-plasma6_1.0_all.deb
```

**CachyOS / Arch (systemweit):**

```bash
./build.sh && cd packaging/arch && makepkg -si
```

Danach `plasmashell` neu starten (bzw. ab- und anmelden) und das Widget „LightMon“ ins Panel ziehen.

## Hinweis

`plasma5/contents/code/parse.js` und `plasma6/contents/code/parse.js` müssen identisch sein – `build.sh` prüft das.
