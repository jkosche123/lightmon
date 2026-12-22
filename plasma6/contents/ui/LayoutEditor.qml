// Identisch für Plasma 5 und 6 (build.sh prüft das), daher mit Versionsnummern in den Importen
import QtQuick 2.15
import QtQuick.Controls 2.15 as QQC2
import QtQuick.Layouts 1.15
import org.kde.kirigami 2.20 as Kirigami
import "../code/parse.js" as Parse

// Einstellungen „was wohin“: Vorlagen zum Anklicken, darunter die Tabelle zum Anpassen
ColumnLayout {
    id: editor

    // gespeicherte Anordnung (JSON-Text, leer = Standard) und die Schalter aus Version 1.3
    property string stored
    property var legacy: ({})
    property bool bars: true
    property bool compact: false

    signal itemsEdited(string json)
    signal presetPicked(var preset)

    readonly property var items: Parse.layoutItems(stored, legacy)
    readonly property string activePreset: Parse.presetName(items, bars, compact)
    readonly property int columnWidth: Kirigami.Units.gridUnit * 4

    spacing: Kirigami.Units.largeSpacing

    function edit(next) {
        itemsEdited(JSON.stringify(next));
    }

    function presetTitle(name) {
        if (name === "standard") return i18n("Standard");
        if (name === "compact") return i18n("Compact");
        if (name === "text") return i18n("Text only");
        return i18n("Everything");
    }

    function itemTitle(key) {
        if (key === "power") return i18n("Power profile");
        if (key === "temp") return i18n("CPU temperature");
        if (key === "net") return i18n("Network ↓/↑");
        if (key === "watts") return i18n("Power draw on battery");
        if (key === "procs") return i18n("Top 10 processes");
        if (key === "fans") return i18n("Fans (CoolerControl)");
        return key === "cpu" ? "CPU" : "RAM";
    }

    // Beispielwerte für die Vorschau
    function sampleText(key, barsOnly) {
        if (key === "cpu") return barsOnly ? "" : "CPU 23%";
        if (key === "mem") return barsOnly ? "" : "RAM 51%";
        if (key === "temp") return "62°";
        if (key === "net") return "↓1 ↑0";
        return key === "watts" ? "8 W" : "";
    }

    GridLayout {
        columns: 2
        columnSpacing: Kirigami.Units.smallSpacing
        rowSpacing: Kirigami.Units.smallSpacing

        Repeater {
            model: Parse.presets

            delegate: QQC2.AbstractButton {
                id: card
                required property var modelData
                readonly property bool active: editor.activePreset === modelData.name
                text: editor.presetTitle(modelData.name)
                padding: Kirigami.Units.smallSpacing * 2
                Layout.fillWidth: true
                onClicked: editor.presetPicked(modelData)

                background: Rectangle {
                    radius: 3
                    color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b,
                        card.active ? 0.2 : card.hovered ? 0.1 : 0)
                    border.width: card.visualFocus ? 2 : 1
                    border.color: card.active || card.visualFocus ? Kirigami.Theme.highlightColor
                        : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.3)
                }
                contentItem: ColumnLayout {
                    spacing: Kirigami.Units.smallSpacing
                    QQC2.Label {
                        text: card.text
                    }
                    RowLayout {
                        spacing: Kirigami.Units.smallSpacing
                        Repeater {
                            model: Parse.itemKeys(card.modelData.items, "panel")
                            delegate: RowLayout {
                                id: sample
                                required property string modelData
                                readonly property bool isMeter: modelData === "cpu" || modelData === "mem"
                                spacing: 2
                                Kirigami.Icon {
                                    visible: sample.modelData === "power"
                                    source: Qt.resolvedUrl("../icons/power-saver-symbolic.svg")
                                    isMask: true
                                    color: Kirigami.Theme.positiveTextColor
                                    Layout.preferredWidth: Math.round(sampleLabel.implicitHeight)
                                    Layout.preferredHeight: Layout.preferredWidth
                                }
                                Rectangle {
                                    visible: sample.isMeter && card.modelData.bars
                                    implicitWidth: 4
                                    implicitHeight: Math.round(sampleLabel.implicitHeight * 0.8)
                                    color: Kirigami.Theme.highlightColor
                                }
                                QQC2.Label {
                                    id: sampleLabel
                                    visible: text !== ""
                                    text: editor.sampleText(sample.modelData, card.modelData.compact)
                                    font: Kirigami.Theme.smallFont
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    ColumnLayout {
        spacing: 0

        RowLayout {
            spacing: Kirigami.Units.smallSpacing
            QQC2.Label {
                text: i18n("Value")
                opacity: 0.7
                Layout.fillWidth: true
            }
            QQC2.Label {
                text: i18n("Panel")
                opacity: 0.7
                horizontalAlignment: Text.AlignHCenter
                Layout.preferredWidth: editor.columnWidth
            }
            QQC2.Label {
                text: i18n("Popup")
                opacity: 0.7
                horizontalAlignment: Text.AlignHCenter
                Layout.preferredWidth: editor.columnWidth
            }
            QQC2.Label {
                text: i18n("Order")
                opacity: 0.7
                horizontalAlignment: Text.AlignHCenter
                Layout.preferredWidth: editor.columnWidth
            }
        }

        // Anzahl statt Liste als Modell: die Zeilen bleiben beim Ändern bestehen und behalten den Fokus
        Repeater {
            model: editor.items.length

            delegate: RowLayout {
                id: row
                required property int index
                readonly property var item: editor.items[index]
                readonly property bool movable: item.key !== "procs"
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: editor.itemTitle(row.item.key)
                    Layout.fillWidth: true
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 10
                }
                Item {
                    Layout.preferredWidth: editor.columnWidth
                    implicitHeight: panelCheck.implicitHeight
                    QQC2.CheckBox {
                        id: panelCheck
                        anchors.centerIn: parent
                        // Lüfter und Prozessliste gibt es nur im Popup
                        visible: Parse.popupOnlyKeys.indexOf(row.item.key) < 0
                        checked: row.item.panel
                        Accessible.name: editor.itemTitle(row.item.key) + ": " + i18n("Panel")
                        onToggled: {
                            editor.edit(Parse.setItem(editor.items, row.index, "panel", checked));
                            checked = Qt.binding(() => row.item.panel);
                        }
                    }
                }
                Item {
                    Layout.preferredWidth: editor.columnWidth
                    implicitHeight: popupCheck.implicitHeight
                    QQC2.CheckBox {
                        id: popupCheck
                        anchors.centerIn: parent
                        checked: row.item.popup
                        Accessible.name: editor.itemTitle(row.item.key) + ": " + i18n("Popup")
                        onToggled: {
                            editor.edit(Parse.setItem(editor.items, row.index, "popup", checked));
                            checked = Qt.binding(() => row.item.popup);
                        }
                    }
                }
                Item {
                    Layout.preferredWidth: editor.columnWidth
                    implicitHeight: arrows.implicitHeight
                    Row {
                        id: arrows
                        anchors.centerIn: parent
                        opacity: row.movable ? 1 : 0
                        QQC2.ToolButton {
                            display: QQC2.AbstractButton.IconOnly
                            icon.name: "arrow-up"
                            text: i18n("Move up")
                            enabled: row.movable && row.index > 0
                            onClicked: editor.edit(Parse.moveItem(editor.items, row.index, -1))
                        }
                        QQC2.ToolButton {
                            display: QQC2.AbstractButton.IconOnly
                            icon.name: "arrow-down"
                            text: i18n("Move down")
                            enabled: row.movable && row.index < editor.items.length - 2
                            onClicked: editor.edit(Parse.moveItem(editor.items, row.index, 1))
                        }
                    }
                }
            }
        }
    }
}
