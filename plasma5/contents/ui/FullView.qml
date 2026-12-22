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
        // das Popup bleibt nach dem Schließen geladen; dann nichts zeichnen
        if (!lm.expanded) return [];
        return Parse.sparkline(history, history.length ? history[history.length - 1].time : 0, lm.historySpan, bottom, top);
    }

    component Tile: Rectangle {
        id: tile
        property string title
        property string value
        property string sub
        // längster möglicher Wert: die Schrift wird einmal passend verkleinert und springt danach nicht
        property string widest
        property var points: []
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
                font.pointSize: valueMetrics.font.pointSize * Math.min(1, tileCol.width / Math.max(1, valueMetrics.width + 2))
                font.weight: Font.DemiBold
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                Layout.fillWidth: true
                Layout.preferredHeight: Math.ceil(valueMetrics.height)
                TextMetrics {
                    id: valueMetrics
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 1.3
                    font.weight: Font.DemiBold
                    text: widest
                }
            }
            PlasmaComponents3.Label {
                text: sub
                font.pointSize: view.smallPointSize
                opacity: 0.7
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            Spark {
                points: tile.points
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.smallSpacing
                Layout.preferredHeight: Math.round(Kirigami.Units.gridUnit * 1.2)
            }
        }
    }

    // Spaltenüberschrift; Klick sortiert, ein zweiter Klick kehrt die Reihenfolge um
    component SortHeader: PlasmaComponents3.Label {
        property string key
        property string title
        readonly property bool active: view.lm.sortBy === key
        text: title + (active ? " " + Parse.sortArrow(key, view.lm.sortReverse) : "")
        font.pointSize: view.smallPointSize
        color: active ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor
        horizontalAlignment: Text.AlignRight
        elide: Text.ElideRight
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: view.lm.setSortBy(parent.key)
        }
    }

    // Überschrift eines Abschnitts zum Ein- und Ausklappen
    component SectionHeader: Item {
        id: section
        property string title
        property bool open: true
        signal toggled()
        Layout.fillWidth: true
        implicitHeight: sectionRow.implicitHeight
        RowLayout {
            id: sectionRow
            anchors.fill: parent
            spacing: Kirigami.Units.smallSpacing
            opacity: sectionMouse.containsMouse ? 1 : 0.7
            Kirigami.Icon {
                source: section.open ? "go-down-symbolic" : "go-next-symbolic"
                Layout.preferredWidth: Math.round(sectionLabel.implicitHeight)
                Layout.preferredHeight: Layout.preferredWidth
            }
            PlasmaComponents3.Label {
                id: sectionLabel
                text: section.title
                font.pointSize: view.smallPointSize
                Layout.fillWidth: true
            }
        }
        MouseArea {
            id: sectionMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: section.toggled()
        }
    }

    // Kacheln in der eingestellten Reihenfolge, ab fünf in zwei Zeilen
    readonly property var tileKeys: lm.popupKeys.filter(key => key !== "power" && key !== "procs" && key !== "fans"
        && (key !== "watts" || lm.batteryFiles !== ""))

    function tileTitle(key) {
        if (key === "temp") return i18n("Temperature");
        if (key === "net") return i18n("Network");
        if (key === "watts") return i18n("Power draw");
        return key === "cpu" ? "CPU" : "RAM";
    }

    function tileValue(key) {
        if (key === "cpu") return Math.round(lm.cpu) + " %";
        if (key === "mem") return Math.round(lm.mem) + " %";
        if (key === "temp") return isNaN(lm.temp) ? "–" : Math.round(lm.temp) + "°";
        if (key === "net") return "↓ " + Parse.formatRate(lm.rxRate);
        return isNaN(lm.watts) ? "–" : lm.watts.toFixed(1) + " W";
    }

    function tileSub(key) {
        if (key === "cpu") return lm.load ? i18n("Load %1", lm.load[0].toFixed(2)) : "";
        if (key === "mem") return Parse.formatBytes(lm.memUsedKb * 1024) + " / " + Parse.formatBytes(lm.memTotalKb * 1024);
        if (key === "temp") return lm.swapTotalKb > 0 ? i18n("Swap %1", Parse.formatBytes(lm.swapUsedKb * 1024)) : "";
        return key === "net" ? "↑ " + Parse.formatRate(lm.txRate) : "";
    }

    function tilePoints(key) {
        if (key === "cpu") return spark(lm.cpuHistory, 0, 100);
        if (key === "mem") return spark(lm.memHistory, 0, 100);
        if (key === "temp") return spark(lm.tempHistory, 30, 100);
        // mindestens 100 KiB/s als Skala, damit Grundrauschen flach bleibt
        if (key === "net") return spark(lm.netHistory, 0, 102400);
        return spark(lm.wattsHistory, 0, 20);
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

    // Prozessliste und übrige Kennzahlen als zwei Blöcke; die Einstellung „Prozessliste oben/unten“ legt die Reihenfolge fest.
    // GridLayout mit einer Spalte, weil Layout.row die Reihenfolge ohne Umhängen der Elemente bestimmt (Qt 5 und 6)
    GridLayout {
        columns: 1
        rowSpacing: Kirigami.Units.smallSpacing * 2
        Layout.fillWidth: true

        ColumnLayout {
            id: procSection
            visible: view.lm.showProcs
            Layout.row: view.lm.procsAtBottom ? 1 : 0
            Layout.column: 0
            Layout.fillWidth: true
            spacing: view.spacing

                    SectionHeader {
                        visible: view.lm.showProcs
                        title: i18n("Top 10 processes")
                        open: view.lm.procsOpen
                        onToggled: view.lm.toggleProcs()
                    }

                    // Kopfzeile der Prozessliste
                    RowLayout {
                        visible: view.lm.procsOpen
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.smallSpacing
                        Layout.rightMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.smallSpacing

                        SortHeader { key: "pid"; title: "PID"; horizontalAlignment: Text.AlignLeft; Layout.preferredWidth: view.pidWidth }
                        SortHeader { key: "name"; title: i18n("Process"); horizontalAlignment: Text.AlignLeft; Layout.fillWidth: true }
                        SortHeader { key: "cpu"; title: "CPU"; Layout.preferredWidth: view.cpuWidth }
                        SortHeader { key: "mem"; title: "RAM"; Layout.preferredWidth: view.memWidth }
                    }

                    Rectangle {
                        visible: view.lm.procsOpen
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
                        visible: view.lm.procsOpen && view.lm.topProcs.length === 0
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


                    PlasmaComponents3.Menu {
                        id: rowMenu
                        property int pid: 0
                        property string procName: ""
                        property string cmdline: ""

                        PlasmaComponents3.MenuItem {
                            // PID als Text übergeben: i18n() würde Zahlen mit Tausenderpunkt formatieren
                            text: i18n("Copy PID %1", String(rowMenu.pid))
                            icon.name: "edit-copy"
                            onTriggered: clipboardHelper.copyText(String(rowMenu.pid))
                        }
                        PlasmaComponents3.MenuItem {
                            text: i18n("Copy name")
                            icon.name: "edit-copy"
                            onTriggered: clipboardHelper.copyText(rowMenu.procName)
                        }
                        PlasmaComponents3.MenuItem {
                            text: i18n("Copy command line")
                            icon.name: "edit-copy"
                            onTriggered: clipboardHelper.copyText(rowMenu.cmdline || rowMenu.procName)
                        }
                        PlasmaComponents3.MenuItem {
                            text: i18n("Copy list")
                            icon.name: "edit-copy"
                            onTriggered: clipboardHelper.copyText(Parse.processTable(view.lm.topProcs))
                        }
                        PlasmaComponents3.MenuSeparator {}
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
                                // Links- und Rechtsklick öffnen das Menü (PID, Name, Befehlszeile, Liste kopieren, beenden)
                                onClicked: {
                                    rowMenu.pid = row.pid;
                                    rowMenu.procName = row.name;
                                    rowMenu.cmdline = row.cmdline;
                                    rowMenu.popup();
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
        }

        ColumnLayout {
            id: infoSection
            Layout.row: view.lm.procsAtBottom ? 0 : 1
            Layout.column: 0
            Layout.fillWidth: true
            spacing: view.spacing

                    GridLayout {
                        visible: view.tileKeys.length > 0
                        columns: view.tileKeys.length > 4 ? 3 : Math.max(1, view.tileKeys.length)
                        Layout.fillWidth: true
                        columnSpacing: Kirigami.Units.smallSpacing
                        rowSpacing: Kirigami.Units.smallSpacing

                        Repeater {
                            model: view.tileKeys
                            delegate: Tile {
                                required property string modelData
                                title: view.tileTitle(modelData)
                                value: view.tileValue(modelData)
                                widest: modelData === "net" ? "↓ 999.9 KiB/s" : "100 %"
                                sub: view.tileSub(modelData)
                                points: view.tilePoints(modelData)
                            }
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
                        visible: view.lm.powerProfiles.length > 0 && view.lm.popupKeys.indexOf("power") >= 0
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        // die Profile und als vierter Eintrag die Automatik
                        Repeater {
                            model: view.lm.powerProfiles.concat(["auto"])

                            delegate: Rectangle {
                                id: segment
                                required property string modelData
                                readonly property bool active: modelData === "auto" ? view.lm.autoOn
                                    : !view.lm.autoOn && modelData === view.lm.powerProfile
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
                                    onClicked: view.lm.chooseProfile(segment.modelData)
                                }
                            }
                        }
                    }
                    // "Automatik → Leistung (CPU 63 %)"
                    PlasmaComponents3.Label {
                        visible: profileSwitch.visible && view.lm.autoOn
                        text: view.lm.profileStatus(true)
                        font.pointSize: view.smallPointSize
                        opacity: 0.7
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }

                    // Lüfter über CoolerControl: Modus wählen, Drehzahl und Tastgrad
                    SectionHeader {
                        visible: view.lm.showFans
                        title: i18n("Fans")
                        open: view.lm.fansOpen
                        onToggled: view.lm.toggleFans()
                    }
                    RowLayout {
                        id: fanSwitch
                        visible: view.lm.fansOpen
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        Repeater {
                            model: Parse.fanModes.concat(["auto"])

                            delegate: Rectangle {
                                id: fanSegment
                                required property string modelData
                                readonly property bool active: modelData === "auto" ? view.lm.fanAutoOn
                                    : !view.lm.fanAutoOn && modelData === view.lm.fanActive
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                implicitHeight: fanSegmentRow.implicitHeight + Kirigami.Units.smallSpacing * 2
                                radius: 3
                                opacity: view.lm.fanPending !== "" && view.lm.fanPending !== modelData ? 0.6 : 1
                                color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b,
                                    active ? 0.2 : fanSegmentMouse.containsMouse ? 0.1 : 0)
                                border.width: 1
                                border.color: active ? Kirigami.Theme.highlightColor
                                    : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.2)

                                RowLayout {
                                    id: fanSegmentRow
                                    anchors.centerIn: parent
                                    width: Math.min(implicitWidth, parent.width - Kirigami.Units.smallSpacing * 2)
                                    spacing: Kirigami.Units.smallSpacing
                                    Kirigami.Icon {
                                        source: view.lm.fanModeIcon(fanSegment.modelData)
                                        Layout.preferredWidth: Math.round(fanSegmentLabel.implicitHeight)
                                        Layout.preferredHeight: Layout.preferredWidth
                                    }
                                    PlasmaComponents3.Label {
                                        id: fanSegmentLabel
                                        text: view.lm.fanModeName(fanSegment.modelData)
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }
                                MouseArea {
                                    id: fanSegmentMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: view.lm.chooseFanMode(fanSegment.modelData)
                                }
                            }
                        }
                    }
                    // "Automatik → Kühl (ollama rechnet, GPU 96 %)" oder was fehlt
                    PlasmaComponents3.Label {
                        visible: view.lm.fansOpen && text !== ""
                        text: view.lm.fanError !== "" ? view.lm.fanErrorText() : view.lm.fanAutoOn ? view.lm.fanStatus(true) : ""
                        color: view.lm.fanError !== "" ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
                        font.pointSize: view.smallPointSize
                        opacity: view.lm.fanError !== "" ? 1 : 0.7
                        wrapMode: Text.WordWrap
                        Layout.fillWidth: true
                    }
                    RowLayout {
                        visible: view.lm.fansOpen && view.lm.fans !== null
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        Tile {
                            title: i18n("CPU fan")
                            value: view.lm.fans ? view.lm.rpmText(view.lm.fans.cpuRpm) : ""
                            widest: "2888 rpm"
                            sub: view.lm.fans ? i18n("Duty %1 %", String(Math.round(view.lm.fans.cpuDuty))) : ""
                            points: view.spark(view.lm.cpuFanHistory, 0, 2000)
                        }
                        Tile {
                            title: i18n("Case fans")
                            value: view.lm.fans ? view.lm.rpmText(Parse.average(view.lm.fans.caseRpm)) : ""
                            widest: "2888 rpm"
                            sub: view.lm.fans ? i18n("Duty %1 %", String(Math.round(Parse.average(view.lm.fans.caseDuty))))
                                + " · " + view.lm.fans.caseRpm.map(v => isNaN(v) ? "–" : String(v)).join(" / ") : ""
                        }
                    }
        }
    }


    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing

        PlasmaComponents3.Label {
            text: view.lm.procsOpen ? i18n("Click a row: copy PID / end process") : ""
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
