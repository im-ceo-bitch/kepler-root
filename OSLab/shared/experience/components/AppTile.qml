import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
AbstractButton {
    id: root
    required property QtObject tokens
    required property var app
    property bool compact: false
    implicitWidth: 90
    implicitHeight: compact ? 80 : 104
    Accessible.name: app.title
    background: Rectangle { radius: 20; color: root.tokens.ink; opacity: root.down ? 0.08 : 0; border.color: root.tokens.outline; border.width: root.activeFocus ? 1 : 0 }
    contentItem: ColumnLayout {
        spacing: 7
        Rectangle { Layout.alignment:Qt.AlignHCenter; Layout.preferredWidth:root.tokens.appIcon; Layout.preferredHeight:root.tokens.appIcon; radius:18; color:root.app.key==="settings"?root.tokens.glass:root.tokens.accent
            SpyderIcon { anchors.centerIn:parent; name:root.app.key==="settings"?"gear":"waveform"; font.pixelSize:38; color:root.app.key==="settings"?root.tokens.ink:"#FFFFFF" }
        }
        Text { font.family: root.tokens.fontFamily; visible: !root.compact; Layout.fillWidth: true; text: root.tokens.tr(root.app.title); color: root.tokens.ink; font.pixelSize: 14; font.weight: Font.Medium; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight }
    }
}
