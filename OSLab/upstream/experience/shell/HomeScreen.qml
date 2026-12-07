import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
import "Navigation.js" as Nav
Item {
    id: root
    required property QtObject tokens
    required property var snapshot
    signal appRequested(string name)
    signal panelRequested(string name)
    Rectangle { anchors.fill: parent; color: root.tokens.background }
    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: 54
        anchors.bottomMargin: 16
        anchors.leftMargin: root.tokens.pageMargin
        anchors.rightMargin: root.tokens.pageMargin
        spacing: 16
        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3
                Text { Layout.fillWidth: true; text: "Spyder."; color: root.tokens.ink; font.pixelSize: 40; font.weight: Font.DemiBold; elide: Text.ElideRight }
                Text { text: "FOUNDATION 0.2"; color: root.tokens.muted; font.pixelSize: 12; font.letterSpacing: 1.4 }
            }
            UI.ActionPill { tokens: root.tokens; text: "Control"; implicitWidth: 92; onClicked: root.panelRequested("control") }
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: overview.implicitHeight + 40
            radius: root.tokens.radius
            color: root.tokens.surface
            ColumnLayout {
                id: overview
                anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 20
                spacing: 14
                Text { text: "System overview"; color: root.tokens.ink; font.pixelSize: 20; font.weight: Font.DemiBold }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    ColumnLayout {
                        Layout.fillWidth: true
                        Text { text: "Memory"; color: root.tokens.muted; font.pixelSize: 14 }
                        Text { Layout.fillWidth: true; text: root.snapshot.memory_used_kib == null ? "—" : Math.round(root.snapshot.memory_used_kib/1024)+" MiB"; color: root.tokens.ink; font.pixelSize: 25; font.weight: Font.Medium; elide: Text.ElideRight }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Text { text: "Temperature"; color: root.tokens.muted; font.pixelSize: 14 }
                        Text { Layout.fillWidth: true; text: Nav.metric(root.snapshot.max_thermal_c," °C"); color: root.tokens.ink; font.pixelSize: 25; font.weight: Font.Medium; elide: Text.ElideRight }
                    }
                }
            }
            TapHandler { onTapped: root.appRequested("system") }
        }
        Text { text: "Applications"; color: root.tokens.ink; font.pixelSize: 19; font.weight: Font.DemiBold }
        RowLayout {
            Layout.fillWidth: true; spacing: 10
            Repeater {
                model: [{key:"settings",title:"Settings"},{key:"system",title:"System"}]
                delegate: UI.AppTile { required property var modelData; Layout.preferredWidth: 104; tokens: root.tokens; app: modelData; onClicked: root.appRequested(app.key) }
            }
            Item { Layout.fillWidth: true }
        }
        Item { Layout.fillHeight: true }
        UI.ActionPill { Layout.fillWidth: true; tokens: root.tokens; text: "Recent applications"; onClicked: root.panelRequested("recent") }
    }
}
