#!/usr/bin/env bash
# Baut .plasmoid-Dateien und .deb-Pakete für Plasma 5 und 6 sowie Zip und .deb für Cinnamon nach dist/
set -euo pipefail

cd "$(dirname "$0")"
VERSION="1.4"
PLUGIN_ID="local.lightmon"
CINNAMON_UUID="lightmon@local"
DIST="dist"

for copy in plasma5/contents/code/parse.js "cinnamon/$CINNAMON_UUID/parse.js"; do
    if ! cmp -s "$copy" plasma6/contents/code/parse.js; then
        echo "$copy unterscheidet sich von plasma6/contents/code/parse.js – bitte angleichen" >&2
        exit 1
    fi
done
if ! cmp -s plasma5/contents/ui/LayoutEditor.qml plasma6/contents/ui/LayoutEditor.qml; then
    echo "LayoutEditor.qml unterscheidet sich zwischen plasma5 und plasma6 – bitte angleichen" >&2
    exit 1
fi

if command -v zip >/dev/null; then
    ZIPPER="zip"
elif command -v bsdtar >/dev/null; then
    ZIPPER="bsdtar"
else
    echo "Weder zip noch bsdtar gefunden – bitte eines davon installieren" >&2
    exit 1
fi

if ! command -v python3 >/dev/null; then
    echo "python3 nicht gefunden – wird für die Sprachdateien gebraucht" >&2
    exit 1
fi

rm -rf "$DIST"
mkdir -p "$DIST"
DIST_ABS="$PWD/$DIST"

# Quellen plus Sprachdateien aus po/ werden hier zusammengestellt und von dort gepackt
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
for major in 5 6; do
    cp -r "plasma$major" "$STAGE/"
    python3 tools/build-locale.py "$STAGE/plasma$major/contents/locale" "plasma_applet_$PLUGIN_ID"
done
mkdir -p "$STAGE/share/cinnamon/applets"
cp -r "cinnamon/$CINNAMON_UUID" "$STAGE/share/cinnamon/applets/"
python3 tools/build-locale.py "$STAGE/share/locale" "$CINNAMON_UUID"
find "$STAGE" -type d -exec chmod 755 {} +
find "$STAGE" -type f -exec chmod 644 {} +

build_plasmoid() {
    local major="$1"
    local out="$DIST_ABS/lightmon-plasma$major-$VERSION.plasmoid"
    if [ "$ZIPPER" = zip ]; then
        (cd "$STAGE/plasma$major" && zip -qr "$out" metadata.json contents)
    else
        (cd "$STAGE/plasma$major" && bsdtar --format zip -cf "$out" metadata.json contents)
    fi
}

# Das Zip enthält cinnamon/applets/lightmon@local und locale/, zum Entpacken nach ~/.local/share/
build_cinnamon_zip() {
    local out="$DIST_ABS/lightmon-cinnamon-$VERSION.zip"
    if [ "$ZIPPER" = zip ]; then
        (cd "$STAGE/share" && zip -qr "$out" cinnamon locale)
    else
        (cd "$STAGE/share" && bsdtar --format zip -cf "$out" cinnamon locale)
    fi
}

build_cinnamon_deb() {
    local name="lightmon-cinnamon"
    local root
    root="$(mktemp -d)"
    trap 'rm -rf "$root"' RETURN

    mkdir -p "$root/DEBIAN" "$root/usr"
    cp -r "$STAGE/share" "$root/usr/"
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
Suggests: power-profiles-daemon
Section: x11
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Description: Lightweight system monitor for the Cinnamon panel
 Shows CPU and RAM usage, CPU temperature, network rate and, on click, the
 top 10 processes. Shows and switches the power profile. Reads /proc and /sys directly, without helper processes.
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
    cp -r "$STAGE/plasma$major/metadata.json" "$STAGE/plasma$major/contents" "$root/usr/share/plasma/plasmoids/$PLUGIN_ID/"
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
Suggests: power-profiles-daemon
Conflicts: $conflicts
Replaces: $conflicts
Section: kde
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Description: Lightweight system monitor for the Plasma $major panel
 Shows CPU and RAM usage, CPU temperature, network rate and, on click, the
 top 10 processes. Shows and switches the power profile. Reads /proc and /sys directly, without ksystemstats.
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
