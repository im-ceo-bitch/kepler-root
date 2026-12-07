import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
import "../core-motion" as Motion
import "SettingsModel.js" as Model
Item {
    id:root
    required property QtObject tokens
    required property bool reducedTransparency
    signal transparencyRequested(bool value)
    signal backRequested()
    signal lockRequested()
    signal identityRequested()
    property string section:""
    readonly property var deviceData:deviceApi.data || ({})
    readonly property var backlight:deviceData.brightness || ({})
    Motion.MotionDriver { id:pageMotion; progress:1 }
    function navigate(name) { section=name; query.focus=false; Qt.inputMethod.hide(); scroll.contentItem.contentY=0; pageMotion.snap(0); pageMotion.settle(0,1,0,width,240,tokens.reduceMotion); deviceApi.refresh() }
    function back() { if(section!==""){navigate("");return true}return false }
    Component.onCompleted:deviceApi.refresh()
    Rectangle { anchors.fill:parent; color:root.tokens.background }
    ColumnLayout { anchors.fill:parent; anchors.margins:root.tokens.pageMargin; spacing:12
        RowLayout { Layout.fillWidth:true
            UI.ActionPill { tokens:root.tokens; text:"‹"; implicitWidth:48; onClicked:root.backRequested() }
            Text { Layout.fillWidth:true; text:root.section||"Settings"; color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold; elide:Text.ElideRight }
        }
        TextField { id:query; Layout.fillWidth:true; visible:root.section===""; implicitHeight:root.tokens.touch; font.pixelSize:16; placeholderText:"Search settings"; color:root.tokens.ink; placeholderTextColor:root.tokens.muted; background:Rectangle { color:root.tokens.surface; radius:root.tokens.radius } }
        ScrollView { id:scroll; Layout.fillWidth:true; Layout.fillHeight:true; clip:true; contentWidth:availableWidth
            ColumnLayout { width:scroll.availableWidth; spacing:9; opacity:pageMotion.progress; transform:Translate { x:root.tokens.reduceMotion?0:18*(1-pageMotion.progress) }
                UI.ActionPill { Layout.fillWidth:true; visible:typeof identityLab!=="undefined" && (root.section==="" || root.section==="Security & privacy"); tokens:root.tokens; text:"Spyder ID · Security Mode"; onClicked:root.identityRequested() }
                Repeater { model:root.section===""?Model.search(query.text):[]
                    delegate:UI.OverlayRow { required property var modelData; Layout.fillWidth:true; tokens:root.tokens; text:modelData[0]; detail:modelData[1]; iconKey:Model.iconKey(modelData[0]); onClicked:root.navigate(modelData[0]) }
                }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Display"; tokens:root.tokens; text:root.tokens.dark?"Light appearance":"Dark appearance"; onClicked:root.tokens.dark=!root.tokens.dark }
                Text { Layout.fillWidth:true; visible:root.section==="Display"; text:"Screen brightness"; color:root.tokens.ink }
                Slider { id:brightness; Layout.fillWidth:true; visible:root.section==="Display"; enabled:!!root.backlight.writable_mount && !deviceApi.busy; from:5; to:100; stepSize:1; value:root.backlight.percent===undefined?5:Math.max(5,root.backlight.percent) }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Display"; tokens:root.tokens; text:"Apply brightness · "+Math.round(brightness.value)+"%"; enabled:brightness.enabled; onClicked:deviceApi.brightness(Math.round(brightness.value)) }
                Text { Layout.fillWidth:true; visible:root.section==="Display"&&!brightness.enabled; text:deviceApi.busy?"Reading device…":"Hardware control unavailable or read-only"; color:root.tokens.muted; wrapMode:Text.WordWrap }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Gestures & navigation"||root.section==="Accessibility"; tokens:root.tokens; text:root.tokens.reduceMotion?"Enable motion":"Reduce motion"; onClicked:root.tokens.reduceMotion=!root.tokens.reduceMotion }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Accessibility"; tokens:root.tokens; text:root.reducedTransparency?"Enable transparency":"Reduce transparency"; onClicked:root.transparencyRequested(!root.reducedTransparency) }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Lock screen"; tokens:root.tokens; text:"Open preview"; onClicked:root.lockRequested() }
                Repeater { model:Model.rows(root.section,root.deviceData)
                    delegate:Rectangle { required property var modelData; Layout.fillWidth:true; implicitHeight:details.implicitHeight+24; color:root.tokens.surface; radius:root.tokens.radius
                        ColumnLayout { id:details; anchors.left:parent.left; anchors.right:parent.right; anchors.top:parent.top; anchors.margins:12; spacing:4
                            Text { Layout.fillWidth:true; text:modelData.n; font.pixelSize:14; color:root.tokens.muted; wrapMode:Text.WordWrap }
                            Text { Layout.fillWidth:true; text:modelData.v; color:root.tokens.ink; font.pixelSize:17; wrapMode:Text.WordWrap }
                        }
                    }
                }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section!==""; tokens:root.tokens; text:"Refresh device data"; enabled:!deviceApi.busy; onClicked:deviceApi.refreshNow(false) }
                Text { Layout.fillWidth:true; visible:root.section!==""; text:deviceApi.message; color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { Layout.fillWidth:true; visible:root.section===""; text:"Foundation · appearance preferences"; color:root.tokens.muted; wrapMode:Text.WordWrap }
            }
        }
    }
}
