// Tests für contents/code/parse.js – ausführen mit: node --test
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

function load(version) {
    const file = path.join(__dirname, "..", version, "contents", "code", "parse.js");
    const src = fs.readFileSync(file, "utf8").replace(/^\.pragma library\s*/, "");
    const ctx = {};
    vm.runInNewContext(src, ctx);
    return ctx;
}

const P = load("plasma6");

const SNAPSHOT_1 = [
    "cpu  1000 0 500 8000 500 0 0 0 0 0",
    "cpu0 500 0 250 4000 250 0 0 0 0 0",
    "intr 12345 1 2 3",
    "MemTotal:       16000000 kB",
    "MemAvailable:    4000000 kB",
    "SwapTotal:       2000000 kB",
    "SwapFree:        1500000 kB",
    "0.50 0.40 0.30 2/900 12345",
    "Inter-|   Receive",
    " face |bytes    packets errs drop fifo frame compressed multicast|bytes",
    "    lo: 999 1 0 0 0 0 0 0 999 1 0 0 0 0 0 0",
    "  eth0: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0",
    "1 (systemd) S 0 1 1 0 -1 4194560 0 0 0 0 10 5 0 0 20 0 1 0 1 1000 300 0",
    "42 (Web Content) R 1 42 42 0 -1 0 0 0 0 0 100 50 0 0 20 0 1 0 1 1000 2000 0",
    "77 (weird) name)) S 1 77 77 0 -1 0 0 0 0 0 1 1 0 0 20 0 1 0 1 1000 50 0",
    "55000"
].join("\n");

// 1000 Jiffies später: Web Content +300, systemd +10, weird +0
const SNAPSHOT_2 = SNAPSHOT_1
    .replace("cpu  1000 0 500 8000 500", "cpu  1400 0 700 8400 500")
    .replace("  eth0: 1000 10", "  eth0: 5000 10")
    .replace("(Web Content) R 1 42 42 0 -1 0 0 0 0 0 100 50", "(Web Content) R 1 42 42 0 -1 0 0 0 0 0 300 150")
    .replace("(systemd) S 0 1 1 0 -1 4194560 0 0 0 0 10 5", "(systemd) S 0 1 1 0 -1 4194560 0 0 0 0 15 10");

test("parse liest System-Kennzahlen", () => {
    const r = P.parse(SNAPSHOT_1);
    assert.equal(r.cpuTotal, 10000);
    assert.equal(r.cpuIdle, 8500);
    assert.equal(r.memTotal, 16000000);
    assert.equal(r.memAvail, 4000000);
    assert.equal(r.swapFree, 1500000);
    assert.deepEqual(Array.from(r.load), [0.5, 0.4, 0.3]);
    assert.equal(r.netRx, 1000);
    assert.equal(r.netTx, 2000);
    assert.equal(r.temp, 55);
});

test("parse liest Prozesse inklusive Namen mit Leerzeichen und Klammern", () => {
    const r = P.parse(SNAPSHOT_1);
    assert.deepEqual(Object.keys(r.procs).sort(), ["1", "42", "77"]);
    assert.equal(r.procs["42"].name, "Web Content");
    assert.equal(r.procs["42"].ticks, 150);
    assert.equal(r.procs["42"].rssPages, 2000);
    assert.equal(r.procs["77"].name, "weird) name)");
    assert.equal(r.procs["77"].ticks, 2);
});

test("cpuPercent rechnet Last zwischen zwei Messungen", () => {
    const a = P.parse(SNAPSHOT_1);
    const b = P.parse(SNAPSHOT_2);
    assert.equal(P.cpuPercent(null, b), 0);
    assert.equal(P.cpuPercent(a, b), 60);
});

test("topProcesses sortiert nach CPU-Anteil seit letzter Messung", () => {
    const a = P.parse(SNAPSHOT_1);
    const b = P.parse(SNAPSHOT_2);
    const top = P.topProcesses(a, b, "cpu", 2, 4096);
    assert.equal(top.length, 2);
    assert.equal(top[0].pid, 42);
    assert.equal(top[0].cpu, 30);
    assert.equal(top[0].mem, 2000 * 4096);
    assert.equal(top[1].pid, 1);
    assert.equal(top[1].cpu, 1);
});

test("topProcesses sortiert nach RAM", () => {
    const b = P.parse(SNAPSHOT_2);
    const top = P.topProcesses(null, b, "mem", 10, 4096);
    assert.deepEqual(Array.from(top, p => p.pid), [42, 1, 77]);
    assert.ok(top.every(p => Number.isNaN(p.cpu)), "ohne Vormessung ist CPU unbekannt");
});

test("topProcesses sortiert nach PID und Name, umkehrbar", () => {
    const a = P.parse(SNAPSHOT_1);
    const b = P.parse(SNAPSHOT_2);
    const pids = (key, reverse) => Array.from(P.topProcesses(a, b, key, 10, 4096, reverse), p => p.pid);
    assert.deepEqual(pids("pid"), [1, 42, 77]);
    assert.deepEqual(pids("pid", true), [77, 42, 1]);
    // Name ohne Rücksicht auf Groß-/Kleinschreibung
    const names = Array.from(P.topProcesses(a, b, "name", 10, 4096), p => p.name.toLowerCase());
    assert.deepEqual(names, [...names].sort());
    assert.deepEqual(pids("cpu", true), [...pids("cpu")].reverse());
    assert.deepEqual(pids("mem", true), [...pids("mem")].reverse());
});

test("topProcesses wählt bei PID und Name die Prozesse mit der meisten CPU", () => {
    const a = P.parse(SNAPSHOT_1);
    const b = P.parse(SNAPSHOT_2);
    const byCpu = Array.from(P.topProcesses(a, b, "cpu", 2, 4096), p => p.pid).sort((x, y) => x - y);
    assert.deepEqual(Array.from(P.topProcesses(a, b, "pid", 2, 4096), p => p.pid), byCpu);
});

test("nextSort und sortArrow: zweiter Klick kehrt um, neue Spalte beginnt in ihrer Grundrichtung", () => {
    const plain = v => JSON.parse(JSON.stringify(v));
    assert.deepEqual(plain(P.nextSort("cpu", false, "cpu")), { sortBy: "cpu", reverse: true });
    assert.deepEqual(plain(P.nextSort("cpu", true, "cpu")), { sortBy: "cpu", reverse: false });
    assert.deepEqual(plain(P.nextSort("cpu", true, "pid")), { sortBy: "pid", reverse: false });
    assert.deepEqual(plain(P.nextSort("mem", false, "unsinn")), { sortBy: "mem", reverse: false });
    assert.equal(P.sortArrow("cpu", false), "▾");
    assert.equal(P.sortArrow("cpu", true), "▴");
    assert.equal(P.sortArrow("pid", false), "▴");
    assert.equal(P.sortArrow("name", true), "▾");
});

test("processTable: Liste als Text mit Tabs", () => {
    const text = P.processTable([
        { pid: 42, name: "Web Content", cpu: 30, mem: 2000 * 4096 },
        { pid: 77, name: "neu", cpu: NaN, mem: 512 }
    ]);
    assert.equal(text, "PID\tName\tCPU\tRAM\n42\tWeb Content\t30.0 %\t7.8 MiB\n77\tneu\t\t512 B\n");
    assert.equal(P.processTable([]), "PID\tName\tCPU\tRAM\n");
});

test("topProcesses ignoriert wiederverwendete PIDs", () => {
    const a = P.parse(SNAPSHOT_1);
    const b = P.parse(SNAPSHOT_2.replace("(Web Content)", "(other)"));
    const p42 = P.topProcesses(a, b, "mem", 10, 4096).find(p => p.pid === 42);
    assert.ok(Number.isNaN(p42.cpu));
});

test("topProcesses ohne Prozessdaten liefert leere Liste", () => {
    const r = P.parse("cpu  1 2 3 4 5 6 7 8\n");
    assert.deepEqual(Array.from(P.topProcesses(null, r, "cpu", 10, 4096)), []);
});

test("parse blendet Zombie-Prozesse aus", () => {
    const r = P.parse(SNAPSHOT_1 + "\n99 (yes) Z 1 99 99 0 -1 0 0 0 0 0 500 0 0 0 20 0 1 0 1 0 0 0");
    assert.equal(r.procs["99"], undefined);
    assert.equal(Object.keys(r.procs).length, 3);
});

test("formatBytes wechselt ab 1000 zur nächsten Einheit", () => {
    assert.equal(P.formatBytes(512), "512 B");
    assert.equal(P.formatBytes(999 * 1024), "999.0 KiB");
    assert.equal(P.formatBytes(1020 * 1024), "1.0 MiB");
    assert.equal(P.formatBytes(1.5 * 1024 * 1024 * 1024), "1.5 GiB");
    assert.equal(P.formatRate(2048), "2.0 KiB/s");
});

test("plasma5, plasma6 und cinnamon nutzen dieselbe parse.js", () => {
    const read = rel => fs.readFileSync(path.join(__dirname, "..", rel), "utf8");
    const p6 = read("plasma6/contents/code/parse.js");
    assert.equal(read("plasma5/contents/code/parse.js"), p6);
    assert.equal(read("cinnamon/lightmon@local/parse.js"), p6);
});

test("Cinnamon-Applet lädt parse.js trotz .pragma-Zeile", () => {
    // loadParse aus applet.js herauslösen und mit einem Datei-Leser ausführen, der das Repo liest
    const applet = fs.readFileSync(path.join(__dirname, "..", "cinnamon/lightmon@local/applet.js"), "utf8");
    const fn = /function loadParse\(dir\) \{[\s\S]*?\n\}/.exec(applet);
    assert.ok(fn, "loadParse nicht gefunden");
    const readText = file => fs.readFileSync(file, "utf8");
    const loadParse = new Function("readText", fn[0] + "\nreturn loadParse;")(readText);
    const C = loadParse(path.join(__dirname, "..", "cinnamon/lightmon@local"));
    assert.equal(typeof C.parse, "function");
    assert.equal(C.formatBytes(1020 * 1024), "1.0 MiB");
    const cur = C.parse(SNAPSHOT_2);
    assert.equal(C.topProcesses(C.parse(SNAPSHOT_1), cur, "cpu", 1, 4096)[0].name, "Web Content");
});

test("parse liest Energieprofil und Governor", () => {
    assert.equal(P.parse(SNAPSHOT_1).powerProfile, "");
    assert.equal(P.parse(SNAPSHOT_1).governor, "");
    const r = P.parse(SNAPSHOT_1 + "\ns \"power-saver\"");
    assert.equal(r.powerProfile, "power-saver");
    assert.equal(r.temp, 55);
    assert.equal(P.parse(SNAPSHOT_1 + "\nschedutil").governor, "schedutil");
});

test("parseProfiles liefert bekannte Profile in fester Reihenfolge", () => {
    const out = "net.hadess.PowerProfiles aa{sv} 3 2 \"Profile\" s \"performance\" \"Driver\" s \"balanced\""
        + " 2 \"Profile\" s \"power-saver\" 1 \"Profile\" s \"unknown\"";
    assert.deepEqual(Array.from(P.parseProfiles(out)), ["power-saver", "performance"]);
    assert.deepEqual(Array.from(P.parseProfiles("")), []);
});

test("Symbole sind in allen drei Versionen gleich und für jedes Profil vorhanden", () => {
    for (const name of P.knownProfiles(["power-saver", "balanced", "performance"])) {
        const read = dir => fs.readFileSync(path.join(__dirname, "..", dir, "icons", name + "-symbolic.svg"), "utf8");
        const svg = read("plasma6/contents");
        assert.equal(read("plasma5/contents"), svg);
        assert.equal(read("cinnamon/lightmon@local"), svg);
    }
});

test("parse liest die Entladeleistung aller Akkus", () => {
    const bat = (name, status, rest) => "\nDEVTYPE=power_supply\nPOWER_SUPPLY_NAME=" + name
        + "\nPOWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_STATUS=" + status + "\n" + rest;
    const watts = extra => P.parse(SNAPSHOT_1 + extra).watts;
    assert.ok(isNaN(watts("")));
    assert.ok(isNaN(watts(bat("BAT0", "Charging", "POWER_SUPPLY_POWER_NOW=9000000"))));
    assert.ok(isNaN(watts(bat("BAT0", "Discharging", "POWER_SUPPLY_POWER_NOW=0"))));
    assert.equal(watts(bat("BAT0", "Discharging", "POWER_SUPPLY_POWER_NOW=8400000")), 8.4);
    assert.equal(watts(bat("BAT0", "Discharging", "POWER_SUPPLY_CURRENT_NOW=-1000000\nPOWER_SUPPLY_VOLTAGE_NOW=12000000")), 12);
    assert.equal(watts(bat("BAT0", "Discharging", "POWER_SUPPLY_POWER_NOW=5000000")
        + bat("BAT1", "Discharging", "POWER_SUPPLY_POWER_NOW=3000000")), 8);
    const r = P.parse(SNAPSHOT_1 + bat("BAT0", "Discharging", "POWER_SUPPLY_POWER_NOW=8400000") + "\ns \"balanced\"");
    assert.equal(r.temp, 55);
    assert.equal(r.powerProfile, "balanced");
    assert.equal(r.netRx, 1000);
});

test("historyAdd verwirft alte und ungültige Werte", () => {
    let h = P.historyAdd([], 0, 10, 60);
    h = P.historyAdd(h, 30, 20, 60);
    h = P.historyAdd(h, 70, NaN, 60);
    assert.deepEqual(Array.from(h, p => p.value), [20]);
    h = P.historyAdd(h, 80, 30, 60);
    assert.deepEqual(Array.from(h, p => p.value), [20, 30]);
});

test("sparkline skaliert auf 0 bis 1 und wächst mit großen Werten", () => {
    const list = [{ time: 0, value: 0 }, { time: 30, value: 50 }, { time: 60, value: 100 }];
    const xy = (...args) => Array.from(P.sparkline(...args), p => [p.x, p.y]);
    assert.deepEqual(xy(list, 60, 60, 0, 100), [[0, 0], [0.5, 0.5], [1, 1]]);
    assert.deepEqual(xy(list, 60, 60, 0, 50), [[0, 0], [0.5, 0.5], [1, 1]]);
    assert.deepEqual(xy([{ time: 60, value: 20 }], 60, 60, 30, 100), [[1, 0]]);
});

// Kurzform einer Anordnung: "power:11" = im Panel und im Popup
const brief = items => Array.from(items, i => i.key + ":" + Number(i.panel) + Number(i.popup)).join(" ");
const STANDARD = "power:11 cpu:11 mem:11 temp:11 net:01 watts:10 fans:01 procs:01";

test("layoutItems: ohne gespeicherte Anordnung steht das Energieprofil vor CPU", () => {
    assert.equal(brief(P.layoutItems("")), STANDARD);
    assert.equal(brief(P.layoutItems([])), STANDARD);
    assert.equal(brief(P.layoutItems("kaputt{")), STANDARD);
});

test("layoutItems: übernimmt die Schalter aus älteren Versionen", () => {
    assert.equal(brief(P.layoutItems("", { temp: false, net: true, watts: false })),
        "power:11 cpu:11 mem:11 temp:01 net:11 watts:00 fans:01 procs:01");
});

test("layoutItems: ergänzt fehlende und verwirft unbekannte Einträge, Prozesse bleiben unten", () => {
    const stored = [{ key: "procs", panel: true, popup: false }, { key: "mem", panel: true, popup: false },
        { key: "xyz", panel: true, popup: true }, { key: "mem", panel: false, popup: true }, null];
    const expected = "mem:10 power:11 cpu:11 temp:11 net:01 watts:10 fans:01 procs:00";
    assert.equal(brief(P.layoutItems(stored)), expected);
    assert.equal(brief(P.layoutItems(JSON.stringify(stored))), expected);
});

test("itemKeys liefert die sichtbaren Werte in Reihenfolge", () => {
    const items = P.moveItem(P.layoutItems(""), 0, 1);
    assert.deepEqual(Array.from(P.itemKeys(items, "panel")), ["cpu", "power", "mem", "temp", "watts"]);
    assert.deepEqual(Array.from(P.itemKeys(items, "popup")), ["cpu", "power", "mem", "temp", "net", "fans", "procs"]);
});

test("moveItem und setItem ändern nur die Kopie und halten die Grenzen ein", () => {
    const items = P.layoutItems("");
    assert.equal(brief(P.moveItem(items, 0, -1)), STANDARD);
    // die Prozessliste bleibt unten
    assert.equal(brief(P.moveItem(items, 6, 1)), STANDARD);
    assert.equal(brief(P.moveItem(items, 7, -1)), STANDARD);
    assert.equal(brief(P.setItem(items, 4, "panel", true)), STANDARD.replace("net:01", "net:11"));
    assert.equal(brief(items), STANDARD);
});

test("presetName erkennt jede Vorlage wieder", () => {
    for (const p of P.presets) {
        assert.equal(P.presetName(P.layoutItems(JSON.stringify(p.items)), p.bars, p.compact), p.name);
    }
    assert.equal(P.presetName(P.moveItem(P.layoutItems(""), 0, 1), true, false), "");
});

test("Vorlagen im Cinnamon-Schema stimmen mit parse.js überein", () => {
    const schema = JSON.parse(fs.readFileSync(path.join(__dirname, "../cinnamon/lightmon@local/settings-schema.json"), "utf8"));
    assert.deepEqual(schema.layoutEditor.presets, JSON.parse(JSON.stringify(P.presets)));
});

test("parse liest die einzelnen Kerne, corePeak findet den stärksten", () => {
    const a = P.parse("cpu  100 0 0 300 0 0 0 0\ncpu0 50 0 0 150 0 0 0 0\ncpu1 50 0 0 150 0 0 0 0");
    const b = P.parse("cpu  300 0 0 500 0 0 0 0\ncpu0 245 0 0 155 0 0 0 0\ncpu1 55 0 0 345 0 0 0 0");
    assert.equal(a.cpuTotal, 400);
    assert.equal(a.cores.length, 2);
    assert.equal(P.cpuPercent(a, b), 50);
    assert.equal(P.corePeak(a, b), 97.5);
    assert.equal(P.corePeak(null, b), 0);
});

test("autoLevel stuft nach Gesamtlast und stärkstem Kern ein", () => {
    assert.equal(P.autoLevel(3, 30), 0);
    assert.equal(P.autoLevel(12, 30), 1);
    assert.equal(P.autoLevel(3, 70), 1);
    assert.equal(P.autoLevel(45, 50), 2);
    assert.equal(P.autoLevel(5, 95), 2);
});

const ALL = ["power-saver", "balanced", "performance"];

// Spielt einen Lastverlauf in 2-s-Schritten durch: loads = [[total, peak], …]; liefert Profil und Grund je Schritt
function simulate(start, loads, available) {
    let state = P.autoInit(start);
    return loads.map((l, i) => {
        const r = P.autoStep(state, { time: (i + 1) * 2000, dt: 2000, total: l[0], peak: l[1] }, available || ALL);
        state = r.state;
        return [r.profile, r.reason.code, r.reason.value];
    });
}

const rep = (n, l) => Array.from({ length: n }, () => l);

test("Automatik: im Leerlauf sofort Energiesparen", () => {
    const out = simulate("performance", [[2, 20]]);
    assert.deepEqual(out[0], ["power-saver", "idle", 2]);
});

test("Automatik: kurze Spitzen schalten nicht hoch", () => {
    const out = simulate("power-saver", [[2, 20], [50, 100], [2, 20], [2, 20]]);
    assert.deepEqual(out.map(o => o[0]), rep(4, "power-saver"));
});

test("Automatik: hoch nach 6 s hoher Last, runter mit Nachlauf", () => {
    const out = simulate("power-saver", rep(3, [60, 100]).concat(rep(40, [2, 20])));
    // zweite Messung = 4 s Last: Ausgewogen; dritte = 6 s: Leistung
    assert.deepEqual(out.slice(0, 3).map(o => o[0]), ["power-saver", "balanced", "performance"]);
    assert.deepEqual(out[2], ["performance", "load", 60]);
    // Nachlauf: 30 s nach der letzten hohen Messung (t = 6 s) zurück auf Ausgewogen
    assert.deepEqual(out[3], ["performance", "hold", 28]);
    assert.deepEqual(out[16], ["performance", "hold", 2]);
    assert.equal(out[17][0], "balanced");
    assert.equal(out[17][1], "hold");
    // 60 s nach der letzten Last (t = 6 s) Energiesparen
    assert.equal(out[31][0], "balanced");
    assert.deepEqual(out[32], ["power-saver", "idle", 2]);
});

test("Automatik: ein voll ausgelasteter Kern reicht für Leistung", () => {
    const out = simulate("balanced", rep(3, [5, 99]));
    assert.deepEqual(out[2], ["performance", "core", 99]);
});

test("Automatik: mittlere Last hält Ausgewogen, neue hohe Last verlängert den Nachlauf", () => {
    const out = simulate("performance", rep(3, [60, 100]).concat(rep(20, [15, 40]), rep(3, [60, 100]), rep(5, [15, 40])));
    assert.equal(out[18][0], "balanced");
    assert.equal(out[18][1], "load");
    assert.deepEqual(out.slice(23, 26).map(o => o[0]), ["balanced", "balanced", "performance"]);
    assert.deepEqual(out[26], ["performance", "hold", 28]);
});

test("Automatik: ohne Profil Leistung bleibt es bei Ausgewogen", () => {
    const out = simulate("power-saver", rep(4, [80, 100]), ["power-saver", "balanced"]);
    assert.deepEqual(out[3], ["balanced", "load", 80]);
});

test("nextProfileChoice: Automatik steht vorn in der Reihe", () => {
    assert.equal(P.nextProfileChoice("auto", ALL), "power-saver");
    assert.equal(P.nextProfileChoice("balanced", ALL), "performance");
    assert.equal(P.nextProfileChoice("performance", ALL), "auto");
    assert.equal(P.nextProfileChoice("", ALL), "auto");
});

test("Einstellung Prozessliste oben/unten ist in allen Fassungen gleich", () => {
    const root = path.join(__dirname, "..");
    for (const v of ["plasma5", "plasma6"]) {
        const xml = fs.readFileSync(path.join(root, v, "contents/config/main.xml"), "utf8");
        assert.match(xml, /<entry name="procsPosition" type="String">\s*<default>top<\/default>/, v);
        const qml = fs.readFileSync(path.join(root, v, "contents/ui/configGeneral.qml"), "utf8");
        assert.match(qml, /property string cfg_procsPosition/, v);
    }
    const schema = JSON.parse(fs.readFileSync(path.join(root, "cinnamon/lightmon@local/settings-schema.json"), "utf8"));
    assert.equal(schema.procsPosition.default, "top");
    assert.deepEqual(Object.values(schema.procsPosition.options).sort(), ["bottom", "top"]);
});
