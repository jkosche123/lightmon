import QtQuick 2.15
import QtQuick.Controls 2.15 as QQC2
import org.kde.kirigami 2.20 as Kirigami

Kirigami.FormLayout {
    property alias cfg_interval: intervalSpin.value
    property alias cfg_showTemp: tempCheck.checked
    property alias cfg_showNet: netCheck.checked
    property alias cfg_showBars: barsCheck.checked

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
