import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
AbstractButton {
    id: root
    required property QtObject tokens
    property string detail: ""
    property string symbol: ""
    property string iconKey: ""
    property bool secondary: false
    property bool grouped: false
    implicitHeight: Math.max(tokens.touch, contentItem.implicitHeight + 24)
    implicitWidth: 200
    leftPadding: 12; rightPadding: 12; topPadding: 12; bottomPadding: 12
    Accessible.name: text + (detail.length ? ", " + detail : "")
    background: Rectangle {
        radius: root.grouped?0:root.tokens.radius; color: root.down ? root.tokens.glass : root.grouped?"transparent":root.tokens.surface
        border.width: root.activeFocus ? 2 : 0; border.color: root.tokens.accent
    }
    contentItem: RowLayout {
        spacing: 12; opacity: root.enabled ? 1 : 0.64
        Rectangle {
            visible: root.iconKey.length > 0 || root.symbol.length > 0
            Layout.preferredWidth: 36; Layout.preferredHeight: 36; radius: 11
            color: root.tokens.glass
            SpyderIcon { anchors.centerIn:parent; name:({"connections":"wifi","display":"sun_max","sound":"speaker_2","battery":"battery_100","gestures":"hand_raised","lock":"lock","security":"shield","storage":"chart_bar","general":"gear","accessibility":"person_crop_circle","update":"arrow_down_circle","about":"info"})[root.iconKey]||"info"; color:root.tokens.ink; font.pixelSize:22 }

        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Text { font.family: root.tokens.fontFamily; Layout.fillWidth: true; text: root.tokens.tr(root.text); color: root.tokens.ink; font.pixelSize: 17; font.weight: Font.Medium; wrapMode: Text.WordWrap }
            Text { font.family: root.tokens.fontFamily; visible: root.detail.length > 0; Layout.fillWidth: true; text: root.tokens.tr(root.detail); color: root.tokens.muted; font.pixelSize: 13; wrapMode: Text.WordWrap }
        }
        Text { font.family: root.tokens.fontFamily; visible: root.enabled; text: "›"; color: root.tokens.muted; font.pixelSize: 23 }
    }
}
