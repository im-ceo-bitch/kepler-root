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
    ColumnLayout { anchors.fill:parent; anchors.margins:root.tokens.pageMargin; anchors.bottomMargin:34; spacing:12
        RowLayout { Layout.fillWidth:true
            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(root.section||"Settings"); color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
        }
        TextField { id:query; Layout.fillWidth:true; visible:root.section===""; implicitHeight:root.tokens.touch; font.pixelSize:16; placeholderText: root.tokens.tr("Search settings"); color:root.tokens.ink; placeholderTextColor:root.tokens.muted; background:Rectangle { color:root.tokens.surface; radius:root.tokens.radius } }
        ScrollView { id:scroll; Layout.fillWidth:true; Layout.fillHeight:true; clip:true; contentWidth:availableWidth
            ColumnLayout { width:scroll.availableWidth; spacing:16; opacity:pageMotion.progress; transform:Translate { x:root.tokens.reduceMotion?0:18*(1-pageMotion.progress) }
                Rectangle { Layout.fillWidth:true; visible:typeof identityLab!=="undefined"&&(root.section===""||root.section==="Security & privacy"); radius:root.tokens.radius; color:root.tokens.surface; implicitHeight:84
                    UI.OverlayRow { anchors.fill:parent; tokens:root.tokens; grouped:true; text:"Spyder ID"; detail:root.tokens.tr("Spyder ID · Security Mode"); iconKey:"security"; onClicked:root.identityRequested() }
                }
                Repeater { model:root.section!==""?[]:[Model.sections.slice(0,4),Model.sections.slice(4,8),Model.sections.slice(8)]
                    delegate:Rectangle { id:group; required property var modelData; Layout.fillWidth:true; radius:root.tokens.radius; color:root.tokens.surface; implicitHeight:groupRows.implicitHeight; visible:groupRows.implicitHeight>0; clip:true
                        ColumnLayout { id:groupRows; width:parent.width; spacing:0
                            Repeater { model:group.modelData.filter(x=>{const q=query.text.toLowerCase().trim();return !q || (x.join(" ")+" "+root.tokens.tr(x[0])+" "+root.tokens.tr(x[1])).toLowerCase().includes(q)})
                                delegate:ColumnLayout { required property var modelData; required property int index; Layout.fillWidth:true; spacing:0
                                    Rectangle { Layout.fillWidth:true; Layout.leftMargin:54; Layout.rightMargin:16; implicitHeight:1; visible:index>0; color:root.tokens.outline; opacity:0.35 }
                                    UI.OverlayRow { Layout.fillWidth:true; tokens:root.tokens; grouped:true; text:modelData[0]; detail:modelData[1]; iconKey:Model.iconKey(modelData[0]); onClicked:root.navigate(modelData[0]) }
                                }
                            }
                        }
                    }
                }
                Rectangle { Layout.fillWidth:true; visible:root.section==="General management"; color:root.tokens.surface; radius:root.tokens.radius; implicitHeight:104
                    ColumnLayout { anchors.fill:parent; anchors.margins:12
                        Text { text:root.tokens.local("Язык системы","System language"); font.family:root.tokens.fontFamily; color:root.tokens.ink; font.pixelSize:16 }
                        RowLayout { Layout.fillWidth:true
                            UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; prominent:root.tokens.language==="ru"; text:"Русский"; onClicked:root.tokens.language="ru" }
                            UI.ActionPill { Layout.fillWidth:true; tokens:root.tokens; prominent:root.tokens.language==="en"; text:"English"; onClicked:root.tokens.language="en" }
                        }
                    }
                }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Display"; tokens:root.tokens; text:root.tokens.tr(root.tokens.dark?"Light appearance":"Dark appearance"); onClicked:root.tokens.dark=!root.tokens.dark }
                Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; visible:root.section==="Display"; text: root.tokens.tr("Screen brightness"); color:root.tokens.ink }
                Slider { id:brightness; Layout.fillWidth:true; visible:root.section==="Display"; enabled:!!root.backlight.writable_mount && !deviceApi.busy; from:5; to:100; stepSize:1; value:root.backlight.percent===undefined?5:Math.max(5,root.backlight.percent) }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Display"; tokens:root.tokens; text: root.tokens.tr("Apply brightness · ")+Math.round(brightness.value)+"%"; enabled:brightness.enabled; onClicked:deviceApi.brightness(Math.round(brightness.value)) }
                Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; visible:root.section==="Display"&&!brightness.enabled; text:deviceApi.busy?"Reading device…":"Hardware control unavailable or read-only"; color:root.tokens.muted; wrapMode:Text.WordWrap }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Gestures & navigation"||root.section==="Accessibility"; tokens:root.tokens; text:root.tokens.tr(root.tokens.reduceMotion?"Enable motion":"Reduce motion"); onClicked:root.tokens.reduceMotion=!root.tokens.reduceMotion }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Accessibility"; tokens:root.tokens; text:root.tokens.tr(root.reducedTransparency?"Enable transparency":"Reduce transparency"); onClicked:root.transparencyRequested(!root.reducedTransparency) }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section==="Lock screen"; tokens:root.tokens; text: root.tokens.tr("Open preview"); onClicked:root.lockRequested() }
                Repeater { model:Model.rows(root.section,root.deviceData)
                    delegate:Rectangle { required property var modelData; Layout.fillWidth:true; implicitHeight:details.implicitHeight+24; color:root.tokens.surface; radius:root.tokens.radius
                        ColumnLayout { id:details; anchors.left:parent.left; anchors.right:parent.right; anchors.top:parent.top; anchors.margins:12; spacing:4
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.n); font.pixelSize:14; color:root.tokens.muted; wrapMode:Text.WordWrap }
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.v); color:root.tokens.ink; font.pixelSize:17; wrapMode:Text.WordWrap }
                        }
                    }
                }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section!==""; tokens:root.tokens; text: root.tokens.tr("Refresh device data"); enabled:!deviceApi.busy; onClicked:deviceApi.refreshNow(false) }
                Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; visible:root.section!==""; text:root.tokens.tr(deviceApi.message); color:root.tokens.muted; wrapMode:Text.WordWrap }
                Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; visible:root.section===""; text: root.tokens.tr("Foundation · appearance preferences"); color:root.tokens.muted; wrapMode:Text.WordWrap }
            }
        }
    }
}
