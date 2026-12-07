import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
Item {
    id:root
    required property QtObject tokens
    required property string mode
    required property var entries
    required property var snapshot
    signal appRequested(string name)
    signal closeRequested()
    signal clearRequested()
    signal lockRequested()
    signal wallpaperRequested()
    readonly property bool simulation: typeof labSimulation !== "undefined" && labSimulation
    Rectangle { anchors.fill:parent; radius:root.mode==="side"?24:0; color:root.tokens.surface; opacity:0.98 }
    ScrollView { anchors.fill:parent; anchors.margins:root.tokens.pageMargin; clip:true; contentWidth:availableWidth; id:scroll
        ColumnLayout { width:scroll.availableWidth; spacing:10
            RowLayout { Layout.fillWidth:true
                Text { Layout.fillWidth:true; text:root.mode==="control"?"Control.":root.mode==="recent"?"Recent.":"Spyder."; color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold; elide:Text.ElideRight }
                UI.ActionPill { tokens:root.tokens; text:"×"; implicitWidth:48; onClicked:root.closeRequested() }
            }
            Text { Layout.fillWidth:true; text:root.mode==="recent"?"Navigation history · no background process snapshots":"Foundation · system controls"; color:root.tokens.muted; wrapMode:Text.WordWrap }
            Repeater { model:root.mode==="recent"?root.entries:["settings","system"]
                delegate:UI.OverlayRow { required property string modelData; Layout.fillWidth:true; tokens:root.tokens; text:modelData==="settings"?"Settings":"System"; iconKey:modelData==="settings"?"general":"about"; onClicked:root.appRequested(modelData) }
            }
            Text { visible:root.mode==="recent"&&root.entries.length===0; text:"No recent applications"; color:root.tokens.muted }
            UI.ActionPill { visible:root.mode==="recent"; Layout.fillWidth:true; tokens:root.tokens; text:"Clear history"; enabled:root.entries.length>0; onClicked:root.clearRequested() }
            Text { visible:root.mode==="control"; text:"Appearance"; color:root.tokens.muted; font.pixelSize:13 }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.dark?"Light appearance":"Dark appearance"; onClicked:root.tokens.dark=!root.tokens.dark }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.reduceMotion?"Enable motion":"Reduce motion"; onClicked:root.tokens.reduceMotion=!root.tokens.reduceMotion }
            Repeater { model:root.mode==="control"?["Wi-Fi","Bluetooth","Sound"]:[]
                delegate:UI.OverlayRow { required property string modelData; Layout.fillWidth:true; tokens:root.tokens; text:modelData; detail:root.simulation?(modelData==="Wi-Fi"?(deviceApi.data.lab_wifi?"On":"Off"):modelData==="Bluetooth"?(deviceApi.data.lab_bluetooth?"On":"Off"):deviceApi.data.lab_volume+"%")+" · simulated":"Hardware control unavailable"; iconKey:modelData==="Sound"?"sound":"connections"; enabled:root.simulation; onClicked:if(root.simulation)deviceApi.toggleControl(modelData) }
            }
            Text { visible:root.mode==="control" && root.simulation; text:"Brightness · simulated"; color:root.tokens.muted }
            Slider { visible:root.mode==="control" && root.simulation; Layout.fillWidth:true; from:5; to:100; value:(deviceApi.data.brightness||{}).percent||50; onMoved:deviceApi.brightness(Math.round(value)) }
            Text { visible:root.mode==="control" && root.simulation; text:"Volume · simulated"; color:root.tokens.muted }
            Slider { visible:root.mode==="control" && root.simulation; Layout.fillWidth:true; from:0; to:100; value:deviceApi.data.lab_volume||0; onMoved:deviceApi.volume(Math.round(value)) }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:"Change wallpaper"; onClicked:root.wallpaperRequested() }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:"Brightness · Settings"; onClicked:root.appRequested("settings") }
            UI.ActionPill { visible:root.mode!=="recent"; Layout.fillWidth:true; tokens:root.tokens; text:"Lock screen preview"; onClicked:root.lockRequested() }
        }
    }
}
