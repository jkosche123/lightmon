import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_interval: intervalSpin.value
    property alias cfg_showTemp: tempCheck.checked
    property alias cfg_showNet: netCheck.checked
    property alias cfg_showBars: barsCheck.checked

    Kirigami.FormLayout {
        QQC2.SpinBox {
            id: intervalSpin
            Kirigami.FormData.label: "Intervall (Sekunden):"
            from: 1
            to: 60
        }
        QQC2.CheckBox {
            id: barsCheck
            Kirigami.FormData.label: "Anzeige:"
            text: "Balken"
        }
        QQC2.CheckBox {
            id: tempCheck
            text: "CPU-Temperatur"
        }
        QQC2.CheckBox {
            id: netCheck
            text: "Netzwerk ↓/↑"
        }
    }
}
