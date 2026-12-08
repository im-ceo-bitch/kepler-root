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
        anchors.bottomMargin: 36
        anchors.leftMargin: root.tokens.pageMargin
        anchors.rightMargin: root.tokens.pageMargin
        spacing: 16
        RowLayout { Layout.fillWidth:true; spacing:12
            Image { Layout.preferredWidth:52; Layout.preferredHeight:52; source:"../icons/spyder-brand.png"; fillMode:Image.PreserveAspectFit; smooth:true }
            ColumnLayout { Layout.fillWidth:true; spacing:2
                Text { text:"Spyder."; font.family:root.tokens.fontFamily; color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold }
                Text { text:"NATIVE EXPERIENCE 1.0"; font.family:root.tokens.fontFamily; color:root.tokens.muted; font.pixelSize:10; font.letterSpacing:1 }
            }
        }
        RowLayout {
            Layout.fillWidth: true; spacing: 10
            Repeater {
                model: [{key:"settings",title:"Settings"},{key:"system",title:"System"}]
                delegate: UI.AppTile { required property var modelData; Layout.preferredWidth: 104; tokens: root.tokens; app: modelData; onClicked: root.appRequested(app.key) }
            }
            Item { Layout.fillWidth: true }
        }
        Item { Layout.fillHeight: true }
        UI.DynamicDock { Layout.fillWidth:true; Layout.preferredHeight:112; Layout.minimumHeight:112; Layout.maximumHeight:112; tokens:root.tokens; snapshot:root.snapshot; telemetry: deviceApi.data || ({}) }
    }
}
