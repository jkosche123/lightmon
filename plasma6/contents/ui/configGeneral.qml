import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_interval: intervalSpin.value
    property alias cfg_showTemp: tempCheck.checked
    property alias cfg_showNet: netCheck.checked
    property alias cfg_showBars: barsCheck.checked
    property alias cfg_showPower: powerCheck.checked
    property alias cfg_compact: compactCheck.checked

    Kirigami.FormLayout {
        QQC2.SpinBox {
            id: intervalSpin
            Kirigami.FormData.label: i18n("Interval (seconds):")
            from: 1
            to: 60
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
        QQC2.CheckBox {
            id: tempCheck
            text: i18n("CPU temperature")
        }
        QQC2.CheckBox {
            id: netCheck
            text: i18n("Network ↓/↑")
        }
        QQC2.CheckBox {
            id: powerCheck
            text: i18n("Power draw on battery")
        }
    }
}
