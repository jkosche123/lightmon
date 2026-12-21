.pragma library

// Parst die Ausgabe von: cat /proc/stat /proc/meminfo /proc/loadavg /proc/net/dev [TEMP_FILE]
// und optional uevent-Dateien der Akkus, das Energieprofil (busctl) oder den CPU-Governor
function parse(text) {
    var r = {
        cpuTotal: 0, cpuIdle: 0,
        memTotal: 0, memAvail: 0, swapTotal: 0, swapFree: 0,
        load: null, temp: NaN,
        netRx: 0, netTx: 0,
        procs: null, cores: [],
        powerProfile: "", governor: "",
        watts: NaN
    };
    var battery = null;
    var lines = text.split("\n");
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        // /proc/<pid>/stat: "1234 (name) S ..." – Name kann Leerzeichen und Klammern enthalten
        if (/^\d+ \(/.test(line)) {
            var close = line.lastIndexOf(")");
            if (close < 0) continue;
            var rest = line.substring(close + 2).split(" ");
            // Zombies (Z) sind schon beendet und belegen nichts mehr
            if (rest.length < 22 || rest[0] === "Z") continue;
            if (!r.procs) r.procs = {};
            // rest[0] = Feld 3 (state); utime = Feld 14, stime = Feld 15, rss = Feld 24
            r.procs[line.substring(0, line.indexOf(" "))] = {
                name: line.substring(line.indexOf("(") + 1, close),
                ticks: Number(rest[11]) + Number(rest[12]),
                rssPages: Number(rest[21])
            };
            continue;
        }
        // "cpu " ist die Summe, "cpu0", "cpu1" … die einzelnen Kerne (Threads)
        if (/^cpu\d* /.test(line)) {
            var f = line.trim().split(/\s+/);
            // user nice system idle iowait irq softirq steal (guest steckt in user)
            var total = 0;
            for (var k = 1; k <= 8 && k < f.length; k++) {
                total += Number(f[k]);
            }
            var idle = Number(f[4]) + Number(f[5]);
            if (f[0] === "cpu") {
                r.cpuTotal = total;
                r.cpuIdle = idle;
            } else {
                r.cores.push({ cpuTotal: total, cpuIdle: idle });
            }
            continue;
        }
        var m = /^(MemTotal|MemAvailable|SwapTotal|SwapFree):\s+(\d+)/.exec(line);
        if (m) {
            var kb = Number(m[2]);
            if (m[1] === "MemTotal") r.memTotal = kb;
            else if (m[1] === "MemAvailable") r.memAvail = kb;
            else if (m[1] === "SwapTotal") r.swapTotal = kb;
            else r.swapFree = kb;
            continue;
        }
        m = /^(\d+\.\d+) (\d+\.\d+) (\d+\.\d+) \d+\/\d+ \d+$/.exec(line);
        if (m) {
            r.load = [Number(m[1]), Number(m[2]), Number(m[3])];
            continue;
        }
        m = /^\s*([^\s:]+):\s*(\d+)(?:\s+\d+){7}\s+(\d+)/.exec(line);
        if (m) {
            if (m[1] !== "lo") {
                r.netRx += Number(m[2]);
                r.netTx += Number(m[3]);
            }
            continue;
        }
        if (/^-?\d+$/.test(line)) {
            r.temp = Number(line) / 1000;
            continue;
        }
        // busctl get-property … ActiveProfile: s "balanced"
        m = /^s "([a-z-]+)"$/.exec(line);
        if (m) {
            r.powerProfile = m[1];
            continue;
        }
        // uevent eines Akkus; jeder Akku beginnt mit seinem Namen
        m = /^POWER_SUPPLY_(NAME|STATUS|POWER_NOW|CURRENT_NOW|VOLTAGE_NOW)=(.*)$/.exec(line);
        if (m) {
            if (m[1] === "NAME") {
                addBattery(r, battery);
                battery = {};
            }
            if (battery) battery[m[1]] = m[2];
            continue;
        }
        // scaling_governor: ein einzelnes Wort
        if (/^[a-z]+$/.test(line)) r.governor = line;
    }
    addBattery(r, battery);
    return r;
}

// Entladeleistung in Watt zu r.watts addieren; manche Akkus melden nur Strom und Spannung (µA, µV)
function addBattery(r, battery) {
    if (!battery || battery.STATUS !== "Discharging") return;
    var watts = battery.POWER_NOW !== undefined
        ? Math.abs(Number(battery.POWER_NOW)) / 1e6
        : Math.abs(Number(battery.CURRENT_NOW) * Number(battery.VOLTAGE_NOW)) / 1e12;
    if (watts > 0) r.watts = (isNaN(r.watts) ? 0 : r.watts) + watts;
}

// Bekannte Energieprofile, sparsamstes zuerst
function knownProfiles(names) {
    return ["power-saver", "balanced", "performance"].filter(function (name) {
        return names.indexOf(name) >= 0;
    });
}

// Profilnamen aus der busctl-Ausgabe der Eigenschaft "Profiles" des power-profiles-daemon
function parseProfiles(text) {
    var names = [];
    var re = /"Profile" s "([^"]*)"/g;
    var m;
    while ((m = re.exec(text)) !== null) names.push(m[1]);
    return knownProfiles(names);
}

// Prozent CPU-Last zwischen zwei Messungen
function cpuPercent(prev, cur) {
    if (!prev) return 0;
    var dTotal = cur.cpuTotal - prev.cpuTotal;
    var dIdle = cur.cpuIdle - prev.cpuIdle;
    if (dTotal <= 0) return 0;
    return Math.max(0, Math.min(100, 100 * (dTotal - dIdle) / dTotal));
}

// Last des am stärksten ausgelasteten Kerns in Prozent; erkennt Arbeit, die nur einen Thread nutzt
function corePeak(prev, cur) {
    if (!prev || prev.cores.length !== cur.cores.length) return 0;
    var peak = 0;
    for (var i = 0; i < cur.cores.length; i++) peak = Math.max(peak, cpuPercent(prev.cores[i], cur.cores[i]));
    return peak;
}

// ---------- Automatik für das Energieprofil ----------
// Schwellen in Prozent (total = alle Kerne, peak = stärkster Kern) und Zeiten in Millisekunden
var autoConfig = {
    midTotal: 10, midPeak: 60,     // ab hier Ausgewogen
    highTotal: 40, highPeak: 90,   // ab hier Leistung
    upMid: 4000,                   // so lange Last, bevor von Energiesparen auf Ausgewogen geschaltet wird
    upHigh: 6000,                  // so lange hohe Last, bevor auf Leistung geschaltet wird
    holdHigh: 30000,               // Leistung bleibt so lange nach der letzten hohen Messung
    holdMid: 60000                 // nach so langer Zeit ohne Last geht es auf Energiesparen
};

var autoRanks = ["power-saver", "balanced", "performance"];

// 0 = keine Last, 1 = mittlere, 2 = hohe Last
function autoLevel(total, peak, cfg) {
    var c = cfg || autoConfig;
    if (total >= c.highTotal || peak >= c.highPeak) return 2;
    if (total >= c.midTotal || peak >= c.midPeak) return 1;
    return 0;
}

// Frischer Zustand beim Einschalten der Automatik: sie entscheidet ab der nächsten Messung allein nach der Last
function autoInit(profile) {
    return { profile: profile, midSince: null, highSince: null, lastMid: null, lastHigh: null };
}

// Ein Schritt der Automatik. sample = { time, dt (Länge der Messung in ms), total, peak }.
// Liefert { state, profile, reason }; reason = { code: "high"|"core"|"load"|"hold"|"idle", value }
// profile ist das Profil, das jetzt gelten soll (nur aus available)
function autoStep(state, sample, available, cfg) {
    var c = cfg || autoConfig;
    var now = sample.time;
    // Beginn der Messung: eine Messung über 2 s mit Last zählt schon als 2 s Last
    var start = now - Math.max(0, sample.dt || 0);
    var level = autoLevel(sample.total, sample.peak, c);
    var s = {
        profile: state.profile,
        midSince: level >= 1 ? (state.midSince !== null ? state.midSince : start) : null,
        highSince: level >= 2 ? (state.highSince !== null ? state.highSince : start) : null,
        lastMid: level >= 1 ? now : state.lastMid,
        lastHigh: level >= 2 ? now : state.lastHigh
    };
    var cur = Math.max(0, autoRanks.indexOf(s.profile));
    var up = s.highSince !== null && now - s.highSince >= c.upHigh ? 2
        : s.midSince !== null && now - s.midSince >= c.upMid ? 1 : 0;
    var hold = cur >= 2 && s.lastHigh !== null && now - s.lastHigh < c.holdHigh ? 2
        : cur >= 1 && s.lastMid !== null && now - s.lastMid < c.holdMid ? 1 : 0;
    // hoch sofort, sobald die Last lange genug anliegt; runter erst nach dem Nachlauf
    var target = Math.max(up, hold);
    var profile = autoPick(target, available);
    s.profile = profile;

    var reason;
    var rank = Math.max(0, autoRanks.indexOf(profile));
    if (rank > up && rank > 0) {
        var left = rank >= 2 ? c.holdHigh - (now - s.lastHigh) : c.holdMid - (now - s.lastMid);
        reason = { code: "hold", value: Math.max(1, Math.ceil(left / 1000)) };
    } else if (level === 0) {
        reason = { code: "idle", value: Math.round(sample.total) };
    } else if (sample.total >= (level >= 2 ? c.highTotal : c.midTotal)) {
        reason = { code: "load", value: Math.round(sample.total) };
    } else {
        reason = { code: "core", value: Math.round(sample.peak) };
    }
    return { state: s, profile: profile, reason: reason };
}

// Höchstes verfügbares Profil bis zur gewünschten Stufe, sonst das sparsamste verfügbare
function autoPick(rank, available) {
    for (var r = rank; r >= 0; r--) {
        if (available.indexOf(autoRanks[r]) >= 0) return autoRanks[r];
    }
    return available.length > 0 ? available[0] : autoRanks[rank];
}

// Klick aufs Symbol: Automatik → Energiesparen → Ausgewogen → Leistung → Automatik.
// current = "auto" oder das von Hand gewählte Profil
function nextProfileChoice(current, available) {
    var order = ["auto"].concat(available);
    var i = order.indexOf(current);
    return order[(i + 1) % order.length];
}

// Top-n-Prozesse. cpu = Anteil an der Gesamt-CPU (alle Kerne) seit der letzten Messung,
// NaN solange es keine Vergleichsmessung gibt. sortBy: "cpu" oder "mem"
function topProcesses(prev, cur, sortBy, n, pageSize) {
    if (!cur.procs) return [];
    var dTotal = prev ? cur.cpuTotal - prev.cpuTotal : 0;
    var list = [];
    for (var pid in cur.procs) {
        var p = cur.procs[pid];
        var cpu = NaN;
        var old = prev && prev.procs ? prev.procs[pid] : null;
        // gleicher Name schützt vor wiederverwendeten PIDs
        if (old && old.name === p.name && dTotal > 0) {
            cpu = Math.max(0, 100 * (p.ticks - old.ticks) / dTotal);
        }
        list.push({ pid: Number(pid), name: p.name, cpu: cpu, mem: p.rssPages * pageSize });
    }
    list.sort(function (a, b) {
        if (sortBy === "mem") return b.mem - a.mem;
        var ca = isNaN(a.cpu) ? -1 : a.cpu;
        var cb = isNaN(b.cpu) ? -1 : b.cpu;
        return cb - ca || b.mem - a.mem;
    });
    return list.slice(0, n);
}

// Neuer Verlauf mit dem zusätzlichen Wert; Werte, die älter als span sind, fallen heraus
function historyAdd(list, time, value, span) {
    var next = list.filter(function (p) { return p.time >= time - span && p.time < time; });
    if (!isNaN(value)) next.push({ time: time, value: value });
    return next;
}

// Verlauf als Punkte mit x und y von 0 bis 1 (rechts = jetzt, oben = top oder der größte Wert darüber)
function sparkline(list, now, span, bottom, top) {
    list.forEach(function (p) { top = Math.max(top, p.value); });
    return list.map(function (p) {
        return {
            x: Math.max(0, Math.min(1, 1 - (now - p.time) / span)),
            y: Math.max(0, (p.value - bottom) / (top - bottom))
        };
    });
}

function formatBytes(bytes) {
    var units = ["B", "KiB", "MiB", "GiB", "TiB"];
    var i = 0;
    // ab 1000 schon zur nächsten Einheit, damit höchstens drei Vorkommastellen entstehen
    while (bytes >= 1000 && i < units.length - 1) {
        bytes /= 1024;
        i++;
    }
    return (i === 0 ? bytes.toFixed(0) : bytes.toFixed(1)) + " " + units[i];
}

function formatRate(bytesPerSec) {
    return formatBytes(bytesPerSec) + "/s";
}

// Werte, die im Panel und im Popup stehen können, in der Standardreihenfolge
var itemKeysInOrder = ["power", "cpu", "mem", "temp", "net", "watts", "procs"];

function defaultItem(key, legacy) {
    var old = legacy || {};
    var panel = { net: old.net === true, temp: old.temp !== false, watts: old.watts !== false, procs: false };
    return { key: key, panel: key in panel ? panel[key] : true, popup: key !== "watts" };
}

// Gespeicherte Anordnung (JSON-Text oder Liste) als vollständige Liste { key, panel, popup }.
// Ist nichts gespeichert, gelten die Schalter showTemp, showNet und showPower aus Version 1.3 (legacy)
function layoutItems(stored, legacy) {
    var list = stored;
    if (typeof stored === "string") {
        try {
            list = JSON.parse(stored);
        } catch (e) {
            list = [];
        }
    }
    var items = [];
    var seen = {};
    for (var i = 0; list && i < list.length; i++) {
        var key = list[i] ? list[i].key : "";
        if (itemKeysInOrder.indexOf(key) < 0 || seen[key]) continue;
        seen[key] = true;
        items.push({ key: key, panel: key !== "procs" && list[i].panel === true, popup: list[i].popup === true });
    }
    itemKeysInOrder.forEach(function (k) {
        if (!seen[k]) items.push(defaultItem(k, legacy));
    });
    // die Prozessliste steht im Popup immer unten
    return items.filter(function (it) { return it.key !== "procs"; })
        .concat(items.filter(function (it) { return it.key === "procs"; }));
}

// place: "panel" oder "popup"
function itemKeys(items, place) {
    return items.filter(function (it) { return it[place]; }).map(function (it) { return it.key; });
}

function moveItem(items, index, step) {
    var next = items.slice();
    var target = index + step;
    if (target < 0 || target >= next.length || next[index].key === "procs" || next[target].key === "procs") return next;
    next[index] = items[target];
    next[target] = items[index];
    return next;
}

function setItem(items, index, place, on) {
    return items.map(function (it, i) {
        var copy = { key: it.key, panel: it.panel, popup: it.popup };
        if (i === index) copy[place] = on;
        return copy;
    });
}

function presetItems(legacy, wattsInPopup) {
    return itemKeysInOrder.map(function (k) {
        var it = defaultItem(k, legacy);
        if (k === "watts") it.popup = wattsInPopup;
        return it;
    });
}

// Vorlagen für die Einstellungen; dieselben stehen in settings-schema.json der Cinnamon-Version
var presets = [
    { name: "standard", bars: true, compact: false, items: presetItems({}, false) },
    { name: "compact", bars: true, compact: true, items: presetItems({}, false) },
    { name: "text", bars: false, compact: false, items: presetItems({}, false) },
    { name: "all", bars: true, compact: false, items: presetItems({ net: true }, true) }
];

// Name der Vorlage, die genau den aktuellen Einstellungen entspricht, sonst ""
function presetName(items, bars, compact) {
    for (var i = 0; i < presets.length; i++) {
        var p = presets[i];
        if (p.bars === bars && p.compact === compact && JSON.stringify(p.items) === JSON.stringify(items)) return p.name;
    }
    return "";
}
