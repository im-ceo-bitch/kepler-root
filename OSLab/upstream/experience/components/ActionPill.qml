import QtQuick
import QtQuick.Controls

AbstractButton {
    id: control
    required property QtObject tokens
    property bool prominent: false
    implicitHeight: tokens.touch
    implicitWidth: Math.max(100, label.implicitWidth + 36)
    Accessible.name: text
    background: Rectangle {
        radius: height / 2
        color: control.prominent ? control.tokens.ink : control.tokens.glass
        border.width: control.activeFocus ? 2 : 0
        border.color: control.tokens.accent
        opacity: !control.enabled ? 0.45 : control.down ? 0.78 : 1
    }
    contentItem: Text {
        id: label
        text: control.text
        color: control.prominent ? control.tokens.background : control.tokens.ink
        font.pixelSize: 15
        font.weight: Font.DemiBold
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
