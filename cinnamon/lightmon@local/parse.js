.pragma library

// Parst die Ausgabe von: cat /proc/stat /proc/meminfo /proc/loadavg /proc/net/dev [TEMP_FILE]
function parse(text) {
    var r = {
        cpuTotal: 0, cpuIdle: 0,
        memTotal: 0, memAvail: 0, swapTotal: 0, swapFree: 0,
        load: null, temp: NaN,
        netRx: 0, netTx: 0,
        procs: null
    };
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
        if (line.indexOf("cpu ") === 0) {
            var f = line.trim().split(/\s+/);
            // user nice system idle iowait irq softirq steal (guest steckt in user)
            var total = 0;
            for (var k = 1; k <= 8 && k < f.length; k++) {
                total += Number(f[k]);
            }
            r.cpuTotal = total;
            r.cpuIdle = Number(f[4]) + Number(f[5]);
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
        }
    }
    return r;
}

// Prozent CPU-Last zwischen zwei Messungen
function cpuPercent(prev, cur) {
    if (!prev) return 0;
    var dTotal = cur.cpuTotal - prev.cpuTotal;
    var dIdle = cur.cpuIdle - prev.cpuIdle;
    if (dTotal <= 0) return 0;
    return Math.max(0, Math.min(100, 100 * (dTotal - dIdle) / dTotal));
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
