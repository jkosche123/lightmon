// Tests für den Lüfterbereich (parse.js und tools/fans-setup.sh) – ausführen mit: node --test
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const vm = require("node:vm");
const { execFileSync, spawnSync } = require("node:child_process");

const ROOT = path.join(__dirname, "..");
const src = fs.readFileSync(path.join(ROOT, "plasma6/contents/code/parse.js"), "utf8").replace(/^\.pragma library\s*/, "");
const P = {};
vm.runInNewContext(src, P);
const plain = v => JSON.parse(JSON.stringify(v));
const HW = "/sys/class/hwmon/hwmon4";

test("parseFanProbe nimmt nur gültige Pfade", () => {
    const r = P.parseFanProbe("fanhwmon:" + HW + "\ngpubusy:/sys/class/drm/card1/device/gpu_busy_percent\nfantoken\n");
    assert.deepEqual(plain(r), { hwmon: HW, gpuBusy: "/sys/class/drm/card1/device/gpu_busy_percent", token: true });
    const bad = P.parseFanProbe("fanhwmon:/sys/x; rm -rf ~\ngpubusy:/tmp/x\n");
    assert.deepEqual(plain(bad), { hwmon: "", gpuBusy: "", token: false });
});

test("fanReadCommand liefert auf diesem Rechner lesbare Zeilen", { skip: !fs.existsSync("/sys/class/hwmon") }, () => {
    const out = execFileSync("sh", ["-c", "true" + P.fanReadCommand({ hwmon: "/nicht/da", gpuBusy: "" })], { encoding: "utf8" });
    // fehlende Lüfterdateien: kein Fehler; übrig bleiben höchstens ROCm-Prozesse und der GPU-Modus
    for (const line of out.split("\n").filter(Boolean)) {
        assert.match(line, /^\/(proc\/\d+\/comm|run\/gpu-modus\/auto-modus):/);
    }
    assert.deepEqual(P.parseFans(out).kfd.length, out.split("\n").filter(l => l.startsWith("/proc/")).length);
});

test("fanReadCommand ist leer ohne Super-I/O und liest sonst die Kanäle 2–4", () => {
    assert.equal(P.fanReadCommand({ hwmon: "" }), "");
    const cmd = P.fanReadCommand({ hwmon: HW, gpuBusy: "" });
    for (const f of ["fan2_input", "pwm2", "fan3_input", "pwm3", "fan4_input", "pwm4"]) assert.ok(cmd.includes(HW + "/" + f), f);
    // die Pumpe an fan1 bleibt unberührt
    assert.ok(!cmd.includes("pwm1") && !cmd.includes("fan1_input"));
    assert.ok(cmd.trim().endsWith("true"));
    // ein einziges externes Programm pro Takt (grep), der Rest sind Shell-Befehle
    assert.equal(cmd.match(/\bgrep\b/g).length, 1);
    assert.ok(!/\b(sed|cat|awk|tr)\b/.test(cmd));
});

test("parseFans: Drehzahl, Tastgrad, GPU-Last, ROCm-Prozesse", () => {
    const f = P.parseFans([
        HW + "/fan2_input:1666", HW + "/pwm2:186", HW + "/fan3_input:770", HW + "/pwm3:171",
        HW + "/fan4_input:774", HW + "/pwm4:171", "/sys/class/drm/card1/device/gpu_busy_percent:97",
        "/proc/1234/comm:ollama", "/run/gpu-modus/auto-modus:ki", "cpu  1 2 3"
    ].join("\n"));
    assert.equal(f.cpuRpm, 1666);
    assert.equal(Math.round(f.cpuDuty), 73);
    assert.deepEqual(plain(f.caseRpm), [770, 774]);
    assert.equal(Math.round(P.average(f.caseDuty)), 67);
    assert.equal(f.gpuBusy, 97);
    assert.deepEqual(plain(f.kfd), ["ollama"]);
    assert.equal(f.gpuAuto, "ki");
    const empty = P.parseFans("");
    assert.ok(isNaN(empty.cpuRpm) && isNaN(P.average(empty.caseRpm)) && isNaN(empty.gpuBusy));
});

test("Messzeilen der Lüfter stören parse() nicht", () => {
    const r = P.parse(HW + "/fan2_input:1666\n/proc/1234/comm:ollama\n/run/gpu-modus/auto-modus:ki");
    assert.equal(r.governor, "");
    assert.ok(isNaN(r.temp));
});

test("coolerControlCommand: Token nur über stdin, nie als Argument", () => {
    const cmd = P.coolerControlCommand("POST", "/modes-active/abc");
    assert.ok(cmd.includes("-H @-"));
    assert.ok(cmd.includes(P.coolerControlUrl + "/modes-active/abc"));
    assert.ok(!/Bearer cc_/.test(cmd));
});

test("parseCoolerControl erkennt die Fehlerfälle", () => {
    const code = out => P.parseCoolerControl(out).error;
    assert.equal(code("notoken\n"), "token");
    assert.equal(code("\n000"), "unreachable");
    assert.equal(code(""), "unreachable");
    assert.equal(code("{}\n401"), "rejected");
    assert.equal(code("{}\n403"), "readonly");
    assert.equal(code("{}\n500"), "http");
    const ok = P.parseCoolerControl('{"a":1}\n200\n');
    assert.deepEqual(plain(ok), { status: 200, body: '{"a":1}', error: "" });
});

test("fanModeUids und activeFanMode", () => {
    const modes = JSON.stringify({ modes: [
        { uid: "u-quiet", name: "LightMon: Quiet" }, { uid: "u-other", name: "Gaming" },
        { uid: "u-normal", name: "LightMon: Normal" }, { uid: "u-cool", name: "LightMon: Cool" }
    ] });
    const uids = P.fanModeUids(modes);
    assert.deepEqual(plain(uids), { quiet: "u-quiet", normal: "u-normal", cool: "u-cool" });
    assert.equal(P.activeFanMode('{"current_mode_uid":"u-cool","previous_mode_uid":null}', uids), "cool");
    assert.equal(P.activeFanMode('{"current_mode_uid":"u-other"}', uids), "");
    assert.equal(P.activeFanMode("kein json", uids), "");
    assert.deepEqual(plain(P.fanModeUids("kaputt")), {});
    assert.deepEqual(Object.keys(P.fanModeUids(JSON.stringify({ modes: [{ uid: "x", name: "LightMon: Cool" }] }))), ["cool"]);
});

// Lässt die Automatik über eine Folge von Messungen laufen (alle 2 s) und liefert die Modi
function runAuto(samples) {
    let state = P.fanAutoInit();
    let time = 0;
    return samples.map(s => {
        time += 2000;
        const r = P.fanAutoStep(state, Object.assign({ time: time, dt: 2000, temp: 50, gpuBusy: 0, kfd: [], gpuAuto: "" }, s));
        state = r.state;
        return r;
    });
}
const repeat = (n, s) => Array.from({ length: n }, () => s);

test("Automatik: rechnende GPU mit ROCm-Prozess schaltet nach 4 s auf Kühl", () => {
    const r = runAuto(repeat(3, { gpuBusy: 98, kfd: ["ollama"] }));
    assert.deepEqual(r.map(x => x.mode), ["normal", "cool", "cool"]);
    assert.deepEqual(plain(r[1].reason), { code: "gpu", value: 98, name: "ollama" });
});

test("Automatik: Last ohne ROCm-Prozess oder ROCm ohne Last reicht nicht", () => {
    assert.ok(runAuto(repeat(10, { gpuBusy: 100 })).every(x => x.mode === "normal"));
    assert.ok(runAuto(repeat(10, { gpuBusy: 5, kfd: ["ollama"] })).every(x => x.mode === "normal"));
});

test("Automatik: KI-Modus von GPU-Modus schaltet sofort", () => {
    assert.equal(runAuto([{ gpuAuto: "ki" }])[0].mode, "cool");
});

test("Automatik: CPU über 75 °C erst nach einer Minute, kurz warm nicht", () => {
    const hot = runAuto(repeat(31, { temp: 80 }));
    assert.equal(hot[28].mode, "normal");
    assert.equal(hot[28].reason.code, "warm");
    assert.equal(hot[29].mode, "cool");
    assert.deepEqual(plain(hot[29].reason), { code: "cpu", value: 80, name: "" });
    const blip = runAuto(repeat(20, { temp: 80 }).concat([{ temp: 60 }], repeat(20, { temp: 80 })));
    assert.ok(blip.every(x => x.mode === "normal"));
});

test("Automatik: Nachlauf von zwei Minuten, dann zurück auf Normal; Leise nie", () => {
    const r = runAuto(repeat(3, { gpuBusy: 98, kfd: ["ollama"] }).concat(repeat(61, {})));
    const after = r.slice(3);
    assert.ok(after.slice(0, 59).every(x => x.mode === "cool" && x.reason.code === "hold"));
    assert.equal(after[0].reason.value, 118);
    assert.equal(after[60].mode, "normal");
    assert.equal(after[60].reason.code, "idle");
    assert.ok(r.every(x => x.mode !== "quiet"));
});

const SETUP = path.join(ROOT, "tools/fans-setup.sh");

test("fans-setup.sh: Syntax, kein Token im Aufruf von curl", () => {
    execFileSync("bash", ["-n", SETUP]);
    const text = fs.readFileSync(SETUP, "utf8");
    // der Header kommt über eine Prozess-Substitution mit dem eingebauten printf, nicht als Argument von curl
    for (const line of text.split("\n").filter(l => /\bcurl\b/.test(l) && !/^\s*#/.test(l))) {
        assert.ok(!/Bearer/.test(line.replace(/-H @<\(printf '[^']*' "\$t"\)/, "")), line);
    }
    // fan1 ist die Pumpe und wird nie umgestellt
    assert.ok(!/fan1\b/.test(text.split("\n").filter(l => !/^\s*#/.test(l)).join("\n")));
});

test("fans-setup.sh token: legt den Token nur für den Benutzer lesbar ab", () => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), "lightmon-fans-"));
    try {
        // curl ersetzt, damit der Test nicht das echte CoolerControl fragt
        const bin = path.join(home, "bin");
        fs.mkdirSync(bin);
        fs.writeFileSync(path.join(bin, "curl"), "#!/bin/sh\nexit 7\n", { mode: 0o755 });
        const r = spawnSync("bash", [SETUP, "token"], {
            input: "cc_test-1234\n", encoding: "utf8",
            env: Object.assign({}, process.env, { HOME: home, XDG_CONFIG_HOME: path.join(home, ".config"),
                PATH: bin + ":" + process.env.PATH })
        });
        assert.equal(r.status, 0, r.stderr);
        const file = path.join(home, ".config/lightmon/coolercontrol-token");
        assert.equal(fs.readFileSync(file, "utf8").trim(), "cc_test-1234");
        assert.equal(fs.statSync(file).mode & 0o777, 0o600);
        assert.ok(!(r.stdout + r.stderr).includes("cc_test-1234"), "Token darf nicht ausgegeben werden");
    } finally {
        fs.rmSync(home, { recursive: true, force: true });
    }
});
