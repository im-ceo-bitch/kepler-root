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
        Image {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(root.tokens.appIcon, Math.max(1,root.width-8))
            Layout.preferredHeight: width
            source: "../icons/" + (root.app.key === "settings" ? "settings" : "system") + (root.tokens.dark ? "-dark.png" : "-light.png")
            fillMode: Image.PreserveAspectFit
            smooth: true
            cache: true
        }
        Text { visible: !root.compact; Layout.fillWidth: true; text: root.app.title; color: root.tokens.ink; font.pixelSize: 14; font.weight: Font.Medium; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight }
    }
}
