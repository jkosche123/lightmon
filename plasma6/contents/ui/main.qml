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

    property string tempFile: ""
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

    readonly property string statCommand: "cat /proc/stat /proc/meminfo /proc/loadavg /proc/net/dev"
        + (tempFile !== "" ? " " + tempFile : "")

    // Sucht einmalig die Datei mit der CPU-Package-Temperatur (hwmon-Nummern ändern sich beim Booten)
    readonly property string probeCommand: "for h in /sys/class/hwmon/hwmon*; do "
        + "case \"$(cat $h/name 2>/dev/null)\" in coretemp|k10temp|zenpower) echo $h/temp1_input; exit;; esac; done; "
        + "for z in /sys/class/thermal/thermal_zone*; do "
        + "[ \"$(cat $z/type 2>/dev/null)\" = x86_pkg_temp ] && { echo $z/temp; exit; }; done; true"

    preferredRepresentation: compactRepresentation
    // Plasma 6 erzeugt die Kompaktansicht nur, wenn auch eine Vollansicht definiert ist
    fullRepresentation: PlasmaComponents3.Label {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 14
        padding: Kirigami.Units.largeSpacing
        textFormat: Text.RichText
        text: root.tooltipText()
    }
    toolTipMainText: "Systemauslastung"
    toolTipTextFormat: Text.RichText
    toolTipSubText: tooltipText()

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            const out = data["stdout"] || "";
            if (sourceName === root.probeCommand) {
                root.tempFile = out.trim();
                poll.start();
                root.sample();
            } else if (sourceName === root.statCommand) {
                root.update(out);
            }
            disconnectSource(sourceName);
        }
    }

    P5Support.DataSource {
        id: launcher
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => disconnectSource(sourceName)
    }

    Timer {
        id: poll
        interval: root.intervalMs
        repeat: true
        onTriggered: root.sample()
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
        prev = cur;
        prevTime = now;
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
        if (load) rows.push(["Load", load[0].toFixed(2) + " / " + load[1].toFixed(2) + " / " + load[2].toFixed(2)]);
        rows.push(["RAM", Parse.formatBytes(memUsedKb * 1024) + " / " + Parse.formatBytes(memTotalKb * 1024)
            + " (" + mem.toFixed(0) + " %)"]);
        if (swapTotalKb > 0) rows.push(["Swap", Parse.formatBytes(swapUsedKb * 1024) + " / " + Parse.formatBytes(swapTotalKb * 1024)]);
        if (!isNaN(temp)) rows.push(["Temperatur", temp.toFixed(0) + " °C"]);
        rows.push(["Netz", "↓ " + Parse.formatRate(rxRate) + "  ↑ " + Parse.formatRate(txRate)]);
        let html = "<table>";
        for (const row of rows) {
            html += "<tr><td><b>" + row[0] + "</b>&nbsp;&nbsp;</td><td>" + row[1] + "</td></tr>";
        }
        return html + "</table><br><i>Klick öffnet die Systemüberwachung</i>";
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

        onClicked: launcher.connectSource("setsid plasma-systemmonitor >/dev/null 2>&1 &")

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
