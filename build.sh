#!/usr/bin/env bash
# Baut .plasmoid-Dateien und .deb-Pakete für Plasma 5 und 6 sowie Zip und .deb für Cinnamon nach dist/
set -euo pipefail

cd "$(dirname "$0")"
VERSION="1.1"
PLUGIN_ID="local.lightmon"
CINNAMON_UUID="lightmon@local"
DIST="dist"

for copy in plasma5/contents/code/parse.js "cinnamon/$CINNAMON_UUID/parse.js"; do
    if ! cmp -s "$copy" plasma6/contents/code/parse.js; then
        echo "$copy unterscheidet sich von plasma6/contents/code/parse.js – bitte angleichen" >&2
        exit 1
    fi
done

if command -v zip >/dev/null; then
    ZIPPER="zip"
elif command -v bsdtar >/dev/null; then
    ZIPPER="bsdtar"
else
    echo "Weder zip noch bsdtar gefunden – bitte eines davon installieren" >&2
    exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST"

build_plasmoid() {
    local major="$1"
    local out="../$DIST/lightmon-plasma$major-$VERSION.plasmoid"
    if [ "$ZIPPER" = zip ]; then
        (cd "plasma$major" && zip -qr "$out" metadata.json contents)
    else
        (cd "plasma$major" && bsdtar --format zip -cf "$out" metadata.json contents)
    fi
}

# Das Zip enthält den Ordner lightmon@local, zum Entpacken nach ~/.local/share/cinnamon/applets/
build_cinnamon_zip() {
    local out="../$DIST/lightmon-cinnamon-$VERSION.zip"
    if [ "$ZIPPER" = zip ]; then
        (cd cinnamon && zip -qr "$out" "$CINNAMON_UUID")
    else
        (cd cinnamon && bsdtar --format zip -cf "$out" "$CINNAMON_UUID")
    fi
}

build_cinnamon_deb() {
    local name="lightmon-cinnamon"
    local root
    root="$(mktemp -d)"
    trap 'rm -rf "$root"' RETURN

    mkdir -p "$root/DEBIAN" "$root/usr/share/cinnamon/applets"
    cp -r "cinnamon/$CINNAMON_UUID" "$root/usr/share/cinnamon/applets/"
    chmod 755 "$root"
    find "$root/usr" -type d -exec chmod 755 {} +
    find "$root/usr" -type f -exec chmod 644 {} +

    cat > "$root/DEBIAN/control" <<EOF
Package: $name
Version: $VERSION
Architecture: all
Maintainer: LightMon <noreply@localhost>
Depends: cinnamon
Recommends: gnome-system-monitor
Section: x11
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Description: Leichtgewichtiger Systemmonitor für das Cinnamon-Panel
 Zeigt CPU-, RAM-Auslastung, CPU-Temperatur, Netzwerkrate und per Klick die
 Top-10-Prozesse direkt aus /proc und /sys an, ohne Hilfsprozesse.
EOF
    dpkg-deb --root-owner-group --build "$root" "$DIST/${name}_${VERSION}_all.deb" >/dev/null
}

build_deb() {
    local major="$1" depends="$2" conflicts="$3"
    local name="lightmon-plasma$major"
    local root
    root="$(mktemp -d)"
    trap 'rm -rf "$root"' RETURN

    mkdir -p "$root/DEBIAN" "$root/usr/share/plasma/plasmoids/$PLUGIN_ID"
    cp -r "plasma$major/metadata.json" "plasma$major/contents" "$root/usr/share/plasma/plasmoids/$PLUGIN_ID/"
    chmod 755 "$root"
    find "$root/usr" -type d -exec chmod 755 {} +
    find "$root/usr" -type f -exec chmod 644 {} +

    cat > "$root/DEBIAN/control" <<EOF
Package: $name
Version: $VERSION
Architecture: all
Maintainer: LightMon <noreply@localhost>
Depends: $depends
Recommends: plasma-systemmonitor
Conflicts: $conflicts
Replaces: $conflicts
Section: kde
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Description: Leichtgewichtiger Systemmonitor für das Plasma-$major-Panel
 Zeigt CPU-, RAM-Auslastung, CPU-Temperatur, Netzwerkrate und per Klick die
 Top-10-Prozesse direkt aus /proc und /sys an, ohne ksystemstats.
EOF
    dpkg-deb --root-owner-group --build "$root" "$DIST/${name}_${VERSION}_all.deb" >/dev/null
}

build_plasmoid 5
build_plasmoid 6
build_cinnamon_zip
if command -v dpkg-deb >/dev/null; then
    build_deb 5 "plasma-workspace (<< 4:6.0)" "lightmon-plasma6"
    build_deb 6 "plasma-workspace (>= 4:6.0)" "lightmon-plasma5"
    build_cinnamon_deb
else
    echo "Hinweis: dpkg-deb nicht gefunden – .deb-Pakete werden übersprungen" >&2
fi

# Quelle für das Arch-PKGBUILD
cp "$DIST/lightmon-plasma6-$VERSION.plasmoid" packaging/arch/

ls -1 "$DIST"
