#!/bin/bash
# fans-setup.sh – richtet die Lüftermodi von LightMon in CoolerControl ein (läuft als Benutzer, ohne root).
#
#   tools/fans-setup.sh token          Zugangs-Token verdeckt abfragen und nur für dich lesbar ablegen
#   tools/fans-setup.sh setup          Lüfterkurven und die drei Modi „LightMon: Quiet/Normal/Cool“ anlegen bzw. erneuern
#   tools/fans-setup.sh quiet|normal|cool   Modus aktivieren (wie die Knöpfe im Widget)
#   tools/fans-setup.sh status         aktiven Modus, Temperatur und Lüfter anzeigen
#
# Das Widget selbst braucht dieses Skript nicht: Es aktiviert die Modi direkt über die REST-API und
# entscheidet die Automatik in parse.js. Die REST-API braucht einen Zugangs-Token (cc_…) mit Schreibrecht;
# du legst ihn selbst in der CoolerControl-Oberfläche an (README, Abschnitt „Lüfter“). Kein Passwort.
# Braucht curl und jq.
set -euo pipefail
export LC_ALL=C

CC_URL=${LIGHTMON_CC_URL:-https://127.0.0.1:11987}
CONF_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/lightmon
TOKEN_FILE=$CONF_DIR/coolercontrol-token
MODES="quiet normal cool"
# Name der Modi in CoolerControl (wie fanModeNames in parse.js)
MODE_PREFIX="LightMon: "

die() {
    echo "fans-setup: $*" >&2
    exit 1
}

mode_name() {
    case $1 in
        quiet) echo "${MODE_PREFIX}Quiet" ;;
        normal) echo "${MODE_PREFIX}Normal" ;;
        cool) echo "${MODE_PREFIX}Cool" ;;
    esac
}

# ---------------------------------------------------------------------------
# Lüfterkurven (°C → % Tastgrad). Normal ist die Kurve vom 2026-12-22, Quiet und Cool sind daraus abgeleitet:
# Quiet setzt später ein, Cool früher; alle erreichen 100 % vor Tjmax (90 °C beim Ryzen 9 5900X).
# Gehäuse = das Höhere aus CPU- und GPU-Hotspot-Kurve, nie unter 30 %.
curve() {
    case $1 in
        cpu-quiet)          echo '[[0,20],[50,20],[65,30],[75,45],[82,70],[88,100],[100,100]]' ;;
        cpu-normal)         echo '[[0,25],[40,25],[60,35],[70,50],[80,75],[88,100],[100,100]]' ;;
        cpu-cool)          echo '[[0,35],[40,35],[55,45],[65,60],[75,85],[82,100],[100,100]]' ;;
        gehaeuse-cpu-quiet) echo '[[0,30],[60,30],[75,45],[88,80],[100,100]]' ;;
        gehaeuse-cpu-normal) echo '[[0,30],[50,30],[70,50],[85,80],[100,100]]' ;;
        gehaeuse-cpu-cool) echo '[[0,40],[40,40],[60,55],[75,80],[85,100],[100,100]]' ;;
        gehaeuse-gpu-quiet) echo '[[0,30],[65,30],[85,55],[98,90],[110,100]]' ;;
        gehaeuse-gpu-normal) echo '[[0,30],[60,30],[80,60],[95,90],[110,100]]' ;;
        gehaeuse-gpu-cool) echo '[[0,40],[50,40],[70,60],[85,90],[95,100],[110,100]]' ;;
    esac
}

# UID des Profils in CoolerControl; Normal behält die Namen der ersten Einrichtung
profile_uid() {
    local base=$1 mode=$2
    [ "$mode" = normal ] && echo "kurve-$base" || echo "kurve-$base-$mode"
}

# ---------------------------------------------------------------------------
# REST-API

token() {
    [ -r "$TOKEN_FILE" ] || die "kein Zugangs-Token: in CoolerControl unter Access Protection → Access Tokens einen Token mit Schreibrecht anlegen und mit „$0 token“ ablegen (siehe README)"
    local t
    t=$(tr -d ' \r\n' < "$TOKEN_FILE")
    case $t in cc_*) echo "$t" ;; *) die "$TOKEN_FILE enthält keinen CoolerControl-Token (cc_…)" ;; esac
}

# api METHODE PFAD [JSON] – gibt die Antwort aus, bricht bei HTTP-Fehlern mit Meldung ab.
# Der Token geht über eine Header-Datei an curl, damit er nicht in der Prozessliste steht.
api() {
    local method=$1 path=$2 t out code
    local -a data=()
    t=$(token)
    [ $# -ge 3 ] && data=(-H 'Content-Type: application/json' --data-binary "$3")
    # Token über eine Header-Datei, damit er nicht in der Prozessliste steht
    out=$(curl -sk -m 10 -X "$method" -H @<(printf 'Authorization: Bearer %s\n' "$t") "${data[@]}" \
        -w '\n%{http_code}' "$CC_URL$path") || die "CoolerControl nicht erreichbar ($CC_URL) – läuft coolercontrold?"
    code=${out##*$'\n'}
    out=${out%$'\n'*}
    case $code in
        2??) printf '%s' "$out" ;;
        401) die "CoolerControl lehnt den Token ab (abgelaufen oder gelöscht?) – neuen anlegen" ;;
        403) die "der Token darf nichts ändern – einen Token mit Schreibrecht anlegen" ;;
        *) die "CoolerControl: $method $path → HTTP $code $(printf '%s' "$out" | head -c 200)" ;;
    esac
}

# UID des CoolerControl-Modus mit diesem Namen (leer, wenn es ihn nicht gibt)
mode_uid() {
    api GET /modes | jq -r --arg n "$(mode_name "$1")" '.modes[] | select(.name == $n) | .uid' | head -n1
}

active_mode_uid() {
    api GET /modes-active | jq -r '.current_mode_uid // ""'
}

# Modus in CoolerControl aktivieren
activate() {
    local mode=$1 uid
    uid=$(mode_uid "$mode")
    [ -n "$uid" ] || die "Modus „$(mode_name "$mode")“ fehlt in CoolerControl – einmal „$0 setup“ ausführen"
    api POST "/modes-active/$uid" >/dev/null
}

# ---------------------------------------------------------------------------
# Sensoren (alle ohne root lesbar)

hwmon_by_name() {
    local h
    for h in /sys/class/hwmon/hwmon*; do
        grep -qxE "$1" "$h/name" 2>/dev/null && { echo "$h"; return 0; }
    done
    return 1
}

# CPU-Temperatur Tctl in °C (zenpower oder k10temp)
cpu_temp() {
    local h l
    h=$(hwmon_by_name 'zenpower|k10temp') || return 1
    for l in "$h"/temp*_label; do
        [ "$(cat "$l")" = Tctl ] && { echo $(( $(cat "${l%_label}_input") / 1000 )); return 0; }
    done
    return 1
}

# ---------------------------------------------------------------------------
# Einrichten: Profile anlegen bzw. überschreiben, dann je Modus die Kanäle setzen und den Modus speichern

# Gerät finden: $1 jq-Filter auf .devices[]
device_uid() {
    printf '%s' "$DEVICES" | jq -r ".devices[] | select($1) | .uid" | head -n1
}

put_profile() {
    # $1 JSON eines Profils; PUT, wenn es die UID schon gibt, sonst POST
    local uid
    uid=$(printf '%s' "$1" | jq -r .uid)
    if printf '%s' "$PROFILES" | jq -e --arg u "$uid" '.profiles[] | select(.uid == $u)' >/dev/null; then
        api PUT /profiles "$1" >/dev/null
    else
        api POST /profiles "$1" >/dev/null
    fi
}

setup() {
    local cpu gpu nct func mode base uid name json
    DEVICES=$(api GET /devices)
    PROFILES=$(api GET /profiles)
    cpu=$(device_uid '.type == "CPU"')
    gpu=$(device_uid '.type == "GPU"')
    nct=$(device_uid '(.system_name // .name) | test("^nct6")')
    [ -n "$cpu" ] && [ -n "$gpu" ] && [ -n "$nct" ] || die "CPU, GPU oder Super-I/O (nct67xx) nicht in CoolerControl gefunden"
    # Glättung der ersten Einrichtung, sonst die Standardfunktion
    func=$(api GET /functions | jq -r 'if any(.functions[]; .uid == "glatt") then "glatt" else "0" end')

    for mode in quiet normal cool; do
        for base in cpu gehaeuse-cpu gehaeuse-gpu; do
            case $base in
                cpu) name="CPU-Lüfter"; json="{\"temp_name\":\"temp1\",\"device_uid\":\"$cpu\"}" ;;
                gehaeuse-cpu) name="Gehäuse nach CPU"; json="{\"temp_name\":\"temp1\",\"device_uid\":\"$cpu\"}" ;;
                gehaeuse-gpu) name="Gehäuse nach GPU-Hotspot"; json="{\"temp_name\":\"temp2\",\"device_uid\":\"$gpu\"}" ;;
            esac
            [ "$mode" = normal ] || name="$name ($(mode_name "$mode" | sed "s/^$MODE_PREFIX//"))"
            put_profile "$(jq -nc --arg uid "$(profile_uid "$base" "$mode")" --arg name "$name" --arg f "$func" \
                --argjson src "$json" --argjson curve "$(curve "$base-$mode")" \
                '{uid: $uid, name: $name, p_type: "Graph", speed_profile: $curve, temp_source: $src, function_uid: $f}')"
        done
        name="Gehäuse (CPU oder GPU, das Höhere)"
        [ "$mode" = normal ] || name="Gehäuse ($(mode_name "$mode" | sed "s/^$MODE_PREFIX//"))"
        put_profile "$(jq -nc --arg uid "$(profile_uid gehaeuse "$mode")" --arg name "$name" \
            --arg a "$(profile_uid gehaeuse-cpu "$mode")" --arg b "$(profile_uid gehaeuse-gpu "$mode")" \
            '{uid: $uid, name: $name, p_type: "Mix", member_profile_uids: [$a, $b], mix_function_type: "Max", function_uid: "0"}')"
        PROFILES=$(api GET /profiles)
    done

    # Kanäle setzen und den Modus aus dem gerade angewandten Zustand speichern. fan1 (Pumpe) bleibt, wie er ist.
    for mode in quiet cool normal; do
        api PUT "/devices/$nct/settings/fan2/profile" "{\"profile_uid\":\"$(profile_uid cpu "$mode")\"}" >/dev/null
        api PUT "/devices/$nct/settings/fan3/profile" "{\"profile_uid\":\"$(profile_uid gehaeuse "$mode")\"}" >/dev/null
        api PUT "/devices/$nct/settings/fan4/profile" "{\"profile_uid\":\"$(profile_uid gehaeuse "$mode")\"}" >/dev/null
        uid=$(mode_uid "$mode")
        if [ -n "$uid" ]; then
            api PUT "/modes/$uid/settings" >/dev/null
        else
            api POST /modes "$(jq -nc --arg n "$(mode_name "$mode")" '{name: $n}')" >/dev/null
        fi
        echo "Modus „$(mode_name "$mode")“ gespeichert"
    done
    # zuletzt ist Normal angewandt; aktiv setzen, damit CoolerControl ihn auch als aktiv führt
    activate normal
    echo "Fertig. Aktiv: $(mode_name normal)"
}

# ---------------------------------------------------------------------------

status() {
    local h i act name
    echo "CPU (Tctl):      $(cpu_temp || echo –) °C"
    if h=$(hwmon_by_name 'nct6[0-9]+'); then
        for i in 2 3 4; do
            printf 'fan%s:            %s U/min, %s %%\n' "$i" "$(cat "$h/fan${i}_input")" "$(( $(cat "$h/pwm$i") * 100 / 255 ))"
        done
    fi
    if [ -r "$TOKEN_FILE" ]; then
        act=$(active_mode_uid 2>/dev/null) || { echo "CoolerControl:   nicht erreichbar oder Token ungültig"; return 0; }
        name=$(api GET /modes | jq -r --arg u "$act" '.modes[] | select(.uid == $u) | .name')
        echo "CoolerControl:   ${name:-kein Modus aktiv}"
    else
        echo "CoolerControl:   kein Token in $TOKEN_FILE"
    fi
}

[ $# -eq 1 ] || die "Aufruf: $0 {$(echo $MODES | tr ' ' '|')|token|setup|status}"

case $1 in
    quiet|normal|cool)
        activate "$1"
        echo "Lüfter: $(mode_name "$1")"
        ;;
    token)
        # im Terminal verdeckt abfragen, sonst eine Zeile von stdin (z. B. aus einem Passwortmanager)
        if [ -t 0 ]; then read -rsp "CoolerControl-Zugangs-Token (cc_…, wird nicht angezeigt): " t; echo
        else read -r t || true; fi
        t=$(printf '%s' "$t" | tr -d ' \r\n')
        case $t in cc_*) ;; *) die "das ist kein CoolerControl-Token (beginnt mit cc_)" ;; esac
        install -d -m 0700 "$CONF_DIR"
        ( umask 077; printf '%s\n' "$t" > "$TOKEN_FILE.neu" )
        mv -f "$TOKEN_FILE.neu" "$TOKEN_FILE"
        unset t
        if active_mode_uid >/dev/null; then echo "Token abgelegt in $TOKEN_FILE (nur für dich lesbar), CoolerControl nimmt ihn an"
        else echo "Token abgelegt in $TOKEN_FILE, aber CoolerControl lehnt ihn ab (siehe oben)"; fi
        ;;
    setup)
        setup
        ;;
    status)
        status
        ;;
    *)
        die "unbekannter Befehl: $1 (erlaubt: $MODES token setup status)"
        ;;
esac
