import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami
import "../code/parse.js" as Parse

PlasmoidItem {
    id: root

    readonly property int intervalMs: Math.max(1, Plasmoid.configuration.interval) * 1000
    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
    readonly property int topCount: 10
    // Teure Abfragen laufen seltener als der Messtakt
    readonly property int procIntervalMs: 4000
    readonly property int powerIntervalMs: 10000

    property string tempFile: ""
    // Sensor- und Akkusuche ist durch
    property bool probed: false
    property int pageSize: 4096
    property var prev: null
    property double prevTime: 0
    property double procTime: 0

    // Tooltip-Text wird nur berechnet, solange die Maus über dem Widget ist
    property bool hovered: false
    property string tooltip: ""

    property real cpu: 0
    property real mem: 0
    property real memUsedKb: 0
    property real memTotalKb: 0
    property real swapUsedKb: 0
    property real swapTotalKb: 0
    property real temp: NaN
    property var load: null
    property real rxRate: 0
    property real txRate: 0

    // Energieprofil des power-profiles-daemon
    property bool powerProbed: false
    property string powerService: ""
    property var powerProfiles: []
    property string powerProfile: ""
    // zählt Wechsel, damit eine noch laufende Abfrage den neuen Wert nicht überschreibt
    property int powerChanges: 0
    property string governor: ""

    // Automatik: wählt das Profil je nach CPU-Last (Logik in parse.js, autoStep)
    readonly property bool autoOn: Plasmoid.configuration.autoProfile && powerProfiles.length > 0
    property var autoState: null
    property var autoReason: null
    // Profil, das unter der Automatik zuletzt sicher galt; weicht das echte davon ab, hat es jemand anders gewählt
    property string autoApplied: ""
    // Ziel eines laufenden Wechsels der Automatik; solange gesetzt, schickt sie keinen weiteren
    property string autoPending: ""
    // nach einem gescheiterten Wechsel erst später wieder versuchen (z. B. wenn die Sitzung nicht aktiv ist)
    property double autoRetryAt: 0

    // Lüfter über CoolerControl (Logik in parse.js): Probe, letzte Messung, UIDs der Modi, aktiver Modus
    property var fanProbe: null
    property var fans: null
    property var fanUids: ({})
    property string fanActive: ""
    // Code des letzten Fehlers (siehe fanErrorText), "" = alles in Ordnung
    property string fanError: ""
    property int fanHttp: 0
    // Ziel eines laufenden Wechsels; solange gesetzt, geht kein weiterer Befehl an CoolerControl
    property string fanPending: ""
    readonly property bool fanAvailable: fanProbe !== null && fanProbe.hwmon !== ""
    readonly property bool showFans: fanAvailable && popupKeys.indexOf("fans") >= 0
    readonly property bool fansOpen: showFans && !Plasmoid.configuration.fansCollapsed
    readonly property bool fanAutoOn: Plasmoid.configuration.fanAuto && fanAvailable
    property var fanAutoState: null
    property var fanAutoReason: null
    // Modus, den die Automatik zuletzt sicher gesetzt hat; weicht der aktive davon ab, hat ihn jemand anders gewählt
    property string fanApplied: ""
    property double fanRetryAt: 0
    property var cpuFanHistory: []

    // Entladeleistung des Akkus, NaN am Netz oder ohne Akku
    property string batteryFiles: ""
    property real watts: NaN

    // Was im Panel und im Popup steht, in dieser Reihenfolge
    readonly property var items: Parse.layoutItems(Plasmoid.configuration.items, {
        temp: Plasmoid.configuration.showTemp, net: Plasmoid.configuration.showNet, watts: Plasmoid.configuration.showPower
    })
    readonly property var panelKeys: Parse.itemKeys(items, "panel")
    readonly property var popupKeys: Parse.itemKeys(items, "popup")
    readonly property bool showProcs: popupKeys.indexOf("procs") >= 0
    // eingeklappt: Überschrift bleibt, die Prozesse werden dann gar nicht gelesen
    readonly property bool procsAtBottom: Plasmoid.configuration.procsPosition === "bottom"
    readonly property bool procsOpen: showProcs && !Plasmoid.configuration.procsCollapsed
    readonly property bool showWatts: batteryFiles !== "" && (panelKeys.indexOf("watts") >= 0 || popupKeys.indexOf("watts") >= 0)

    // Verlauf für die Kurven im Popup
    readonly property int historySpan: Math.max(60000, intervalMs * 20)
    property var cpuHistory: []
    property var memHistory: []
    property var tempHistory: []
    property var netHistory: []
    property var wattsHistory: []
    readonly property string powerTarget: powerService + " /" + powerService.replace(/\./g, "/") + " " + powerService
    readonly property string profileIcon: powerProfiles.indexOf(powerProfile) >= 0 ? profileIconFor(powerProfile) : ""

    // Prozessliste – wird nur gelesen, solange das Popup offen ist
    readonly property string sortBy: Parse.sortKeys.indexOf(Plasmoid.configuration.sortBy) >= 0 ? Plasmoid.configuration.sortBy : "cpu"
    readonly property bool sortReverse: Plasmoid.configuration.sortReverse
    property var topProcs: []
    property real topMaxCpu: 0
    property real topMaxMem: 0
    property var procPrev: null
    property var procCur: null
    property var cmdlines: ({})
    property var pendingKill: null
    property string killMessage: ""
    property bool killFailed: false

    readonly property string statCommand: "cat /proc/stat /proc/meminfo /proc/loadavg /proc/net/dev"
        + (tempFile !== "" ? " " + tempFile : "")
        + (showWatts ? " " + batteryFiles : "")
        + (powerProbed && powerService === "" ? " /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor" : "")
    // Lüfter nur lesen, wenn jemand hinsieht (Popup, Tooltip) oder die Automatik sie braucht
    readonly property bool fanReadNeeded: fanAvailable && (expanded || hovered || fanAutoOn)

    // Einmalig: Datei mit der CPU-Package-Temperatur (hwmon-Nummern ändern sich beim Booten) und Seitengröße
    readonly property string probeCommand: "T=; for h in /sys/class/hwmon/hwmon*; do "
        + "case \"$(cat $h/name 2>/dev/null)\" in coretemp|k10temp|zenpower) T=$h/temp1_input; break;; esac; done; "
        + "if [ -z \"$T\" ]; then for z in /sys/class/thermal/thermal_zone*; do "
        + "[ \"$(cat $z/type 2>/dev/null)\" = x86_pkg_temp ] && { T=$z/temp; break; }; done; fi; "
        + "echo \"$T\"; getconf PAGESIZE; "
        // Akkus des Rechners; scope=Device sind z. B. Mäuse und Kopfhörer
        + "for b in /sys/class/power_supply/*; do [ \"$(cat $b/type 2>/dev/null)\" = Battery ] "
        + "&& [ \"$(cat $b/scope 2>/dev/null)\" != Device ] && printf '%s ' $b/uevent; done"

    readonly property string powerProbeCommand: "for s in org.freedesktop.UPower.PowerProfiles net.hadess.PowerProfiles; do "
        + "p=$(busctl --system get-property $s /$(echo $s | tr . /) $s Profiles 2>/dev/null) && { echo \"$s $p\"; break; }; done"

    PlasmaCore.ActionGroup {
        id: profileGroup
    }

    component ProfileAction: PlasmaCore.Action {
        property string profile
        text: root.profileName(profile)
        checkable: true
        actionGroup: profileGroup
        visible: root.powerProfiles.indexOf(profile) >= 0
        onTriggered: root.setPowerProfile(profile)
    }

    // Überschrift, Profile, Trennlinie: die Gruppe hebt sich von den Plasma-Einträgen darunter ab
    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Power profile")
            enabled: false
            visible: root.powerProfiles.length > 0
        },
        ProfileAction { id: saverAction; profile: "power-saver" },
        ProfileAction { id: balancedAction; profile: "balanced" },
        ProfileAction { id: performanceAction; profile: "performance" },
        PlasmaCore.Action {
            id: autoAction
            text: i18n("Automatic")
            checkable: true
            actionGroup: profileGroup
            visible: root.powerProfiles.length > 0
            onTriggered: root.chooseProfile("auto")
        },
        PlasmaCore.Action {
            isSeparator: true
            visible: root.powerProfiles.length > 0
        },
        PlasmaCore.Action {
            text: i18n("Fans")
            enabled: false
            visible: root.fanAvailable
        },
        FanAction { id: fanQuietAction; mode: "quiet" },
        FanAction { id: fanNormalAction; mode: "normal" },
        FanAction { id: fanCoolAction; mode: "cool" },
        FanAction { id: fanAutoAction; mode: "auto" },
        PlasmaCore.Action {
            isSeparator: true
            visible: root.fanAvailable
        }
    ]

    PlasmaCore.ActionGroup {
        id: fanGroup
    }

    component FanAction: PlasmaCore.Action {
        property string mode
        text: root.fanModeName(mode)
        icon.name: root.fanModeIcon(mode)
        checkable: true
        checked: mode === "auto" ? root.fanAutoOn : !root.fanAutoOn && root.fanActive === mode
        actionGroup: fanGroup
        visible: root.fanAvailable
        onTriggered: root.chooseFanMode(mode)
    }

    preferredRepresentation: compactRepresentation
    fullRepresentation: FullView {
        lm: root
    }
    toolTipMainText: i18n("System usage")
    toolTipTextFormat: Text.RichText
    toolTipSubText: tooltip

    onExpandedChanged: {
        if (root.expanded) {
            sample(true);
            queryPower();
            queryFans();
            quickSample.start();
        } else {
            topProcs = [];
            procPrev = null;
            procCur = null;
            cmdlines = {};
            pendingKill = null;
            killMessage = "";
        }
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const out = data["stdout"] || "";
            if (sourceName === root.probeCommand) {
                const lines = out.split("\n");
                root.tempFile = (lines[0] || "").trim();
                const ps = parseInt(lines[1], 10);
                if (ps > 0) root.pageSize = ps;
                root.batteryFiles = (lines[2] || "").trim();
                root.probed = true;
                poll.start();
                root.sample();
            } else {
                root.update(out);
            }
            disconnectSource(sourceName);
        }
    }

    // Kurzlebige Befehle: Systemüberwachung starten, cmdline lesen, Prozess beenden
    P5Support.DataSource {
        id: aux
        engine: "executable"
        connectedSources: []
        property var handlers: ({})
        function run(cmd, handler) {
            handlers[cmd] = handler;
            connectSource(cmd);
        }
        onNewData: (sourceName, data) => {
            const handler = handlers[sourceName];
            delete handlers[sourceName];
            disconnectSource(sourceName);
            if (handler) handler(data);
        }
    }

    Timer {
        id: poll
        interval: root.intervalMs
        repeat: true
        onTriggered: root.sample()
    }

    // Nach dem Öffnen schnell eine zweite Messung, damit die CPU-Werte der Prozesse erscheinen
    Timer {
        id: quickSample
        interval: 700
        onTriggered: root.sample(true)
    }

    Timer {
        interval: root.powerIntervalMs
        running: root.powerService !== ""
        repeat: true
        onTriggered: root.queryPower()
    }

    // CoolerControl nach dem aktiven Modus fragen (z. B. in der Oberfläche umgestellt)
    Timer {
        interval: 30000
        // nur solange das Popup offen ist oder die Automatik läuft; beim Öffnen fragt das Popup ohnehin sofort
        running: root.fanAvailable && (root.expanded || root.fanAutoOn)
        repeat: true
        onTriggered: root.queryFans()
    }

    Timer {
        id: clearKillMessage
        interval: 5000
        onTriggered: root.killMessage = ""
    }

    Component.onCompleted: {
        exec.connectSource(probeCommand);
        probePower();
        probeFans();
    }

    onFanAutoOnChanged: {
        fanAutoState = null;
        fanAutoReason = null;
        fanApplied = fanActive;
        refreshTooltip();
    }

    onPowerProfileChanged: syncProfileMenu()
    onAutoOnChanged: {
        autoState = null;
        autoReason = null;
        autoApplied = powerProfile;
        syncProfileMenu();
        refreshTooltip();
    }
    onHoveredChanged: refreshTooltip()

    function sample(forceProcs) {
        const now = Date.now();
        const withProcs = expanded && procsOpen && (forceProcs === true || now - procTime >= procIntervalMs - intervalMs / 2);
        if (withProcs) procTime = now;
        exec.connectSource(statCommand + (fanReadNeeded ? Parse.fanReadCommand(fanProbe) : "") + (withProcs ? "; cat /proc/[0-9]*/stat 2>/dev/null" : ""));
    }

    function refreshTooltip() {
        if (hovered) tooltip = tooltipText();
    }

    function update(out) {
        const now = Date.now();
        const cur = Parse.parse(out);
        cpu = Parse.cpuPercent(prev, cur);
        memTotalKb = cur.memTotal;
        memUsedKb = cur.memTotal - cur.memAvail;
        mem = cur.memTotal > 0 ? 100 * memUsedKb / cur.memTotal : 0;
        swapTotalKb = cur.swapTotal;
        swapUsedKb = cur.swapTotal - cur.swapFree;
        temp = cur.temp;
        load = cur.load;
        governor = cur.governor;
        watts = cur.watts;
        tempHistory = Parse.historyAdd(tempHistory, now, temp, historySpan);
        memHistory = Parse.historyAdd(memHistory, now, mem, historySpan);
        wattsHistory = Parse.historyAdd(wattsHistory, now, watts, historySpan);
        if (prev && now > prevTime) {
            const dt = (now - prevTime) / 1000;
            rxRate = Math.max(0, (cur.netRx - prev.netRx) / dt);
            txRate = Math.max(0, (cur.netTx - prev.netTx) / dt);
            cpuHistory = Parse.historyAdd(cpuHistory, now, cpu, historySpan);
            netHistory = Parse.historyAdd(netHistory, now, rxRate + txRate, historySpan);
            if (autoOn) runAuto(now, now - prevTime, cpu, Parse.corePeak(prev, cur));
        }
        // nur wenn der Takt die Lüfter mitgelesen hat
        if (fanAvailable && out.indexOf(fanProbe.hwmon + "/") >= 0) {
            fans = Parse.parseFans(out);
            cpuFanHistory = Parse.historyAdd(cpuFanHistory, now, fans.cpuRpm, historySpan);
            if (fanAutoOn && prevTime > 0) runFanAuto(now, now - prevTime);
        }
        if (expanded && cur.procs) {
            procPrev = procCur;
            procCur = cur;
            refreshTop();
        }
        prev = cur;
        prevTime = now;
        refreshTooltip();
    }

    function refreshTop() {
        if (!procCur) return;
        const list = Parse.topProcesses(procPrev, procCur, sortBy, topCount, pageSize, sortReverse);
        let maxCpu = 0;
        let maxMem = 0;
        for (const p of list) {
            if (!isNaN(p.cpu)) maxCpu = Math.max(maxCpu, p.cpu);
            maxMem = Math.max(maxMem, p.mem);
        }
        topMaxCpu = maxCpu;
        topMaxMem = maxMem;
        topProcs = list;
    }

    // Klick auf eine Spaltenüberschrift; dieselbe Spalte noch einmal kehrt die Reihenfolge um
    function setSortBy(key) {
        const next = Parse.nextSort(sortBy, sortReverse, key);
        Plasmoid.configuration.sortBy = next.sortBy;
        Plasmoid.configuration.sortReverse = next.reverse;
        refreshTop();
    }

    function toggleFans() {
        Plasmoid.configuration.fansCollapsed = !Plasmoid.configuration.fansCollapsed;
    }

    // Aufklappen liest sofort neu, Einklappen verwirft die Liste
    function toggleProcs() {
        Plasmoid.configuration.procsCollapsed = !Plasmoid.configuration.procsCollapsed;
        if (procsOpen) {
            procPrev = null;
            sample(true);
            quickSample.start();
        } else {
            topProcs = [];
            procPrev = null;
            procCur = null;
            pendingKill = null;
        }
    }

    // Balkenlänge relativ zum größten Wert der aktuellen Sortierung
    function shareOf(p) {
        if (sortBy === "mem") return topMaxMem > 0 ? p.mem / topMaxMem : 0;
        return topMaxCpu > 0 && p.cpu >= 0 ? p.cpu / topMaxCpu : 0;
    }

    function fetchCmdline(pid) {
        const id = parseInt(pid, 10);
        if (!(id > 0) || cmdlines[id] !== undefined) return;
        aux.run("tr '\\0' ' ' < /proc/" + id + "/cmdline 2>/dev/null", data => {
            const c = Object.assign({}, cmdlines);
            c[id] = (data["stdout"] || "").trim();
            cmdlines = c;
        });
    }

    function requestKill(pid, name) {
        killMessage = "";
        pendingKill = { pid: parseInt(pid, 10), name: name };
    }

    function cancelKill() {
        pendingKill = null;
    }

    function confirmKill() {
        if (!pendingKill || !(pendingKill.pid > 0)) return;
        const target = pendingKill;
        pendingKill = null;
        // LC_ALL=C: die Fehlermeldung wird unten ausgewertet und darf nicht übersetzt sein
        aux.run("LC_ALL=C kill -TERM " + target.pid, data => {
            const code = data["exit code"];
            killFailed = code !== 0;
            if (killFailed) {
                const err = (data["stderr"] || "").trim();
                if (err.indexOf("not permitted") >= 0) killMessage = i18n("Could not end “%1”: permission denied", target.name);
                else if (err) killMessage = i18n("Could not end “%1”: %2", target.name, err);
                else killMessage = i18n("Could not end “%1”", target.name);
            } else {
                killMessage = i18n("“%1” (PID %2) ended", target.name, String(target.pid));
            }
            clearKillMessage.restart();
            sample(true);
        });
    }

    // Sucht den power-profiles-daemon (neuer oder alter D-Bus-Name); ohne ihn wird nur der Governor angezeigt
    function probePower() {
        aux.run(powerProbeCommand, data => {
            const out = data["stdout"] || "";
            const profiles = Parse.parseProfiles(out);
            if (profiles.length > 0) {
                powerService = out.split(" ")[0];
                powerProfiles = profiles;
            }
            powerProbed = true;
            if (powerService !== "") queryPower();
            else sample();
        });
    }

    function queryPower() {
        if (powerService === "") return;
        const changes = powerChanges;
        aux.run("busctl --system --timeout=2 get-property " + powerTarget + " ActiveProfile", data => {
            if (changes !== powerChanges) return;
            const profile = Parse.parse(data["stdout"] || "").powerProfile;
            if (profile === "") return;
            powerProfile = profile;
            if (autoOn && autoPending === "") {
                // hat jemand anderes (z. B. Plasmas Energieverwaltung) das Profil gewählt, geht die Automatik aus
                if (autoApplied === "") autoApplied = profile;
                else if (profile !== autoApplied) {
                    Plasmoid.configuration.autoProfile = false;
                    notify(i18n("Automatic power profile turned off"),
                        i18n("The power profile was changed elsewhere to “%1”.", profileName(profile)), "dialog-information");
                }
            }
            refreshTooltip();
        });
    }

    // Auswahl von Hand: "auto" schaltet die Automatik ein, ein Profil schaltet sie aus
    function chooseProfile(choice) {
        if (choice === "auto") {
            Plasmoid.configuration.autoProfile = true;
            syncProfileMenu();
            return;
        }
        Plasmoid.configuration.autoProfile = false;
        setPowerProfile(choice);
    }

    function setPowerProfile(profile, fromAuto) {
        if (powerProfiles.indexOf(profile) < 0) return;
        if (fromAuto) autoPending = profile;
        aux.run("busctl --system set-property " + powerTarget + " ActiveProfile s " + profile, data => {
            const ok = data["exit code"] === 0;
            if (ok) {
                powerChanges++;
                powerProfile = profile;
            }
            if (fromAuto) {
                autoPending = "";
                if (ok) autoApplied = profile;
                // die Automatik versucht es still später noch einmal
                else autoRetryAt = Date.now() + 30000;
            } else if (!ok) notify(i18n("Could not switch the power profile"), (data["stderr"] || "").trim());
            syncProfileMenu();
            refreshTooltip();
        });
    }

    // Ein Schritt der Automatik pro Messung; schaltet nur, wenn sich ihre Wahl vom aktiven Profil unterscheidet
    function runAuto(now, dt, total, peak) {
        if (powerProfile === "") return;
        if (!autoState) autoState = Parse.autoInit(powerProfile);
        const r = Parse.autoStep(autoState, { time: now, dt: dt, total: total, peak: peak }, powerProfiles);
        autoState = r.state;
        autoReason = r.reason;
        if (r.profile !== powerProfile && autoPending === "" && now >= autoRetryAt) setPowerProfile(r.profile, true);
    }

    // ---------- Lüfter ----------

    function probeFans() {
        aux.run(Parse.fanProbeCommand, data => {
            fanProbe = Parse.parseFanProbe(data["stdout"] || "");
            if (fanAvailable) queryFans();
        });
    }

    // UIDs der drei Modi und den aktiven Modus abfragen
    function queryFans() {
        if (!fanAvailable || fanPending !== "") return;
        aux.run(Parse.coolerControlCommand("GET", "/modes"), data => {
            const modes = Parse.parseCoolerControl(data["stdout"]);
            if (fanSetError(modes)) return;
            fanUids = Parse.fanModeUids(modes.body);
            if (Object.keys(fanUids).length < Parse.fanModes.length) {
                fanError = "setup";
                return;
            }
            aux.run(Parse.coolerControlCommand("GET", "/modes-active"), active => {
                const r = Parse.parseCoolerControl(active["stdout"]);
                if (fanSetError(r) || fanPending !== "") return;
                const mode = Parse.activeFanMode(r.body, fanUids);
                fanActive = mode;
                if (fanAutoOn) {
                    // hat jemand anderes (z. B. die CoolerControl-Oberfläche) umgestellt, geht die Automatik aus
                    if (fanApplied === "") fanApplied = mode;
                    else if (mode !== fanApplied) {
                        Plasmoid.configuration.fanAuto = false;
                        notify(i18n("Automatic fan mode turned off"),
                            i18n("The fan mode was changed in CoolerControl."), "dialog-information");
                    }
                }
                refreshTooltip();
            });
        });
    }

    // true und fanError gesetzt, wenn die Antwort ein Fehler war
    function fanSetError(r) {
        fanError = r.error;
        fanHttp = r.status;
        return r.error !== "";
    }

    // Auswahl von Hand: "auto" schaltet die Automatik ein, ein Modus schaltet sie aus
    function chooseFanMode(choice) {
        if (choice === "auto") {
            Plasmoid.configuration.fanAuto = true;
            return;
        }
        Plasmoid.configuration.fanAuto = false;
        setFanMode(choice);
    }

    function setFanMode(mode, fromAuto) {
        if (Parse.fanModes.indexOf(mode) < 0 || fanPending !== "") return;
        const uid = fanUids[mode];
        if (!uid) {
            fanError = fanError || "setup";
            queryFans();
            return;
        }
        fanPending = mode;
        // die UID kommt von CoolerControl selbst; nur Zeichen einer UUID zulassen
        aux.run(Parse.coolerControlCommand("POST", "/modes-active/" + String(uid).replace(/[^0-9a-zA-Z-]/g, "")), data => {
            fanPending = "";
            const r = Parse.parseCoolerControl(data["stdout"]);
            const ok = !fanSetError(r);
            if (ok) fanActive = mode;
            if (fromAuto) {
                if (ok) fanApplied = mode;
                else fanRetryAt = Date.now() + 30000;
            } else if (!ok) notify(i18n("Could not switch the fan mode"), fanErrorText());
            refreshTooltip();
        });
    }

    // Ein Schritt der Lüfter-Automatik pro Messung; CPU-Temperatur aus dem Sensor von LightMon
    function runFanAuto(now, dt) {
        if (!fanAutoState) fanAutoState = Parse.fanAutoInit();
        const r = Parse.fanAutoStep(fanAutoState, {
            time: now, dt: dt, temp: temp, gpuBusy: fans.gpuBusy, kfd: fans.kfd, gpuAuto: fans.gpuAuto
        });
        fanAutoState = r.state;
        fanAutoReason = r.reason;
        if (r.mode !== fanActive && fanPending === "" && now >= fanRetryAt && Object.keys(fanUids).length > 0) setFanMode(r.mode, true);
    }

    function fanErrorText() {
        if (fanError === "token") return i18n("No CoolerControl access token – see README, section “Fans”.");
        if (fanError === "rejected") return i18n("CoolerControl rejected the access token. Create a new one.");
        if (fanError === "readonly") return i18n("The access token is read-only. Create one with write access.");
        if (fanError === "unreachable") return i18n("CoolerControl is not reachable.");
        if (fanError === "setup") return i18n("The fan modes are missing in CoolerControl. Run “tools/fans-setup.sh setup”.");
        if (fanError === "http") return i18n("CoolerControl error (HTTP %1)", String(fanHttp));
        return "";
    }

    function fanModeName(mode) {
        if (mode === "quiet") return i18n("Quiet");
        if (mode === "normal") return i18n("Normal");
        if (mode === "cool") return i18n("Cool");
        if (mode === "auto") return i18n("Automatic");
        return mode;
    }

    function fanModeIcon(mode) {
        if (mode === "quiet") return "audio-volume-low-symbolic";
        if (mode === "cool") return "temperature-cold-symbolic";
        if (mode === "auto") return "automated-tasks-symbolic";
        return "temperature-normal-symbolic";
    }

    function fanReasonText(reason) {
        if (!reason) return "";
        if (reason.code === "gpu") return i18n("%1 computing, GPU %2 %", reason.name, String(reason.value));
        if (reason.code === "cpu") return i18n("CPU %1 °C for a minute", String(reason.value));
        if (reason.code === "hold") return i18n("hold %1 s", String(reason.value));
        return i18n("CPU %1 °C", String(reason.value));
    }

    // "Automatik → Kühl (ollama rechnet, GPU 96 %)" bzw. nur der Name des Modus
    function fanStatus(withReason) {
        const name = fanActive !== "" ? fanModeName(fanActive) : "–";
        if (!fanAutoOn) return name;
        const text = i18n("Automatic → %1", name);
        const why = fanReasonText(fanAutoReason);
        return withReason && why !== "" ? text + " (" + why + ")" : text;
    }

    function rpmText(rpm) {
        return isNaN(rpm) ? "–" : i18n("%1 rpm", String(Math.round(rpm)));
    }

    // Kurzer Grund für die Wahl der Automatik
    function autoReasonText(reason) {
        if (!reason) return "";
        if (reason.code === "load") return i18n("CPU %1 %", String(reason.value));
        if (reason.code === "core") return i18n("one core at %1 %", String(reason.value));
        if (reason.code === "hold") return i18n("hold %1 s", String(reason.value));
        return i18n("no load");
    }

    // "Automatik → Leistung (CPU 63 %)" bzw. nur der Name des Profils
    function profileStatus(withReason) {
        if (!autoOn) return profileName(powerProfile);
        const text = i18n("Automatic → %1", profileName(powerProfile));
        const why = autoReasonText(autoReason);
        return withReason && why !== "" ? text + " (" + why + ")" : text;
    }

    function profileIconFor(profile) {
        if (profile === "auto") return "automated-tasks-symbolic";
        return Qt.resolvedUrl("../icons/" + profile + "-symbolic.svg");
    }

    function profileColor(profile) {
        if (profile === "power-saver") return Kirigami.Theme.positiveTextColor;
        if (profile === "performance") return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.textColor;
    }

    // Klick aufs Symbol: reihum Automatik → Energiesparen → Ausgewogen → Leistung
    function nextPowerProfile() {
        chooseProfile(Parse.nextProfileChoice(autoOn ? "auto" : powerProfile, powerProfiles));
    }

    function profileName(profile) {
        if (profile === "power-saver") return i18n("Power saver");
        if (profile === "balanced") return i18n("Balanced");
        if (profile === "performance") return i18n("Performance");
        if (profile === "auto") return i18n("Automatic");
        return profile;
    }

    // Markiert das aktive Profil im Rechtsklick-Menü, auch nach einem fehlgeschlagenen Wechsel
    function syncProfileMenu() {
        for (const action of [saverAction, balancedAction, performanceAction]) {
            action.checked = !autoOn && action.profile === powerProfile;
        }
        autoAction.checked = autoOn;
    }

    function shellQuote(text) {
        return "'" + text.replace(/'/g, "'\\''") + "'";
    }

    function notify(summary, body, icon) {
        aux.run("busctl --user -- call org.freedesktop.Notifications /org/freedesktop/Notifications"
            + " org.freedesktop.Notifications Notify 'susssasa{sv}i' LightMon 0 " + (icon || "dialog-error") + " "
            + shellQuote(summary) + " " + shellQuote(body) + " 0 0 -1", null);
    }

    function launchMonitor() {
        aux.run("setsid plasma-systemmonitor >/dev/null 2>&1 &", null);
    }

    function levelColor(pct) {
        if (pct >= 90) return Kirigami.Theme.negativeTextColor;
        if (pct >= 70) return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.highlightColor;
    }

    function tempColor(t) {
        if (t >= 90) return Kirigami.Theme.negativeTextColor;
        if (t >= 75) return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.textColor;
    }

    function tooltipText() {
        const rows = [];
        rows.push(["CPU", cpu.toFixed(0) + " %"]);
        if (load) rows.push([i18n("Load"), load[0].toFixed(2) + " / " + load[1].toFixed(2) + " / " + load[2].toFixed(2)]);
        rows.push(["RAM", Parse.formatBytes(memUsedKb * 1024) + " / " + Parse.formatBytes(memTotalKb * 1024)
            + " (" + mem.toFixed(0) + " %)"]);
        if (swapTotalKb > 0) rows.push([i18n("Swap"), Parse.formatBytes(swapUsedKb * 1024) + " / " + Parse.formatBytes(swapTotalKb * 1024)]);
        if (!isNaN(temp)) rows.push([i18n("Temperature"), temp.toFixed(0) + " °C"]);
        rows.push([i18n("Network"), "↓ " + Parse.formatRate(rxRate) + "  ↑ " + Parse.formatRate(txRate)]);
        if (!isNaN(watts)) rows.push([i18n("Power draw"), watts.toFixed(1) + " W"]);
        if (powerProfile) rows.push([i18n("Power profile"), profileStatus(true)]);
        else if (governor) rows.push([i18n("CPU governor"), governor]);
        if (fanAvailable && fans) {
            rows.push([i18n("Fans"), fanStatus(true) + " · " + i18n("CPU fan") + " " + rpmText(fans.cpuRpm)
                + " · " + i18n("Case fans") + " " + rpmText(Parse.average(fans.caseRpm))]);
        }
        let html = "<table>";
        for (const row of rows) {
            html += "<tr><td><b>" + row[0] + "</b>&nbsp;&nbsp;</td><td>" + row[1] + "</td></tr>";
        }
        return html + "</table><br><i>" + i18n("Click to show top processes")
            + (profileIcon !== "" ? "<br>" + i18n("Click the symbol to switch the power profile") : "") + "</i>";
    }

    component Metric: RowLayout {
        property string label
        property real value: 0
        readonly property bool wanted: true
        spacing: Math.round(Kirigami.Units.smallSpacing / 2)

        Rectangle {
            visible: Plasmoid.configuration.showBars || Plasmoid.configuration.compact
            Layout.preferredWidth: Math.max(3, Math.round(Kirigami.Units.smallSpacing * 1.2))
            Layout.preferredHeight: Math.round(valueText.implicitHeight * 0.9)
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.15)
            radius: 1

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: parent.height * Math.min(1, value / 100)
                color: root.levelColor(value)
                radius: 1
            }
        }
        PlasmaComponents3.Label {
            id: valueText
            visible: !Plasmoid.configuration.compact
            text: label + " " + Math.round(value) + "%"
            Layout.minimumWidth: metrics.width
            font: Kirigami.Theme.smallFont
            TextMetrics {
                id: metrics
                font: valueText.font
                text: label + " 100%"
            }
        }
    }

    // Text mit festem Platz für den längsten Wert, damit das Panel nicht bei jeder Messung die Breite ändert
    component PanelText: Item {
        property alias text: panelLabel.text
        property alias color: panelLabel.color
        property string widest
        property bool wanted: true
        implicitWidth: root.vertical ? panelLabel.implicitWidth : Math.max(panelLabel.implicitWidth, Math.ceil(widestMetrics.width))
        implicitHeight: panelLabel.implicitHeight

        PlasmaComponents3.Label {
            id: panelLabel
            anchors.verticalCenter: parent.verticalCenter
            font: Kirigami.Theme.smallFont
        }
        TextMetrics {
            id: widestMetrics
            font: panelLabel.font
            text: widest
        }
    }

    compactRepresentation: MouseArea {
        id: compact
        hoverEnabled: true
        onContainsMouseChanged: root.hovered = containsMouse
        Layout.minimumWidth: root.vertical ? -1 : grid.implicitWidth + Kirigami.Units.smallSpacing * 2
        Layout.minimumHeight: root.vertical ? grid.implicitHeight + Kirigami.Units.smallSpacing * 2 : -1
        Layout.preferredWidth: Layout.minimumWidth
        Layout.preferredHeight: Layout.minimumHeight

        onClicked: root.expanded = !root.expanded

        readonly property var parts: ({
            power: powerPart, cpu: cpuPart, mem: memPart, temp: tempPart, net: netPart, watts: wattsPart
        })

        Component {
            id: cpuPart
            Metric { label: "CPU"; value: root.cpu }
        }
        Component {
            id: memPart
            Metric { label: "RAM"; value: root.mem }
        }
        Component {
            id: tempPart
            PanelText {
                // nur ausblenden, wenn es gar keinen Sensor gibt; bis zur ersten Messung ein Platzhalter
                wanted: !root.probed || root.tempFile !== ""
                text: isNaN(root.temp) ? "–°" : Math.round(root.temp) + "°"
                widest: "100°"
                color: root.tempColor(root.temp)
            }
        }
        Component {
            id: netPart
            PanelText {
                text: "↓" + Parse.formatRate(root.rxRate) + (root.vertical ? "\n" : " ") + "↑" + Parse.formatRate(root.txRate)
                widest: "↓999.9 MiB/s ↑999.9 MiB/s"
            }
        }
        Component {
            id: wattsPart
            PanelText {
                wanted: !isNaN(root.watts)
                text: root.watts.toFixed(1) + " W"
                widest: "99.9 W"
            }
        }
        // Aktives Energieprofil, ohne power-profiles-daemon der Name des CPU-Governors
        Component {
            id: powerPart
            Item {
                id: power
                // Ohne power-profiles-daemon steht der Governor als Text da, sonst das Symbol. Bis das Profil
                // bekannt ist, hält ein leeres Symbol den Platz frei, damit das Panel nicht die Breite ändert
                readonly property bool textMode: root.powerProbed && root.powerService === ""
                readonly property bool hasIcon: !textMode
                readonly property bool wanted: true
                implicitWidth: textMode ? Math.ceil(governorMetrics.width) : powerIcon.width
                implicitHeight: powerLabel.implicitHeight

                TextMetrics {
                    id: governorMetrics
                    font: powerLabel.font
                    text: "conservative"
                }
                PlasmaComponents3.Label {
                    id: powerLabel
                    visible: power.textMode
                    text: root.governor || "–"
                    font: Kirigami.Theme.smallFont
                }
                Kirigami.Icon {
                    id: powerIcon
                    visible: power.hasIcon
                    source: root.profileIcon
                    isMask: true
                    color: root.profileColor(root.powerProfile)
                    width: Math.round(powerLabel.implicitHeight)
                    height: width

                    // kleines "A" unten rechts: die Automatik hat dieses Profil gewählt
                    PlasmaComponents3.Label {
                        visible: root.autoOn
                        text: "A"
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.rightMargin: -Math.round(width / 2)
                        anchors.bottomMargin: -Math.round(height / 4)
                        font.pixelSize: Math.max(7, Math.round(parent.height * 0.5))
                        font.weight: Font.Bold
                        color: Kirigami.Theme.highlightColor
                    }

                    // Klickfläche größer als das Symbol: bis zum Nachbarn und über die ganze Panelhöhe bzw. -breite
                    MouseArea {
                        anchors.centerIn: parent
                        width: root.vertical ? compact.width : parent.width + Kirigami.Units.smallSpacing * 2
                        height: root.vertical ? parent.height + Kirigami.Units.smallSpacing : compact.height
                        enabled: root.profileIcon !== ""
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.nextPowerProfile()
                    }
                }
            }
        }

        GridLayout {
            id: grid
            anchors.centerIn: parent
            flow: root.vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
            rows: root.vertical ? -1 : 1
            columns: root.vertical ? 1 : -1
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            Repeater {
                model: root.panelKeys
                delegate: Loader {
                    required property string modelData
                    sourceComponent: compact.parts[modelData]
                    visible: item !== null && item.wanted
                    Layout.alignment: Qt.AlignCenter
                }
            }
        }
    }
}
