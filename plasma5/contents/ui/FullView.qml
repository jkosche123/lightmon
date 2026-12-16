import QtQuick 2.15
import QtQuick.Layouts 1.15
import org.kde.plasma.components 3.0 as PlasmaComponents3
import org.kde.kirigami 2.20 as Kirigami
import "../code/parse.js" as Parse

// Popup: Kennzahlen, Top-10-Prozesse, Kill mit Bestätigung
ColumnLayout {
    id: view

    required property var lm

    // Eigene kleine Schriftgröße: Kirigami.Theme.smallFont liefert unter Plasma 6 je nach Stelle
    // unterschiedliche Werte (Kopfzeile 9 pt, Zeilen 7 pt), die Standardschrift ist überall gleich
    readonly property real smallPointSize: Kirigami.Theme.defaultFont.pointSize * 0.9

    readonly property real pidWidth: pidMetrics.width + Kirigami.Units.smallSpacing
    readonly property real cpuWidth: cpuMetrics.width + Kirigami.Units.smallSpacing
    readonly property real memWidth: memMetrics.width + Kirigami.Units.smallSpacing

    Layout.minimumWidth: Kirigami.Units.gridUnit * 24
    Layout.preferredWidth: Kirigami.Units.gridUnit * 24
    Layout.minimumHeight: implicitHeight
    Layout.preferredHeight: implicitHeight
    spacing: Kirigami.Units.smallSpacing

    TextMetrics { id: pidMetrics; font.pointSize: view.smallPointSize; text: "4194304" }
    TextMetrics { id: cpuMetrics; font.pointSize: view.smallPointSize; text: "100.0 %" }
    TextMetrics { id: memMetrics; font.pointSize: view.smallPointSize; text: "999.9 MiB" }

    // Verlauf der letzten Minute als Linie
    component Spark: Canvas {
        property var points: []
        property color lineColor: Kirigami.Theme.highlightColor
        onPointsChanged: requestPaint()
        onLineColorChanged: requestPaint()
        onPaint: view.drawSpark(getContext("2d"), width, height, points, lineColor)
    }

    // Eigene Funktion, weil Qt 5 im onPaint einer Inline-Komponente keine const-Variablen annimmt
    function drawSpark(ctx, width, height, points, color) {
        ctx.clearRect(0, 0, width, height);
        if (points.length < 2) return;
        ctx.strokeStyle = color;
        ctx.lineWidth = 1.5;
        ctx.lineJoin = "round";
        ctx.beginPath();
        // 1 px Rand, damit die Linie oben und unten nicht abgeschnitten wird
        for (const p of points) ctx.lineTo(p.x * width, 1 + (1 - p.y) * (height - 2));
        ctx.stroke();
    }

    function spark(history, bottom, top) {
        return Parse.sparkline(history, history.length ? history[history.length - 1].time : 0, lm.historySpan, bottom, top);
    }

    component Tile: Rectangle {
        property string title
        property string value
        property string sub
        property alias points: sparkCanvas.points
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        implicitHeight: tileCol.implicitHeight + Kirigami.Units.smallSpacing * 2
        radius: 3
        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)

        ColumnLayout {
            id: tileCol
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: 0
            PlasmaComponents3.Label {
                text: title
                font.pointSize: view.smallPointSize
                opacity: 0.7
            }
            PlasmaComponents3.Label {
                text: value
                font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.3
                font.weight: Font.DemiBold
            }
            PlasmaComponents3.Label {
                text: sub
                font.pointSize: view.smallPointSize
                opacity: 0.7
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            Spark {
                id: sparkCanvas
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                Layout.preferredHeight: Math.round(Kirigami.Units.gridUnit * 1.2)
            }
        }
    }

    component SortHeader: PlasmaComponents3.Label {
        property string key
        property string title
        readonly property bool active: view.lm.sortBy === key
        text: title + (active ? " ▾" : "")
        font.pointSize: view.smallPointSize
        color: active ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
        horizontalAlignment: Text.AlignRight
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: view.lm.setSortBy(parent.key)
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        Tile {
            title: "CPU"
            value: Math.round(view.lm.cpu) + " %"
            sub: view.lm.load ? i18n("Load %1", view.lm.load[0].toFixed(2)) : ""
            points: view.spark(view.lm.cpuHistory, 0, 100)
        }
        Tile {
            title: "RAM"
            value: Math.round(view.lm.mem) + " %"
            sub: Parse.formatBytes(view.lm.memUsedKb * 1024) + " / " + Parse.formatBytes(view.lm.memTotalKb * 1024)
            points: view.spark(view.lm.memHistory, 0, 100)
        }
        Tile {
            title: i18n("Temperature")
            value: isNaN(view.lm.temp) ? "–" : Math.round(view.lm.temp) + "°"
            sub: view.lm.swapTotalKb > 0 ? i18n("Swap %1", Parse.formatBytes(view.lm.swapUsedKb * 1024)) : ""
            points: view.spark(view.lm.tempHistory, 30, 100)
        }
        Tile {
            title: i18n("Network")
            value: "↓ " + Parse.formatRate(view.lm.rxRate)
            sub: "↑ " + Parse.formatRate(view.lm.txRate)
            // mindestens 100 KiB/s als Skala, damit Grundrauschen flach bleibt
            points: view.spark(view.lm.netHistory, 0, 102400)
        }
    }

    // Umschalter für das Energieprofil
    PlasmaComponents3.Label {
        visible: profileSwitch.visible
        text: i18n("Power profile")
        font.pointSize: view.smallPointSize
        opacity: 0.7
    }
    RowLayout {
        id: profileSwitch
        visible: view.lm.powerProfiles.length > 0
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        Repeater {
            model: view.lm.powerProfiles

            delegate: Rectangle {
                id: segment
                required property string modelData
                readonly property bool active: modelData === view.lm.powerProfile
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: segmentRow.implicitHeight + Kirigami.Units.smallSpacing * 2
                radius: 3
                color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b,
                    active ? 0.2 : segmentMouse.containsMouse ? 0.1 : 0)
                border.width: 1
                border.color: active ? Kirigami.Theme.highlightColor
                    : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.2)

                RowLayout {
                    id: segmentRow
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, parent.width - Kirigami.Units.smallSpacing * 2)
                    spacing: Kirigami.Units.smallSpacing
                    Kirigami.Icon {
                        source: view.lm.profileIconFor(segment.modelData)
                        isMask: true
                        color: view.lm.profileColor(segment.modelData)
                        Layout.preferredWidth: Math.round(segmentLabel.implicitHeight)
                        Layout.preferredHeight: Layout.preferredWidth
                    }
                    PlasmaComponents3.Label {
                        id: segmentLabel
                        text: view.lm.profileName(segment.modelData)
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: segmentMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.lm.setPowerProfile(segment.modelData)
                }
            }
        }
    }

    // Kopfzeile der Prozessliste
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        Layout.leftMargin: Kirigami.Units.smallSpacing
        Layout.rightMargin: Kirigami.Units.smallSpacing
        spacing: Kirigami.Units.smallSpacing

        PlasmaComponents3.Label {
            text: "PID"
            font.pointSize: view.smallPointSize
            Layout.preferredWidth: view.pidWidth
        }
        PlasmaComponents3.Label {
            text: i18n("Process")
            font.pointSize: view.smallPointSize
            Layout.fillWidth: true
        }
        SortHeader { key: "cpu"; title: "CPU"; Layout.preferredWidth: view.cpuWidth }
        SortHeader { key: "mem"; title: "RAM"; Layout.preferredWidth: view.memWidth }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.15)

        // Hilfsfeld für die Zwischenablage (QML hat keine eigene Clipboard-API). Es hängt an der
        // Trennlinie, damit es keinen Platz im Layout belegt
        TextEdit {
            id: clipboardHelper
            width: 1
            height: 1
            opacity: 0
            function copyText(text) {
                clipboardHelper.text = text;
                clipboardHelper.selectAll();
                clipboardHelper.copy();
            }
        }
    }

    PlasmaComponents3.Label {
        visible: view.lm.topProcs.length === 0
        text: i18n("Reading processes…")
        opacity: 0.7
        Layout.alignment: Qt.AlignHCenter
        Layout.margins: Kirigami.Units.largeSpacing
    }

    // Feste Zeilen, die nur aktualisiert werden – sonst baut der Repeater alle 2 s neu auf
    // und Hover, Tooltip und Kontextmenü gehen verloren
    ListModel {
        id: procModel
    }

    Connections {
        target: view.lm
        function onTopProcsChanged() {
            view.syncModel();
        }
    }

    Component.onCompleted: syncModel()

    function syncModel() {
        const list = view.lm.topProcs;
        for (let i = 0; i < list.length; i++) {
            const entry = {
                pid: list[i].pid,
                name: list[i].name,
                cpu: isNaN(list[i].cpu) ? -1 : list[i].cpu,
                mem: list[i].mem
            };
            if (i < procModel.count) {
                procModel.set(i, entry);
            } else {
                procModel.append(entry);
            }
        }
        if (procModel.count > list.length) {
            procModel.remove(list.length, procModel.count - list.length);
        }
    }

    PlasmaComponents3.Menu {
        id: rowMenu
        property int pid: 0
        property string procName: ""

        PlasmaComponents3.MenuItem {
            // PID als Text übergeben: i18n() würde Zahlen mit Tausenderpunkt formatieren
            text: i18n("Copy PID %1", String(rowMenu.pid))
            icon.name: "edit-copy"
            onTriggered: clipboardHelper.copyText(String(rowMenu.pid))
        }
        PlasmaComponents3.MenuItem {
            text: i18n("End…")
            icon.name: "process-stop"
            onTriggered: view.lm.requestKill(rowMenu.pid, rowMenu.procName)
        }
    }

    Repeater {
        model: procModel

        delegate: Item {
            id: row
            required property int pid
            required property string name
            required property real cpu
            required property real mem
            readonly property string cmdline: view.lm.cmdlines[pid] || ""
            Layout.fillWidth: true
            implicitHeight: rowLayout.implicitHeight + Kirigami.Units.smallSpacing

            Rectangle {
                anchors.fill: parent
                radius: 3
                color: Kirigami.Theme.highlightColor
                opacity: rowMouse.containsMouse ? 0.15 : 0
            }

            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onContainsMouseChanged: {
                    if (containsMouse) view.lm.fetchCmdline(row.pid);
                }
                onClicked: {
                    if (mouse.button === Qt.RightButton) {
                        rowMenu.pid = row.pid;
                        rowMenu.procName = row.name;
                        rowMenu.popup();
                    }
                }
            }

            PlasmaComponents3.ToolTip {
                text: row.cmdline
                visible: rowMouse.containsMouse && row.cmdline !== ""
                delay: Kirigami.Units.toolTipDelay
            }

            RowLayout {
                id: rowLayout
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Kirigami.Units.smallSpacing
                anchors.rightMargin: Kirigami.Units.smallSpacing
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Label {
                    text: row.pid
                    font.pointSize: view.smallPointSize
                    opacity: 0.7
                    Layout.preferredWidth: view.pidWidth
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    PlasmaComponents3.Label {
                        text: row.name
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 3
                        radius: 1
                        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.1)
                        Rectangle {
                            height: parent.height
                            radius: 1
                            width: parent.width * view.lm.shareOf({ cpu: row.cpu, mem: row.mem })
                            color: Kirigami.Theme.highlightColor
                        }
                    }
                }
                PlasmaComponents3.Label {
                    text: row.cpu < 0 ? "…" : row.cpu.toFixed(1) + " %"
                    font.pointSize: view.smallPointSize
                    horizontalAlignment: Text.AlignRight
                    Layout.preferredWidth: view.cpuWidth
                }
                PlasmaComponents3.Label {
                    text: Parse.formatBytes(row.mem)
                    font.pointSize: view.smallPointSize
                    horizontalAlignment: Text.AlignRight
                    Layout.preferredWidth: view.memWidth
                }
            }
        }
    }

    // Bestätigung vor dem Beenden
    Rectangle {
        visible: view.lm.pendingKill !== null
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        implicitHeight: confirmRow.implicitHeight + Kirigami.Units.smallSpacing * 2
        radius: 3
        color: Qt.rgba(Kirigami.Theme.negativeTextColor.r, Kirigami.Theme.negativeTextColor.g, Kirigami.Theme.negativeTextColor.b, 0.15)

        RowLayout {
            id: confirmRow
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents3.Label {
                text: view.lm.pendingKill
                    ? i18n("End “%1” (PID %2)?", view.lm.pendingKill.name, String(view.lm.pendingKill.pid))
                    : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            PlasmaComponents3.Button {
                text: i18n("End")
                icon.name: "process-stop"
                onClicked: view.lm.confirmKill()
            }
            PlasmaComponents3.Button {
                text: i18n("Cancel")
                onClicked: view.lm.cancelKill()
            }
        }
    }

    PlasmaComponents3.Label {
        visible: view.lm.killMessage !== ""
        text: view.lm.killMessage
        textFormat: Text.PlainText
        color: view.lm.killFailed ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.positiveTextColor
        wrapMode: Text.Wrap
        Layout.fillWidth: true
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing

        PlasmaComponents3.Label {
            text: i18n("Right-click a row: copy PID / end process")
            font.pointSize: view.smallPointSize
            opacity: 0.7
            elide: Text.ElideRight
            Layout.fillWidth: true
        }
        PlasmaComponents3.Button {
            text: i18n("System Monitor")
            icon.name: "utilities-system-monitor"
            onClicked: view.lm.launchMonitor()
        }
    }
}
