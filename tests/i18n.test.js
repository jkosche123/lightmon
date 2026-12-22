// Tests für die Sprachbundles in po/ – ausführen mit: node --test
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");

const ROOT = path.join(__dirname, "..");
const read = rel => fs.readFileSync(path.join(ROOT, rel), "utf8");
const json = rel => JSON.parse(read(rel));
const LANGS = fs.readdirSync(path.join(ROOT, "po")).filter(f => f.endsWith(".po")).map(f => f.slice(0, -3));

function parsePo(rel) {
    const map = new Map();
    for (const m of read(rel).matchAll(/^msgid (".*")\nmsgstr (".*")$/gm)) {
        const id = JSON.parse(m[1]);
        if (id === "") continue;
        assert.ok(!map.has(id), rel + ": doppelt: " + id);
        map.set(id, JSON.parse(m[2]));
    }
    return map;
}

// Alle Texte, die der Code zur Übersetzung anfordert
function usedMessages() {
    const ids = new Set();
    for (const v of ["plasma5", "plasma6"]) {
        for (const f of ["ui/main.qml", "ui/FullView.qml", "ui/LayoutEditor.qml", "ui/configGeneral.qml", "config/config.qml"]) {
            for (const m of read(v + "/contents/" + f).matchAll(/\bi18n\(("(?:[^"\\]|\\.)*")/g)) ids.add(JSON.parse(m[1]));
        }
    }
    const applet = "cinnamon/lightmon@local/";
    for (const m of read(applet + "applet.js").matchAll(/\b_\(("(?:[^"\\]|\\.)*")/g)) ids.add(JSON.parse(m[1]));
    for (const m of read(applet + "layout_editor.py").matchAll(/\b_\(("(?:[^"\\]|\\.)*")/g)) ids.add(JSON.parse(m[1]));
    for (const s of Object.values(json(applet + "settings-schema.json"))) {
        if (s.description) ids.add(s.description);
        if (s.units) ids.add(s.units);
        // Auswahllisten: Cinnamon übersetzt die angezeigten Namen der Optionen
        for (const label of Object.keys(s.options || {})) ids.add(label);
    }
    ids.add(json(applet + "metadata.json").description);
    return [...ids].sort();
}

test("Vorlage enthält genau die im Code benutzten Texte", () => {
    assert.deepEqual([...parsePo("po/lightmon.pot").keys()].sort(), usedMessages());
});

for (const lang of LANGS) {
    test("Sprachbundle " + lang + " ist vollständig und hat dieselben Platzhalter", () => {
        const po = parsePo("po/" + lang + ".po");
        assert.deepEqual([...po.keys()].sort(), usedMessages());
        const placeholders = s => (s.match(/%\d/g) || []).sort();
        for (const [id, str] of po) {
            assert.notEqual(str, "", "nicht übersetzt: " + id);
            assert.deepEqual(placeholders(str), placeholders(id), id);
        }
    });
}

test("Beschreibungen in den Plasma-Metadaten stimmen mit den Sprachbundles überein", () => {
    for (const v of ["plasma5", "plasma6"]) {
        const plugin = json(v + "/metadata.json").KPlugin;
        for (const lang of LANGS) {
            assert.equal(plugin["Description[" + lang + "]"], parsePo("po/" + lang + ".po").get(plugin.Description));
        }
    }
});

test("build-locale.py erzeugt lesbare .mo-Dateien", () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "lightmon-"));
    try {
        execFileSync("python3", [path.join(ROOT, "tools/build-locale.py"), dir, "test"]);
        const script = "import gettext,json,sys\n"
            + "t=gettext.translation('test',sys.argv[1],[sys.argv[2]])\n"
            + "print(json.dumps([t.gettext(s) for s in json.load(sys.stdin)]))";
        for (const lang of LANGS) {
            const po = parsePo("po/" + lang + ".po");
            const out = execFileSync("python3", ["-c", script, dir, lang], { input: JSON.stringify([...po.keys()]) });
            assert.deepEqual(JSON.parse(out), [...po.values()]);
        }
    } finally {
        fs.rmSync(dir, { recursive: true });
    }
});

test("Cinnamon-Übersetzung setzt Platzhalter ein", () => {
    const fn = /function _\(msgid[\s\S]*?\n\}/.exec(read("cinnamon/lightmon@local/applet.js"));
    const translate = new Function("Gettext", "UUID", fn[0] + "\nreturn _;")({ dgettext: (d, s) => s }, "x");
    assert.equal(translate("End “%1” (PID %2)?", "a %2 $& b", 1234), "End “a %2 $& b” (PID 1234)?");
});
