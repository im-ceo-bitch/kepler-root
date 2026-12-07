import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
import "Navigation.js" as Nav
Item {
    id: root
    required property QtObject tokens
    required property var snapshot
    property int wallpaperStyle: 0
    signal sleepRequested()
    signal appRequested(string name)
    signal panelRequested(string name)
    UI.SpyderWallpaper { anchors.fill:parent; tokens:root.tokens; style:root.wallpaperStyle; TapHandler { onDoubleTapped:root.sleepRequested() } }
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
        Text { text: "Applications"; color: root.tokens.ink; font.pixelSize: 19; font.weight: Font.DemiBold }
        RowLayout {
            Layout.fillWidth: true; spacing: 10
            Repeater {
                model: [{key:"settings",title:"Settings"},{key:"system",title:"System"}]
                delegate: UI.AppTile { required property var modelData; Layout.preferredWidth: 104; tokens: root.tokens; app: modelData; onClicked: root.appRequested(app.key) }
            }
            Item { Layout.fillWidth: true }
        }
        UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:"Menu"; onClicked:root.panelRequested("side") }
        Item { Layout.fillHeight: true }
        UI.DynamicDock { Layout.fillWidth:true; Layout.preferredHeight:dockHeight; Layout.minimumHeight:dockHeight; Layout.maximumHeight:dockHeight; tokens:root.tokens; snapshot:root.snapshot; data:deviceApi.data || ({}) }
    }
}
