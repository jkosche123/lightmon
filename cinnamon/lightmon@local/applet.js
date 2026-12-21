// LightMon für Cinnamon: liest /proc und /sys direkt im Cinnamon-Prozess, ohne Hilfsprozesse
const Applet = imports.ui.applet;
const Main = imports.ui.main;
const PopupMenu = imports.ui.popupMenu;
const Settings = imports.ui.settings;
const Tooltips = imports.ui.tooltips;
const Util = imports.misc.util;
const Gettext = imports.gettext;
const GLib = imports.gi.GLib;
const Gio = imports.gi.Gio;
const St = imports.gi.St;
const Clutter = imports.gi.Clutter;
const Pango = imports.gi.Pango;

const UUID = "lightmon@local";
const TOP_COUNT = 10;
const QUICK_SAMPLE_MS = 700;
// Die Prozessliste ist teuer und wird seltener gelesen als der Messtakt
const PROC_INTERVAL_S = 4;
const MESSAGE_MS = 5000;
const CLICK_MARGIN = 4;
const GOVERNOR_FILE = "/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor";
// power-profiles-daemon: neuer und alter D-Bus-Name
const POWER_SERVICES = ["org.freedesktop.UPower.PowerProfiles", "net.hadess.PowerProfiles"];

// Übersetzt einen Text und setzt %1, %2 … ein; dieselben Platzhalter wie i18n() unter Plasma
function _(msgid, ...args) {
    return Gettext.dgettext(UUID, msgid).replace(/%(\d)/g, (m, n) => n <= args.length ? String(args[n - 1]) : m);
}

// Die Sprachdateien liegen neben dem Ordner cinnamon/: /usr/share/locale bzw. ~/.local/share/locale
function bindTranslations(appletDir) {
    const dataDir = GLib.build_filenamev([appletDir, "..", "..", ".."]);
    Gettext.bindtextdomain(UUID, GLib.canonicalize_filename(dataDir, null) + "/locale");
}

function bytesToString(bytes) {
    if (typeof TextDecoder !== "undefined") {
        return new TextDecoder("utf-8").decode(bytes);
    }
    return imports.byteArray.toString(bytes);
}

function readText(path) {
    try {
        const [ok, bytes] = GLib.file_get_contents(path);
        return ok ? bytesToString(bytes) : "";
    } catch (e) {
        // Datei fehlt oder ist nicht lesbar, z. B. ein Prozess, der gerade beendet wurde
        return "";
    }
}

function listDir(path) {
    const names = [];
    let dir;
    try {
        dir = GLib.Dir.open(path, 0);
    } catch (e) {
        return names;
    }
    let name;
    while ((name = dir.read_name()) !== null) {
        names.push(name);
    }
    dir.close();
    return names;
}

// parse.js ist dieselbe Datei wie in den Plasma-Paketen; die QML-Zeile ".pragma library" wird entfernt
function loadParse(dir) {
    const src = readText(dir + "/parse.js").replace(/^\.pragma library\s*/, "");
    return new Function(src
        + "\nreturn { parse: parse, cpuPercent: cpuPercent, topProcesses: topProcesses, knownProfiles: knownProfiles,"
        + " corePeak: corePeak, autoInit: autoInit, autoStep: autoStep, nextProfileChoice: nextProfileChoice,"
        + " historyAdd: historyAdd, sparkline: sparkline, layoutItems: layoutItems, itemKeys: itemKeys,"
        + " formatBytes: formatBytes, formatRate: formatRate };")();
}

// Gleiche Suche wie in der Plasma-Version: erst hwmon (Intel/AMD), sonst die x86_pkg_temp-Zone
function findTempFile() {
    const hwmonDir = "/sys/class/hwmon";
    for (const h of listDir(hwmonDir).sort()) {
        const name = readText(hwmonDir + "/" + h + "/name").trim();
        if (name === "coretemp" || name === "k10temp" || name === "zenpower") {
            return hwmonDir + "/" + h + "/temp1_input";
        }
    }
    const thermalDir = "/sys/class/thermal";
    for (const z of listDir(thermalDir).sort()) {
        if (z.indexOf("thermal_zone") !== 0) continue;
        if (readText(thermalDir + "/" + z + "/type").trim() === "x86_pkg_temp") {
            return thermalDir + "/" + z + "/temp";
        }
    }
    return "";
}

// Akkus des Rechners; scope=Device sind z. B. Mäuse und Kopfhörer
function findBatteryFiles() {
    const dir = "/sys/class/power_supply";
    return listDir(dir).sort()
        .filter(b => readText(dir + "/" + b + "/type").trim() === "Battery" && readText(dir + "/" + b + "/scope").trim() !== "Device")
        .map(b => dir + "/" + b + "/uevent");
}

function readPageSize() {
    try {
        const [ok, out] = GLib.spawn_command_line_sync("getconf PAGESIZE");
        const size = ok ? parseInt(bytesToString(out), 10) : NaN;
        return size > 0 ? size : 4096;
    } catch (e) {
        return 4096;
    }
}

function levelClass(pct) {
    if (pct >= 90) return "lightmon-crit";
    if (pct >= 70) return "lightmon-warn";
    return "lightmon-ok";
}

function tempTextClass(t) {
    if (t >= 90) return "lightmon-text-crit";
    if (t >= 75) return "lightmon-text-warn";
    return "";
}

function ellipsize(label) {
    label.clutter_text.ellipsize = Pango.EllipsizeMode.END;
    return label;
}

function equalWidths(box) {
    if (box.layout_manager) box.layout_manager.homogeneous = true;
}

// Setzt einen Text und reserviert Platz für den längsten Wert, damit das Panel nicht bei jeder Messung die Breite ändert
function setStableText(label, text, widest) {
    if (label._widest !== widest && label.get_stage()) {
        label._widest = widest;
        label.min_width_set = false;
        if (widest) {
            label.set_text(widest);
            label.min_width = label.get_preferred_width(-1)[1];
        }
    }
    label.set_text(text);
}

// Ein Wert im Panel: optional ein senkrechter Balken, dazu der Text
class PanelMetric {
    constructor() {
        this.actor = new St.BoxLayout({ style_class: "lightmon-metric", y_align: Clutter.ActorAlign.CENTER });
        this.track = new St.Widget({
            style_class: "lightmon-bar-track",
            layout_manager: new Clutter.BinLayout(),
            y_align: Clutter.ActorAlign.CENTER
        });
        this.fill = new St.Widget({ style_class: "lightmon-ok", x_expand: true, y_align: Clutter.ActorAlign.END });
        this.track.add_child(this.fill);
        this.label = new St.Label({ y_align: Clutter.ActorAlign.CENTER });
        this.actor.add_child(this.track);
        this.actor.add_child(this.label);
    }

    setText(text, widest, visible) {
        setStableText(this.label, text, widest);
        this.label.visible = visible;
    }

    setBar(pct, height, visible) {
        this.track.visible = visible;
        this.track.set_height(height);
        this.fill.set_height(Math.max(1, Math.round(height * Math.max(0, Math.min(100, pct)) / 100)));
        this.fill.style_class = levelClass(pct);
    }
}

class LightMonApplet extends Applet.Applet {
    constructor(metadata, orientation, panelHeight, instanceId) {
        super(orientation, panelHeight, instanceId);
        this.appletDir = metadata.path;
        bindTranslations(this.appletDir);
        this.P = loadParse(metadata.path);

        this.interval = 2;
        this.showBars = true;
        this.compact = false;
        this.storedItems = [];
        this.settings = new Settings.AppletSettings(this, metadata.uuid, instanceId);
        this.settings.bind("interval", "interval", () => this._restartTimer());
        this.settings.bind("showBars", "showBars", () => this._updatePanel());
        this.settings.bind("compact", "compact", () => this._updatePanel());
        this.settings.bind("items", "storedItems", () => this._onItemsChanged());
        // Automatik: wählt das Profil je nach CPU-Last (Logik in parse.js, autoStep)
        this.autoProfile = false;
        this.autoState = null;
        this.autoReason = null;
        // Profil, das unter der Automatik zuletzt sicher galt; weicht das echte davon ab, hat es jemand anders gewählt
        this.autoApplied = "";
        // Ziel eines laufenden Wechsels der Automatik; solange gesetzt, schickt sie keinen weiteren
        this.autoPending = "";
        this.autoRetryAt = 0;
        this.settings.bind("autoProfile", "autoProfile", () => this._onAutoChanged());
        this._loadItems();

        this.tempFile = findTempFile();
        this.batteryFiles = findBatteryFiles();
        this.history = { cpu: [], mem: [], temp: [], net: [], watts: [] };
        this.pageSize = readPageSize();
        this.prev = null;
        this.prevTime = 0;
        this.procTime = 0;
        this.procPrev = null;
        this.procBase = null;
        this.cur = null;
        this.values = { cpu: 0, mem: 0, memUsedKb: 0, memTotalKb: 0, swapUsedKb: 0, swapTotalKb: 0,
            temp: NaN, load: null, rxRate: 0, txRate: 0, powerProfile: "", governor: "", watts: NaN };
        this.sortBy = "cpu";
        this.topProcs = [];
        this.cmdlines = {};
        this.selected = null;
        this.confirming = false;
        this.timerId = 0;
        this.quickId = 0;
        this.messageId = 0;

        this._buildPanel(orientation);
        this._buildMenu(orientation);
        this.powerProxy = null;
        // erst nach der Suche nach dem power-profiles-daemon steht fest, ob Symbol oder Governor-Text
        this.powerChecked = false;
        this.powerItems = [];
        this.powerProfiles = [];
        this._applyItems();
        this._connectPower(0);

        this.sample();
        this._restartTimer();
    }

    // ---------- Panel ----------

    _buildPanel(orientation) {
        this.panelBox = new St.BoxLayout({ style_class: "lightmon-panel", y_align: Clutter.ActorAlign.CENTER });
        this.cpuMetric = new PanelMetric();
        this.memMetric = new PanelMetric();
        this.tempLabel = new St.Label({ y_align: Clutter.ActorAlign.CENTER });
        this.netLabel = new St.Label({ y_align: Clutter.ActorAlign.CENTER });
        // Aktives Energieprofil, ohne power-profiles-daemon der Name des CPU-Governors
        this.powerIcon = new St.Icon({ style_class: "lightmon-power-icon", icon_type: St.IconType.SYMBOLIC,
            gicon: Gio.icon_new_for_string(this.appletDir + "/icons/balanced-symbolic.svg"),
            y_align: Clutter.ActorAlign.CENTER, visible: false, opacity: 0 });
        this.powerLabel = new St.Label({ y_align: Clutter.ActorAlign.CENTER, visible: false });
        // kleines "A" neben dem Symbol: die Automatik hat dieses Profil gewählt
        this.autoBadge = new St.Label({ text: "A", style_class: "lightmon-auto-badge", y_align: Clutter.ActorAlign.END, visible: false });
        this.wattsLabel = new St.Label({ y_align: Clutter.ActorAlign.CENTER, visible: false });
        this.panelParts = {
            power: [this.powerIcon, this.autoBadge, this.powerLabel], cpu: [this.cpuMetric.actor], mem: [this.memMetric.actor],
            temp: [this.tempLabel], net: [this.netLabel], watts: [this.wattsLabel]
        };
        for (const key in this.panelParts) {
            for (const actor of this.panelParts[key]) this.panelBox.add_child(actor);
        }
        this.actor.add_child(this.panelBox);
        this.actor.connect("notify::hover", () => this._updateTooltip());
        this._applyOrientation(orientation);
    }

    _applyOrientation(orientation) {
        this.vertical = orientation === St.Side.LEFT || orientation === St.Side.RIGHT;
        this.panelBox.vertical = this.vertical;
    }

    on_panel_height_changed() {
        this._updatePanel();
    }

    on_orientation_changed(orientation) {
        this._applyOrientation(orientation);
        this._updatePanel();
    }

    _updatePanel() {
        const v = this.values;
        const barHeight = Math.max(8, Math.round((this._panelHeight || 24) * 0.45));
        const prefix = this.vertical ? "" : ["CPU ", "RAM "];
        this.cpuMetric.setText((prefix ? prefix[0] : "") + v.cpu.toFixed(0) + "%", (prefix ? prefix[0] : "") + "100%", !this.compact);
        this.memMetric.setText((prefix ? prefix[1] : "") + v.mem.toFixed(0) + "%", (prefix ? prefix[1] : "") + "100%", !this.compact);
        const showBars = this.compact || (this.showBars && !this.vertical);
        this.cpuMetric.setBar(v.cpu, barHeight, showBars);
        this.memMetric.setBar(v.mem, barHeight, showBars);

        this.cpuMetric.actor.visible = !!this.inPanel.cpu;
        this.memMetric.actor.visible = !!this.inPanel.mem;

        // nur ausblenden, wenn es gar keinen Sensor gibt; bis zur ersten Messung ein Platzhalter
        this.tempLabel.visible = !!this.inPanel.temp && this.tempFile !== "";
        if (this.tempLabel.visible) {
            setStableText(this.tempLabel, isNaN(v.temp) ? "–°" : v.temp.toFixed(0) + "°", "100°");
            this.tempLabel.style_class = tempTextClass(v.temp);
        }
        this.netLabel.visible = !!this.inPanel.net;
        if (this.inPanel.net) {
            const sep = this.vertical ? "\n" : " ";
            setStableText(this.netLabel, "↓" + this.P.formatRate(v.rxRate) + sep + "↑" + this.P.formatRate(v.txRate),
                this.vertical ? "" : "↓999.9 MiB/s ↑999.9 MiB/s");
        }
        // ohne power-profiles-daemon der Governor als Text, mit fester Breite
        this.powerLabel.visible = !!this.inPanel.power && this._powerTextMode();
        if (this.powerLabel.visible) setStableText(this.powerLabel, v.governor || "–", "conservative");
        this.wattsLabel.visible = !!this.inPanel.watts && !isNaN(v.watts);
        setStableText(this.wattsLabel, v.watts.toFixed(1) + " W", "99.9 W");
        this._updateTooltip();
    }

    // nur berechnen, solange die Maus über dem Applet ist
    _updateTooltip() {
        if (this.actor.hover) this.set_applet_tooltip(this._tooltipText());
    }

    _tooltipText() {
        const v = this.values;
        const P = this.P;
        const rows = [_("System usage"), "", "CPU: " + v.cpu.toFixed(0) + " %"];
        if (v.load) {
            rows.push(_("Load") + ": " + v.load[0].toFixed(2) + " / " + v.load[1].toFixed(2) + " / " + v.load[2].toFixed(2));
        }
        rows.push("RAM: " + P.formatBytes(v.memUsedKb * 1024) + " / " + P.formatBytes(v.memTotalKb * 1024)
            + " (" + v.mem.toFixed(0) + " %)");
        if (v.swapTotalKb > 0) {
            rows.push(_("Swap") + ": " + P.formatBytes(v.swapUsedKb * 1024) + " / " + P.formatBytes(v.swapTotalKb * 1024));
        }
        if (!isNaN(v.temp)) rows.push(_("Temperature") + ": " + v.temp.toFixed(0) + " °C");
        rows.push(_("Network") + ": ↓ " + P.formatRate(v.rxRate) + "  ↑ " + P.formatRate(v.txRate));
        if (!isNaN(v.watts)) rows.push(_("Power draw") + ": " + v.watts.toFixed(1) + " W");
        if (v.powerProfile) rows.push(_("Power profile") + ": " + this._profileStatus(true));
        else if (v.governor) rows.push(_("CPU governor") + ": " + v.governor);
        rows.push("", _("Click to show top processes"));
        if (this.powerProfiles.indexOf(v.powerProfile) >= 0) rows.push(_("Click the symbol to switch the power profile"));
        return rows.join("\n");
    }

    // ---------- Anordnung ----------

    // Beim ersten Start und nach dem Zurücksetzen gilt der Standard mit den Schaltern aus Version 1.3
    _loadItems() {
        const stored = this.storedItems && this.storedItems.length > 0;
        this.items = this.P.layoutItems(this.storedItems, {
            temp: this.settings.getValue("showTemp"),
            net: this.settings.getValue("showNet"),
            watts: this.settings.getValue("showPower")
        });
        // vollständig eintragen, damit das Einstellungsfenster dieselbe Anordnung zeigt
        if (!stored) this.settings.setValue("items", this.items);
        this.inPanel = {};
        for (const key of this.P.itemKeys(this.items, "panel")) this.inPanel[key] = true;
        this.inPopup = {};
        for (const key of this.P.itemKeys(this.items, "popup")) this.inPopup[key] = true;
    }

    _onItemsChanged() {
        this._loadItems();
        this._applyItems();
        this.sample(true);
    }

    _applyItems() {
        let index = 0;
        for (const item of this.items) {
            for (const actor of this.panelParts[item.key] || []) this.panelBox.set_child_at_index(actor, index++);
        }
        this._arrangeTiles();
        this._updatePowerVisibility();
        this.procBox.visible = !!this.inPopup.procs;
        this.hintLabel.visible = !!this.inPopup.procs;
    }

    // Ohne power-profiles-daemon steht der Governor als Text da
    _powerTextMode() {
        return this.powerChecked && this.powerProfiles.length === 0;
    }

    // Symbol und "A" behalten ihren Platz, auch solange das Profil noch unbekannt ist oder die Automatik aus ist,
    // damit das Panel nicht die Breite ändert
    _updatePowerVisibility() {
        const known = this.powerProfiles.indexOf(this.values.powerProfile) >= 0;
        this.powerIcon.visible = !!this.inPanel.power && !this._powerTextMode();
        this.powerIcon.opacity = known ? 255 : 0;
        this.autoBadge.visible = this.powerIcon.visible;
        this.autoBadge.opacity = this._autoOn() ? 255 : 0;
        this.powerTitle.visible = this.powerSwitch.visible = !!this.inPopup.power && this.powerProfiles.length > 0;
        this.autoLabel.visible = this.powerSwitch.visible && this._autoOn();
        if (this.autoLabel.visible) this.autoLabel.set_text(this._profileStatus(true));
    }

    // Kacheln in der eingestellten Reihenfolge, ab fünf in zwei Zeilen zu je drei Plätzen
    _arrangeTiles() {
        const keys = this.P.itemKeys(this.items, "popup")
            .filter(key => key in this.tiles && (key !== "watts" || this.batteryFiles.length > 0));
        for (const key in this.tiles) {
            const actor = this.tiles[key].actor;
            if (actor.get_parent()) actor.get_parent().remove_child(actor);
        }
        const columns = keys.length > 4 ? 3 : Math.max(1, keys.length);
        this.tileRows.forEach((row, i) => {
            row.destroy_all_children();
            const part = keys.slice(i * columns, (i + 1) * columns);
            row.visible = part.length > 0;
            for (const key of part) row.add_child(this.tiles[key].actor);
            for (let n = part.length; part.length > 0 && n < columns; n++) row.add_child(new St.Widget({ x_expand: true }));
        });
    }

    // ---------- Energieprofil ----------

    // Der Proxy meldet Änderungen per Signal und auch, wenn der Dienst später startet oder beendet wird
    _connectPower(index) {
        const name = POWER_SERVICES[index];
        Gio.DBusProxy.new_for_bus(Gio.BusType.SYSTEM, Gio.DBusProxyFlags.NONE, null, name,
            "/" + name.replace(/\./g, "/"), name, null, (source, result) => {
                let proxy = null;
                try {
                    proxy = Gio.DBusProxy.new_for_bus_finish(result);
                } catch (e) {
                    global.logWarning("LightMon: " + name + ": " + e.message);
                }
                if (this.removed) return;
                if ((!proxy || !proxy.g_name_owner) && index + 1 < POWER_SERVICES.length) {
                    this._connectPower(index + 1);
                    return;
                }
                this.powerChecked = true;
                if (!proxy) {
                    this._updatePowerVisibility();
                    this._updatePanel();
                    return;
                }
                this.powerProxy = proxy;
                this.powerSignals = [
                    proxy.connect("g-properties-changed", () => this._updatePower()),
                    proxy.connect("notify::g-name-owner", () => this._updatePower())
                ];
                this._updatePower();
            });
    }

    _updatePower() {
        const active = this.powerProxy.get_cached_property("ActiveProfile");
        const profiles = this.powerProxy.get_cached_property("Profiles");
        const available = profiles ? this.P.knownProfiles(profiles.recursiveUnpack().map(p => p.Profile)) : [];
        const current = active ? active.unpack() : "";
        this.values.powerProfile = current;
        this.powerProfiles = available;
        if (this._autoOn() && this.autoPending === "" && current !== "") {
            // hat jemand anderes (z. B. die Energieverwaltung) das Profil gewählt, geht die Automatik aus
            if (this.autoApplied === "") this.autoApplied = current;
            else if (current !== this.autoApplied) {
                this.settings.setValue("autoProfile", false);
                this.autoProfile = false;
                Main.notify(_("Automatic power profile turned off"),
                    _("The power profile was changed elsewhere to “%1”.", this._profileName(current)));
            }
        }
        if (available.indexOf(current) >= 0) {
            this.powerIcon.set_gicon(this._profileGicon(current));
            this.powerIcon.style_class = "lightmon-power-icon lightmon-power-" + current;
        }
        this._buildPowerMenu(available, current);
        this._buildPowerSwitch(available, current);
        this._updatePowerVisibility();
        this._updatePanel();
    }

    _profileGicon(profile) {
        if (profile === "auto") {
            return new Gio.ThemedIcon({ names: ["automated-tasks-symbolic", "emblem-synchronizing-symbolic", "view-refresh-symbolic"] });
        }
        return Gio.icon_new_for_string(this.appletDir + "/icons/" + profile + "-symbolic.svg");
    }

    _profileName(profile) {
        if (profile === "power-saver") return _("Power saver");
        if (profile === "balanced") return _("Balanced");
        if (profile === "performance") return _("Performance");
        if (profile === "auto") return _("Automatic");
        return profile;
    }

    _autoOn() {
        return !!this.autoProfile && this.powerProfiles.length > 0 && !!this.powerProxy;
    }

    _onAutoChanged() {
        this.autoState = null;
        this.autoReason = null;
        this.autoApplied = this.values.powerProfile;
        if (this.powerProxy) this._updatePower();
    }

    // Kurzer Grund für die Wahl der Automatik
    _autoReasonText(reason) {
        if (!reason) return "";
        if (reason.code === "load") return _("CPU %1 %", String(reason.value));
        if (reason.code === "core") return _("one core at %1 %", String(reason.value));
        if (reason.code === "hold") return _("hold %1 s", String(reason.value));
        return _("no load");
    }

    // "Automatik → Leistung (CPU 63 %)" bzw. nur der Name des Profils
    _profileStatus(withReason) {
        const name = this._profileName(this.values.powerProfile);
        if (!this._autoOn()) return name;
        const text = _("Automatic → %1", name);
        const why = this._autoReasonText(this.autoReason);
        return withReason && why !== "" ? text + " (" + why + ")" : text;
    }

    // Ein Schritt der Automatik pro Messung (Zeiten in ms); schaltet nur, wenn sich ihre Wahl vom aktiven Profil unterscheidet
    _runAuto(now, dt, total, peak) {
        const current = this.values.powerProfile;
        if (current === "") return;
        if (!this.autoState) this.autoState = this.P.autoInit(current);
        const r = this.P.autoStep(this.autoState, { time: now, dt: dt, total: total, peak: peak }, this.powerProfiles);
        this.autoState = r.state;
        this.autoReason = r.reason;
        if (r.profile !== current && this.autoPending === "" && now >= this.autoRetryAt) this._setPowerProfile(r.profile, true);
        if (this.autoLabel.visible) this.autoLabel.set_text(this._profileStatus(true));
    }

    // Auswahl von Hand: "auto" schaltet die Automatik ein, ein Profil schaltet sie aus
    _chooseProfile(choice) {
        const auto = choice === "auto";
        if (!!this.autoProfile !== auto) {
            this.autoProfile = auto;
            this.settings.setValue("autoProfile", auto);
            this._onAutoChanged();
        }
        if (!auto) this._setPowerProfile(choice);
    }

    // Oben im Rechtsklick-Menü: Überschrift, Profile (das aktive ist markiert), Trennlinie
    _buildPowerMenu(available, current) {
        for (const item of this.powerItems) item.destroy();
        this.powerItems = [];
        if (available.length === 0) return;
        const title = new PopupMenu.PopupMenuItem(_("Power profile"), { reactive: false });
        title.label.add_style_class_name("lightmon-menu-title");
        this.powerItems.push(title);
        const auto = this._autoOn();
        for (const profile of available.concat(["auto"])) {
            const item = new PopupMenu.PopupMenuItem(this._profileName(profile));
            item.setShowDot(profile === "auto" ? auto : !auto && profile === current);
            item.connect("activate", () => this._chooseProfile(profile));
            this.powerItems.push(item);
        }
        this.powerItems.push(new PopupMenu.PopupSeparatorMenuItem());
        this.powerItems.forEach((item, i) => this._applet_context_menu.addMenuItem(item, i));
    }

    // Umschalter im Popup
    _buildPowerSwitch(available, current) {
        this.powerSwitch.destroy_all_children();
        if (available.length === 0) return;
        const auto = this._autoOn();
        // die Profile und als vierter Eintrag die Automatik
        for (const profile of available.concat(["auto"])) {
            const active = profile === "auto" ? auto : !auto && profile === current;
            const content = new St.BoxLayout({ style_class: "lightmon-switch-content" });
            content.add_child(new St.Icon({ gicon: this._profileGicon(profile), icon_type: St.IconType.SYMBOLIC,
                style_class: "lightmon-power-icon lightmon-power-" + profile, y_align: Clutter.ActorAlign.CENTER }));
            content.add_child(ellipsize(new St.Label({ text: this._profileName(profile), y_align: Clutter.ActorAlign.CENTER })));
            const button = new St.Button({ x_expand: true, can_focus: true,
                style_class: "lightmon-button lightmon-switch-button" + (active ? " lightmon-switch-active" : "") });
            button.set_child(content);
            button.connect("clicked", () => this._chooseProfile(profile));
            this.powerSwitch.add_child(button);
        }
    }

    // Trefferfläche: das Symbol samt halbem Abstand zum Nachbarn, über die ganze Panelhöhe bzw. -breite
    _isOnPowerIcon(event) {
        if (!event || !this.powerIcon.visible || this.powerProfiles.indexOf(this.values.powerProfile) < 0) return false;
        const axis = this.vertical ? 1 : 0;
        const start = this.powerIcon.get_transformed_position()[axis];
        const size = this.powerIcon.get_transformed_size()[axis];
        const pos = event.get_coords()[axis];
        return pos >= start - CLICK_MARGIN && pos <= start + size + CLICK_MARGIN;
    }

    // Klick aufs Symbol: reihum Automatik → Energiesparen → Ausgewogen → Leistung
    _nextPowerProfile() {
        this._chooseProfile(this.P.nextProfileChoice(this._autoOn() ? "auto" : this.values.powerProfile, this.powerProfiles));
    }

    _setPowerProfile(profile, fromAuto = false) {
        if (this.powerProfiles.indexOf(profile) < 0) return;
        if (fromAuto) this.autoPending = profile;
        const args = new GLib.Variant("(ssv)", [this.powerProxy.g_interface_name, "ActiveProfile", new GLib.Variant("s", profile)]);
        this.powerProxy.call("org.freedesktop.DBus.Properties.Set", args, Gio.DBusCallFlags.NONE, -1, null, (proxy, result) => {
            let error = null;
            try {
                proxy.call_finish(result);
            } catch (e) {
                error = e;
            }
            if (fromAuto) {
                this.autoPending = "";
                if (!error) this.autoApplied = profile;
                // die Automatik versucht es still später noch einmal
                else this.autoRetryAt = GLib.get_monotonic_time() / 1000 + 30000;
            } else if (error) {
                Main.notifyError(_("Could not switch the power profile"), error.message);
            }
        });
    }

    // ---------- Messen ----------

    _restartTimer() {
        if (this.timerId) GLib.source_remove(this.timerId);
        const seconds = Math.max(1, this.interval || 2);
        this.timerId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, seconds * 1000, () => {
            this.sample();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _readProcs() {
        const parts = [];
        for (const name of listDir("/proc")) {
            if (/^\d+$/.test(name)) {
                const stat = readText("/proc/" + name + "/stat");
                if (stat) parts.push(stat.trim());
            }
        }
        return parts.join("\n");
    }

    sample(forceProcs = false) {
        const files = ["/proc/stat", "/proc/meminfo", "/proc/loadavg", "/proc/net/dev"];
        if (this.tempFile) files.push(this.tempFile);
        if (this.inPanel.watts || this.inPopup.watts) files.push(...this.batteryFiles);
        let text = files.map(readText).join("\n");
        const menuOpen = this.menu && this.menu.isOpen;
        const now = GLib.get_monotonic_time() / 1e6;
        const withProcs = menuOpen && this.inPopup.procs && (forceProcs || now - this.procTime >= PROC_INTERVAL_S - this.interval / 2);
        if (withProcs) text += "\n" + this._readProcs();

        const cur = this.P.parse(text);
        const v = this.values;
        v.cpu = this.P.cpuPercent(this.prev, cur);
        v.memTotalKb = cur.memTotal;
        v.memUsedKb = cur.memTotal - cur.memAvail;
        v.mem = cur.memTotal > 0 ? 100 * v.memUsedKb / cur.memTotal : 0;
        v.swapTotalKb = cur.swapTotal;
        v.swapUsedKb = cur.swapTotal - cur.swapFree;
        v.temp = cur.temp;
        v.load = cur.load;
        v.watts = cur.watts;
        this._remember("mem", now, v.mem);
        this._remember("temp", now, v.temp);
        this._remember("watts", now, v.watts);
        v.governor = v.powerProfile ? "" : readText(GOVERNOR_FILE).trim();
        if (this.prev && now > this.prevTime) {
            const dt = now - this.prevTime;
            v.rxRate = Math.max(0, (cur.netRx - this.prev.netRx) / dt);
            v.txRate = Math.max(0, (cur.netTx - this.prev.netTx) / dt);
            this._remember("cpu", now, v.cpu);
            this._remember("net", now, v.rxRate + v.txRate);
            if (this._autoOn()) this._runAuto(now * 1000, dt * 1000, v.cpu, this.P.corePeak(this.prev, cur));
        }
        this.prev = cur;
        this.prevTime = now;

        if (withProcs) {
            this.procBase = this.procPrev;
            this.topProcs = this.P.topProcesses(this.procBase, cur, this.sortBy, TOP_COUNT, this.pageSize);
            this.procPrev = cur;
            this.procTime = now;
            this.cur = cur;
        }
        this._updatePanel();
        if (menuOpen) this._updateMenu();
    }

    // Verlauf der letzten Minute, bei langen Intervallen entsprechend länger
    _historySpan() {
        return Math.max(60, this.interval * 20);
    }

    _remember(key, now, value) {
        this.history[key] = this.P.historyAdd(this.history[key], now, value, this._historySpan());
    }

    _drawSpark(area, key, bottom, top) {
        const list = this.history[key];
        const cr = area.get_context();
        const [width, height] = area.get_surface_size();
        if (list.length > 1) {
            cr.setSourceRGBA(0.24, 0.68, 0.91, 1);
            cr.setLineWidth(1.5);
            // 1 px Rand, damit die Linie oben und unten nicht abgeschnitten wird
            for (const p of this.P.sparkline(list, list[list.length - 1].time, this._historySpan(), bottom, top)) {
                cr.lineTo(p.x * width, 1 + (1 - p.y) * (height - 2));
            }
            cr.stroke();
        }
        cr.$dispose();
    }

    // ---------- Popup ----------

    _buildMenu(orientation) {
        this.menuManager = new PopupMenu.PopupMenuManager(this);
        this.menu = new Applet.AppletPopupMenu(this, orientation);
        this.menuManager.addMenu(this.menu);
        this.menu.connect("open-state-changed", (menu, open) => this._onMenuToggled(open));

        const item = new PopupMenu.PopupBaseMenuItem({ reactive: false, activate: false });
        const box = new St.BoxLayout({ vertical: true, style_class: "lightmon-popup", x_expand: true });
        item.addActor(box, { expand: true, span: -1 });
        this.menu.addMenuItem(item);

        // Kennzahlen
        this.tileRows = [0, 1].map(() => {
            const row = new St.BoxLayout({ style_class: "lightmon-tiles", x_expand: true });
            equalWidths(row);
            box.add_child(row);
            return row;
        });
        this.tiles = {};
        const titles = { cpu: "CPU", mem: "RAM", temp: _("Temperature"), net: _("Network"), watts: _("Power draw") };
        // Skala der Verlaufskurven; beim Netz mindestens 100 KiB/s, damit Grundrauschen flach bleibt
        const ranges = { cpu: [0, 100], mem: [0, 100], temp: [30, 100], net: [0, 102400], watts: [0, 20] };
        for (const key in titles) {
            const tile = new St.BoxLayout({ vertical: true, style_class: "lightmon-tile", x_expand: true });
            const title = new St.Label({ text: titles[key], style_class: "lightmon-tile-title lightmon-dim" });
            const value = ellipsize(new St.Label({ text: "–", style_class: "lightmon-tile-value" }));
            const sub = ellipsize(new St.Label({ text: "", style_class: "lightmon-small lightmon-dim" }));
            tile.add_child(title);
            tile.add_child(value);
            tile.add_child(sub);
            const spark = new St.DrawingArea({ style_class: "lightmon-spark", x_expand: true });
            spark.connect("repaint", area => this._drawSpark(area, key, ranges[key][0], ranges[key][1]));
            tile.add_child(spark);
            this.tiles[key] = { actor: tile, value: value, sub: sub, spark: spark };
        }

        this.powerTitle = new St.Label({ text: _("Power profile"), style_class: "lightmon-small lightmon-dim", visible: false });
        this.powerSwitch = new St.BoxLayout({ style_class: "lightmon-switch", x_expand: true, visible: false });
        equalWidths(this.powerSwitch);
        // "Automatik → Leistung (CPU 63 %)"
        this.autoLabel = new St.Label({ style_class: "lightmon-small lightmon-dim", visible: false });
        box.add_child(this.powerTitle);
        box.add_child(this.powerSwitch);
        box.add_child(this.autoLabel);

        this.procBox = new St.BoxLayout({ vertical: true, style_class: "lightmon-procs", x_expand: true });
        box.add_child(this.procBox);

        // Tabellenkopf
        const header = new St.BoxLayout({ style_class: "lightmon-header", x_expand: true });
        header.add_child(new St.Label({ text: "PID", style_class: "lightmon-col-pid lightmon-small lightmon-dim" }));
        header.add_child(new St.Label({ text: _("Process"), style_class: "lightmon-small lightmon-dim", x_expand: true }));
        this.sortCpu = this._sortButton("CPU", "cpu", "lightmon-col-cpu");
        this.sortMem = this._sortButton("RAM", "mem", "lightmon-col-mem");
        header.add_child(this.sortCpu);
        header.add_child(this.sortMem);
        this.procBox.add_child(header);

        this.emptyLabel = new St.Label({ text: _("Reading processes…"), style_class: "lightmon-small lightmon-dim" });
        this.procBox.add_child(this.emptyLabel);

        // Zeilen werden einmal angelegt und danach nur befüllt, damit Hover und Tooltip stabil bleiben
        this.rows = [];
        for (let i = 0; i < TOP_COUNT; i++) {
            const row = this._createRow();
            this.rows.push(row);
            this.procBox.add_child(row.actor);
        }

        // Aktionsleiste für die gewählte Zeile
        // Text in eigener Zeile über den Knöpfen, damit lange Prozessnamen Platz haben
        this.actionBar = new St.BoxLayout({ style_class: "lightmon-actionbar", vertical: true, x_expand: true, visible: false });
        this.actionLabel = ellipsize(new St.Label({ x_expand: true }));
        const buttons = new St.BoxLayout({ style_class: "lightmon-actionbuttons", x_align: Clutter.ActorAlign.END });
        this.copyButton = this._button(_("Copy PID"), () => this._copySelectedPid());
        this.killButton = this._button(_("End…"), () => this._askKill());
        this.confirmButton = this._button(_("End"), () => this._confirmKill());
        this.cancelButton = this._button(_("Cancel"), () => this._clearSelection());
        for (const b of [this.copyButton, this.killButton, this.confirmButton, this.cancelButton]) {
            buttons.add_child(b);
        }
        this.actionBar.add_child(this.actionLabel);
        this.actionBar.add_child(buttons);
        this.procBox.add_child(this.actionBar);

        this.messageLabel = ellipsize(new St.Label({ visible: false }));
        box.add_child(this.messageLabel);

        const footer = new St.BoxLayout({ x_expand: true });
        this.hintLabel = ellipsize(new St.Label({
            text: _("Click a row: copy PID / end process"),
            style_class: "lightmon-small lightmon-dim",
            x_expand: true,
            y_align: Clutter.ActorAlign.CENTER
        }));
        footer.add_child(this.hintLabel);
        footer.add_child(this._button(_("System Monitor"), () => this._launchMonitor()));
        box.add_child(footer);
    }

    _button(text, onClick) {
        const button = new St.Button({ label: text, style_class: "lightmon-button", can_focus: true });
        button.connect("clicked", onClick);
        return button;
    }

    _sortButton(text, key, colClass) {
        // St.Button erbt von St.Bin: x_align richtet hier das Kind aus und erwartet St.Align
        const button = new St.Button({ style_class: "lightmon-sort " + colClass, x_align: St.Align.END });
        const label = new St.Label({ text: text });
        button.set_child(label);
        button._label = label;
        button._text = text;
        button._key = key;
        button.connect("clicked", () => {
            this.sortBy = key;
            this._refreshTop();
        });
        return button;
    }

    _createRow() {
        const actor = new St.BoxLayout({ style_class: "lightmon-row", reactive: true, track_hover: true, x_expand: true });
        const pid = new St.Label({ style_class: "lightmon-col-pid lightmon-small lightmon-dim", y_align: Clutter.ActorAlign.CENTER });
        const nameBox = new St.BoxLayout({ vertical: true, x_expand: true });
        const name = ellipsize(new St.Label());
        // Spur als BoxLayout, damit der Balken links beginnt
        const track = new St.BoxLayout({ style_class: "lightmon-row-bar-track", x_expand: true });
        const fill = new St.Widget({ style_class: "lightmon-ok", y_expand: true });
        track.add_child(fill);
        nameBox.add_child(name);
        nameBox.add_child(track);
        const cpu = new St.Label({ style_class: "lightmon-col-cpu lightmon-num lightmon-small", y_align: Clutter.ActorAlign.CENTER });
        const mem = new St.Label({ style_class: "lightmon-col-mem lightmon-num lightmon-small", y_align: Clutter.ActorAlign.CENTER });
        actor.add_child(pid);
        actor.add_child(nameBox);
        actor.add_child(cpu);
        actor.add_child(mem);

        const row = { actor: actor, pid: pid, name: name, track: track, fill: fill, cpu: cpu, mem: mem,
            proc: null, share: 0 };
        // Balkenbreite erst setzen, wenn die Zeile ihre Breite kennt
        track.connect("notify::width", () => fill.set_width(Math.round(track.width * row.share)));
        row.tooltip = new Tooltips.Tooltip(actor, "");
        actor.connect("enter-event", () => {
            if (row.proc) row.tooltip.set_text(this._cmdline(row.proc));
        });
        actor.connect("button-release-event", () => {
            if (row.proc) this._select(row.proc);
            return Clutter.EVENT_STOP;
        });
        return row;
    }

    _onMenuToggled(open) {
        if (open) {
            this.procPrev = null;
            this.procBase = null;
            this.topProcs = [];
            this.cmdlines = {};
            this._clearSelection();
            this._updateMenu();
            this.sample(true);
            // zweite Messung kurz danach, damit CPU-Werte nicht erst nach einem vollen Takt erscheinen
            if (this.quickId) GLib.source_remove(this.quickId);
            this.quickId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, QUICK_SAMPLE_MS, () => {
                this.quickId = 0;
                if (this.menu.isOpen) this.sample(true);
                return GLib.SOURCE_REMOVE;
            });
        } else {
            this.procPrev = null;
            this.topProcs = [];
            this.cmdlines = {};
        }
    }

    _refreshTop() {
        // neu sortieren ohne neue Messung, mit derselben Vergleichsmessung wie die angezeigte Liste
        if (this.cur && this.cur.procs && this.menu.isOpen) {
            this.topProcs = this.P.topProcesses(this.procBase, this.cur, this.sortBy, TOP_COUNT, this.pageSize);
        }
        this._updateMenu();
    }

    _updateMenu() {
        const v = this.values;
        const P = this.P;
        this.tiles.cpu.value.set_text(v.cpu.toFixed(0) + " %");
        this.tiles.cpu.sub.set_text(v.load ? _("Load %1", v.load[0].toFixed(2)) : "");
        this.tiles.mem.value.set_text(v.mem.toFixed(0) + " %");
        this.tiles.mem.sub.set_text(P.formatBytes(v.memUsedKb * 1024) + " / " + P.formatBytes(v.memTotalKb * 1024));
        this.tiles.temp.value.set_text(isNaN(v.temp) ? "–" : v.temp.toFixed(0) + "°");
        this.tiles.temp.sub.set_text(v.swapTotalKb > 0 ? _("Swap %1", P.formatBytes(v.swapUsedKb * 1024)) : "");
        this.tiles.net.value.set_text("↓ " + P.formatRate(v.rxRate));
        this.tiles.net.sub.set_text("↑ " + P.formatRate(v.txRate));
        this.tiles.watts.value.set_text(isNaN(v.watts) ? "–" : v.watts.toFixed(1) + " W");
        for (const key in this.tiles) this.tiles[key].spark.queue_repaint();

        for (const b of [this.sortCpu, this.sortMem]) {
            const active = b._key === this.sortBy;
            b._label.set_text(b._text + (active ? " ▾" : ""));
            if (active) b.add_style_class_name("lightmon-sort-active");
            else b.remove_style_class_name("lightmon-sort-active");
        }

        const list = this.topProcs;
        this.emptyLabel.visible = list.length === 0;
        let maxCpu = 0;
        let maxMem = 0;
        for (const p of list) {
            if (p.cpu > maxCpu) maxCpu = p.cpu;
            if (p.mem > maxMem) maxMem = p.mem;
        }
        for (let i = 0; i < this.rows.length; i++) {
            const row = this.rows[i];
            const p = list[i];
            row.proc = p || null;
            row.actor.visible = !!p;
            if (!p) continue;
            row.pid.set_text(String(p.pid));
            row.name.set_text(p.name);
            row.cpu.set_text(p.cpu >= 0 ? p.cpu.toFixed(1) + " %" : "…");
            row.mem.set_text(P.formatBytes(p.mem));
            // Balken: Anteil am größten Wert der Liste in der aktuellen Sortierung
            const share = this.sortBy === "mem"
                ? (maxMem > 0 ? p.mem / maxMem : 0)
                : (maxCpu > 0 && p.cpu >= 0 ? p.cpu / maxCpu : 0);
            row.share = share;
            row.fill.set_width(Math.round(row.track.width * share));
            row.fill.style_class = levelClass(this.sortBy === "cpu" ? p.cpu : 0);
            if (this.selected && this.selected.pid === p.pid) row.actor.add_style_class_name("lightmon-row-selected");
            else row.actor.remove_style_class_name("lightmon-row-selected");
        }
    }

    _cmdline(proc) {
        if (!(proc.pid in this.cmdlines)) {
            const raw = readText("/proc/" + proc.pid + "/cmdline").replace(/\0/g, " ").trim();
            this.cmdlines[proc.pid] = raw || proc.name;
        }
        return this.cmdlines[proc.pid];
    }

    // ---------- Aktionen ----------

    _select(proc) {
        this.selected = { pid: proc.pid, name: proc.name };
        this.confirming = false;
        this._updateActionBar();
        this._updateMenu();
    }

    _clearSelection() {
        this.selected = null;
        this.confirming = false;
        this._updateActionBar();
        if (this.rows) this._updateMenu();
    }

    _updateActionBar() {
        const s = this.selected;
        this.actionBar.visible = !!s;
        if (!s) return;
        if (this.confirming) {
            this.actionBar.add_style_class_name("lightmon-confirm");
            this.actionLabel.set_text(_("End “%1” (PID %2)?", s.name, s.pid));
        } else {
            this.actionBar.remove_style_class_name("lightmon-confirm");
            this.actionLabel.set_text(_("“%1” (PID %2)", s.name, s.pid));
        }
        this.copyButton.visible = !this.confirming;
        this.killButton.visible = !this.confirming;
        this.confirmButton.visible = this.confirming;
        this.cancelButton.visible = true;
    }

    _copySelectedPid() {
        if (!this.selected) return;
        St.Clipboard.get_default().set_text(St.ClipboardType.CLIPBOARD, String(this.selected.pid));
        this._showMessage(_("PID %1 copied", this.selected.pid), false);
        this._clearSelection();
    }

    _askKill() {
        this.confirming = true;
        this._updateActionBar();
    }

    _confirmKill() {
        const s = this.selected;
        if (!s) return;
        let ok = false;
        let err = "";
        try {
            // LC_ALL=C: die Fehlermeldung wird unten ausgewertet und darf nicht übersetzt sein
            const [spawned, , stderr, status] = GLib.spawn_sync(null, ["env", "LC_ALL=C", "kill", "-TERM", String(s.pid)], null,
                GLib.SpawnFlags.SEARCH_PATH, null);
            ok = spawned && status === 0;
            err = bytesToString(stderr);
        } catch (e) {
            err = String(e);
        }
        if (ok) {
            this._showMessage(_("“%1” (PID %2) ended", s.name, s.pid), false);
        } else {
            this._showMessage(/not permitted/i.test(err)
                ? _("Could not end “%1”: permission denied", s.name)
                : _("Could not end “%1”", s.name), true);
        }
        this._clearSelection();
        this.sample(true);
    }

    _showMessage(text, isError) {
        this.messageLabel.set_text(text);
        this.messageLabel.style_class = isError ? "lightmon-msg-err" : "lightmon-msg-ok";
        this.messageLabel.visible = true;
        if (this.messageId) GLib.source_remove(this.messageId);
        this.messageId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, MESSAGE_MS, () => {
            this.messageId = 0;
            this.messageLabel.visible = false;
            return GLib.SOURCE_REMOVE;
        });
    }

    _launchMonitor() {
        this.menu.close();
        Util.spawnCommandLine("gnome-system-monitor");
    }

    on_applet_clicked(event) {
        if (this._isOnPowerIcon(event)) this._nextPowerProfile();
        else this.menu.toggle();
    }

    on_applet_added_to_panel() {
        // Cinnamon setzt den Sprachordner nach dem Konstruktor immer auf ~/.local/share/locale,
        // bei systemweiter Installation liegen die Dateien aber in /usr/share/locale
        bindTranslations(this.appletDir);
    }

    on_applet_removed_from_panel() {
        for (const id of [this.timerId, this.quickId, this.messageId]) {
            if (id) GLib.source_remove(id);
        }
        this.timerId = this.quickId = this.messageId = 0;
        this.removed = true;
        for (const id of this.powerSignals || []) this.powerProxy.disconnect(id);
        this.powerSignals = [];
        this.settings.finalize();
    }
}

function main(metadata, orientation, panelHeight, instanceId) {
    return new LightMonApplet(metadata, orientation, panelHeight, instanceId);
}
