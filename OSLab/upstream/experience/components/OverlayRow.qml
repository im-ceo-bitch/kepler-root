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
    implicitHeight: Math.max(tokens.touch, contentItem.implicitHeight + 24)
    implicitWidth: 200
    leftPadding: 12; rightPadding: 12; topPadding: 12; bottomPadding: 12
    Accessible.name: text + (detail.length ? ", " + detail : "")
    background: Rectangle {
        radius: 16; color: root.down ? root.tokens.glass : root.tokens.surface
        border.width: root.activeFocus ? 2 : 0; border.color: root.tokens.accent
    }
    contentItem: RowLayout {
        spacing: 12; opacity: root.enabled ? 1 : 0.64
        Rectangle {
            visible: root.iconKey.length > 0 || root.symbol.length > 0
            Layout.preferredWidth: 36; Layout.preferredHeight: 36; radius: 11
            color: root.tokens.glass
            Image { anchors.centerIn: parent; width: 26; height: 26; visible: root.iconKey.length > 0
                source: visible ? "../icons/" + root.iconKey + (root.tokens.dark ? "-glyph-dark.png" : "-glyph-light.png") : ""
                fillMode: Image.PreserveAspectFit; cache: true; smooth: true }
            Text { anchors.centerIn: parent; visible: root.iconKey.length === 0; text: root.symbol; font.pixelSize: 20; color: root.tokens.ink }
        }
        ColumnLayout {
            Layout.fillWidth: true; Layout.minimumWidth: 0; spacing: 4
            Text { Layout.fillWidth: true; text: root.text; color: root.tokens.ink; font.pixelSize: 17; font.weight: Font.Medium; wrapMode: Text.WordWrap }
            Text { visible: root.detail.length > 0; Layout.fillWidth: true; text: root.detail; color: root.tokens.muted; font.pixelSize: 13; wrapMode: Text.WordWrap }
        }
        Text { visible: root.enabled; text: "›"; color: root.tokens.muted; font.pixelSize: 23 }
    }
}
