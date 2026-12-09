#!/usr/bin/env bash
# Baut .plasmoid-Dateien und .deb-Pakete für Plasma 5 und 6 nach dist/
set -euo pipefail

cd "$(dirname "$0")"
VERSION="1.0"
PLUGIN_ID="local.lightmon"
DIST="dist"

if ! cmp -s plasma5/contents/code/parse.js plasma6/contents/code/parse.js; then
    echo "parse.js unterscheidet sich zwischen plasma5 und plasma6 – bitte angleichen" >&2
    exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST"

build_plasmoid() {
    local major="$1"
    (cd "plasma$major" && zip -qr "../$DIST/lightmon-plasma$major-$VERSION.plasmoid" metadata.json contents)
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
 Zeigt CPU-, RAM-Auslastung, CPU-Temperatur und Netzwerkrate direkt aus
 /proc und /sys an, ohne ksystemstats.
EOF
    dpkg-deb --root-owner-group --build "$root" "$DIST/${name}_${VERSION}_all.deb" >/dev/null
}

build_plasmoid 5
build_plasmoid 6
build_deb 5 "plasma-workspace (<< 4:6.0)" "lightmon-plasma6"
build_deb 6 "plasma-workspace (>= 4:6.0)" "lightmon-plasma5"

# Quelle für das Arch-PKGBUILD
cp "$DIST/lightmon-plasma6-$VERSION.plasmoid" packaging/arch/

ls -1 "$DIST"
