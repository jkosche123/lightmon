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

    property string tempFile: ""
    property int pageSize: 4096
    property var prev: null
    property double prevTime: 0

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

    // Prozessliste – wird nur gelesen, solange das Popup offen ist
    property string sortBy: "cpu"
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
        + (expanded ? "; cat /proc/[0-9]*/stat 2>/dev/null" : "")

    // Einmalig: Datei mit der CPU-Package-Temperatur (hwmon-Nummern ändern sich beim Booten) und Seitengröße
    readonly property string probeCommand: "T=; for h in /sys/class/hwmon/hwmon*; do "
        + "case \"$(cat $h/name 2>/dev/null)\" in coretemp|k10temp|zenpower) T=$h/temp1_input; break;; esac; done; "
        + "if [ -z \"$T\" ]; then for z in /sys/class/thermal/thermal_zone*; do "
        + "[ \"$(cat $z/type 2>/dev/null)\" = x86_pkg_temp ] && { T=$z/temp; break; }; done; fi; "
        + "echo \"$T\"; getconf PAGESIZE"

    preferredRepresentation: compactRepresentation
    fullRepresentation: FullView {
        lm: root
    }
    toolTipMainText: i18n("System usage")
    toolTipTextFormat: Text.RichText
    toolTipSubText: tooltipText()

    onExpandedChanged: {
        if (root.expanded) {
            sample();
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
                poll.start();
                root.sample();
            } else if (sourceName === root.statCommand) {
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
        onTriggered: root.sample()
    }

    Timer {
        id: clearKillMessage
        interval: 5000
        onTriggered: root.killMessage = ""
    }

    Component.onCompleted: exec.connectSource(probeCommand)

    function sample() {
        exec.connectSource(statCommand);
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
        if (prev && now > prevTime) {
            const dt = (now - prevTime) / 1000;
            rxRate = Math.max(0, (cur.netRx - prev.netRx) / dt);
            txRate = Math.max(0, (cur.netTx - prev.netTx) / dt);
        }
        if (expanded && cur.procs) {
            procPrev = procCur;
            procCur = cur;
            refreshTop();
        }
        prev = cur;
        prevTime = now;
    }

    function refreshTop() {
        if (!procCur) return;
        const list = Parse.topProcesses(procPrev, procCur, sortBy, topCount, pageSize);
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

    function setSortBy(key) {
        sortBy = key;
        refreshTop();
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
            sample();
        });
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
        let html = "<table>";
        for (const row of rows) {
            html += "<tr><td><b>" + row[0] + "</b>&nbsp;&nbsp;</td><td>" + row[1] + "</td></tr>";
        }
        return html + "</table><br><i>" + i18n("Click to show top processes") + "</i>";
    }

    component Metric: RowLayout {
        property string label
        property real value: 0
        spacing: Math.round(Kirigami.Units.smallSpacing / 2)

        Rectangle {
            visible: Plasmoid.configuration.showBars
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

    compactRepresentation: MouseArea {
        Layout.minimumWidth: root.vertical ? -1 : grid.implicitWidth + Kirigami.Units.smallSpacing * 2
        Layout.minimumHeight: root.vertical ? grid.implicitHeight + Kirigami.Units.smallSpacing * 2 : -1
        Layout.preferredWidth: Layout.minimumWidth
        Layout.preferredHeight: Layout.minimumHeight

        onClicked: root.expanded = !root.expanded

        GridLayout {
            id: grid
            anchors.centerIn: parent
            flow: root.vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
            rows: root.vertical ? -1 : 1
            columns: root.vertical ? 1 : -1
            columnSpacing: Kirigami.Units.smallSpacing * 2
            rowSpacing: Kirigami.Units.smallSpacing

            Metric { label: "CPU"; value: root.cpu }
            Metric { label: "RAM"; value: root.mem }

            PlasmaComponents3.Label {
                visible: Plasmoid.configuration.showTemp && !isNaN(root.temp)
                text: Math.round(root.temp) + "°"
                color: root.tempColor(root.temp)
                font: Kirigami.Theme.smallFont
            }
            PlasmaComponents3.Label {
                visible: Plasmoid.configuration.showNet
                text: "↓" + Parse.formatRate(root.rxRate) + " ↑" + Parse.formatRate(root.txRate)
                font: Kirigami.Theme.smallFont
            }
        }
    }
}
