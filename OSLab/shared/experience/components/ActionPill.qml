import QtQuick
import QtQuick.Controls

AbstractButton {
    id: control
    required property QtObject tokens
    property bool prominent: false
    implicitHeight: Math.max(tokens.touch, label.implicitHeight+20)
    implicitWidth: Math.max(100, label.implicitWidth + 36)
    Accessible.name: tokens.tr(text)
    background: Rectangle {
        radius: height / 2
        color: control.prominent ? control.tokens.ink : control.tokens.glass
        border.width: control.activeFocus ? 2 : 0
        border.color: control.tokens.accent
        opacity: !control.enabled ? 0.45 : control.down ? 0.78 : 1
    }
    contentItem: Text { font.family: control.tokens.fontFamily;
        id: label
        text: control.tokens.tr(control.text)
        color: control.prominent ? control.tokens.background : control.tokens.ink
        font.pixelSize: 15
        font.weight: Font.DemiBold
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
    }
}
