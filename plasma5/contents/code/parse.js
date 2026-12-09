.pragma library

// Parst die Ausgabe von: cat /proc/stat /proc/meminfo /proc/loadavg /proc/net/dev [TEMP_FILE]
function parse(text) {
    var r = {
        cpuTotal: 0, cpuIdle: 0,
        memTotal: 0, memAvail: 0, swapTotal: 0, swapFree: 0,
        load: null, temp: NaN,
        netRx: 0, netTx: 0
    };
    var lines = text.split("\n");
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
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

function formatBytes(bytes) {
    var units = ["B", "KiB", "MiB", "GiB", "TiB"];
    var i = 0;
    while (bytes >= 1024 && i < units.length - 1) {
        bytes /= 1024;
        i++;
    }
    return (i === 0 ? bytes.toFixed(0) : bytes.toFixed(1)) + " " + units[i];
}

function formatRate(bytesPerSec) {
    return formatBytes(bytesPerSec) + "/s";
}
