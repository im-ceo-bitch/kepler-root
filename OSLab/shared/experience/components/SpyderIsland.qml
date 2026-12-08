import QtQuick
import QtQuick.Layouts
Item {
    id:root
    required property QtObject tokens
    required property var snapshot
    required property var telemetry
    signal activated()
    implicitWidth:96; implicitHeight:28
    Rectangle { anchors.fill:parent; radius:height/2; color:root.tokens.dark?"#000000":"#17171A" }
    RowLayout { anchors.centerIn:parent; spacing:5
        SpyderIcon { name:root.telemetry.lab_wifi===true?"wifi":"waveform"; color:"#FFFFFF"; font.pixelSize:13 }
        Text { text:root.snapshot.max_thermal_c===undefined||root.snapshot.max_thermal_c===null?"—":root.snapshot.max_thermal_c+"°"; font.family:root.tokens.fontFamily; color:"#FFFFFF"; font.pixelSize:11; font.weight:Font.Medium }
    }
    TapHandler { onTapped:root.activated() }
    Accessible.name:root.tokens.local("Состояние системы","System status")
}
