import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    id: page

    property alias cfg_interval: intervalSpin.value
    property alias cfg_showBars: barsCheck.checked
    property alias cfg_compact: compactCheck.checked
    property string cfg_items
    // Schalter aus Version 1.3: gelten, solange keine Anordnung gespeichert ist
    property bool cfg_showTemp
    property bool cfg_showNet
    property bool cfg_showPower
    property string cfg_procsPosition

    Kirigami.FormLayout {
        QQC2.SpinBox {
            id: intervalSpin
            Kirigami.FormData.label: i18n("Interval (seconds):")
            from: 1
            to: 60
        }
        LayoutEditor {
            Kirigami.FormData.label: i18n("What goes where:")
            Kirigami.FormData.labelAlignment: Qt.AlignTop
            stored: page.cfg_items
            legacy: ({ temp: page.cfg_showTemp, net: page.cfg_showNet, watts: page.cfg_showPower })
            bars: barsCheck.checked
            compact: compactCheck.checked
            onItemsEdited: json => page.cfg_items = json
            onPresetPicked: preset => {
                page.cfg_items = JSON.stringify(preset.items);
                barsCheck.checked = preset.bars;
                compactCheck.checked = preset.compact;
            }
        }
        QQC2.RadioButton {
            Kirigami.FormData.label: i18n("Process list:")
            text: i18n("At the top")
            checked: page.cfg_procsPosition !== "bottom"
            onToggled: if (checked) page.cfg_procsPosition = "top"
        }
        QQC2.RadioButton {
            text: i18n("At the bottom")
            checked: page.cfg_procsPosition === "bottom"
            onToggled: if (checked) page.cfg_procsPosition = "bottom"
        }
        QQC2.CheckBox {
            id: barsCheck
            Kirigami.FormData.label: i18n("Display:")
            text: i18n("Bars")
            enabled: !compactCheck.checked
        }
        QQC2.CheckBox {
            id: compactCheck
            text: i18n("Compact: only bars for CPU and RAM")
        }
    }
}
