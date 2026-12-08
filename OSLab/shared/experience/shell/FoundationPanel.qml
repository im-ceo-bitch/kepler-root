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
    signal removeRequested(string name)
    signal lockRequested()
    signal wallpaperRequested()
    readonly property bool simulation: typeof labSimulation !== "undefined" && labSimulation
    readonly property var telemetry: deviceApi.data || ({})
    property date clock: new Date()
    Timer { interval:15000; repeat:true; running:root.visible&&root.mode==="notifications"; onTriggered:root.clock=new Date() }
    function metric(v,u) { return v===undefined||v===null?"—":String(v)+u }
    function l(ru,en) { return tokens.local(ru,en) }
    Rectangle { anchors.fill:parent; radius:root.mode==="side"?28:0; color:root.tokens.background; opacity:root.mode==="notifications"?0.86:0.96 }
    UI.SpyderWallpaper { anchors.fill:parent; tokens:root.tokens; visible:root.mode==="notifications" }
    ScrollView { id:scroll; anchors.fill:parent; anchors.margins:root.tokens.pageMargin; anchors.bottomMargin:32; clip:true; contentWidth:availableWidth
        ColumnLayout { width:scroll.availableWidth; spacing:14
            RowLayout { Layout.fillWidth:true
                Text { Layout.fillWidth:true; font.family:root.tokens.fontFamily; text:root.mode==="control"?root.l("Управление","Control Center"):root.mode==="recent"?root.l("Недавние","Recent"):root.mode==="notifications"?root.l("Уведомления","Notifications"):root.l("Виджеты","Widgets"); color:root.tokens.ink; font.pixelSize:26; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
                UI.ActionPill { tokens:root.tokens; text:"×"; implicitWidth:44; onClicked:root.closeRequested() }
            }
            Text { Layout.fillWidth:true; visible:root.simulation; font.family:root.tokens.fontFamily; text:root.l("Симуляция · функции Lab","Simulation · Lab functions"); color:root.tokens.muted; font.pixelSize:12; wrapMode:Text.WordWrap }
            // Shared telemetry is read from the same adapter as Pulse and System.
            GridLayout { Layout.fillWidth:true; visible:root.mode==="side"; columns:1; rowSpacing:10
                Repeater { model:root.mode!=="side"?[]:[{n:root.l("Аккумулятор","Battery"),v:root.metric(root.snapshot.battery_percent,"%"),icon:"battery_100"},{n:root.l("Температура","Temperature"),v:root.metric(root.snapshot.max_thermal_c,"°C"),icon:"thermometer"},{n:"CPU",v:root.metric((root.telemetry.cpu_load||{}).cpu,"%"),icon:"waveform"},{n:root.l("Оперативная память","Memory"),v:root.metric(root.snapshot.memory_used_kib==null?null:Math.round(root.snapshot.memory_used_kib/1024)," MiB"),icon:"chart_bar"},{n:root.l("Безопасность","Security"),v:typeof identityLab!=="undefined"&&identityLab.profile.mode==="sovereign"?root.l("Суверенный","Sovereign"):typeof identityLab!=="undefined"&&identityLab.state==="ready"?root.l("Стандартный","Standard"):"—",icon:"shield"}]
                    delegate:Rectangle { required property var modelData; Layout.fillWidth:true; implicitHeight:95; color:root.tokens.surface; radius:root.tokens.radius
                        ColumnLayout { anchors.fill:parent; anchors.margins:14; spacing:4
                            RowLayout { Layout.fillWidth:true; UI.SpyderIcon { name:modelData.icon; color:root.tokens.accent; font.pixelSize:20 } Text { Layout.fillWidth:true; text:modelData.n; font.family:root.tokens.fontFamily; font.pixelSize:13; color:root.tokens.muted; wrapMode:Text.WordWrap } }
                            Text { Layout.fillWidth:true; text:modelData.v; font.family:root.tokens.fontFamily; font.pixelSize:23; font.weight:Font.DemiBold; color:root.tokens.ink; wrapMode:Text.WordWrap }
                        }
                    }
                }
            }
            GridLayout { Layout.fillWidth:true; visible:root.mode==="control"; columns:2; columnSpacing:10; rowSpacing:10
                Repeater { model:root.mode!=="control"?[]:[{n:"Wi-Fi",key:"Wi-Fi",icon:"wifi",on:root.telemetry.lab_wifi},{n:"Bluetooth",key:"Bluetooth",icon:"bluetooth",on:root.telemetry.lab_bluetooth}]
                    delegate:AbstractButton { required property var modelData; Layout.fillWidth:true; Layout.preferredHeight:94; enabled:root.simulation; onClicked:deviceApi.toggleControl(modelData.key); Accessible.name:modelData.n
                        background:Rectangle { radius:root.tokens.radius; color:modelData.on?root.tokens.accent:root.tokens.surface; opacity:parent.down?0.75:1 }
                        contentItem:ColumnLayout { spacing:4
                            UI.SpyderIcon { name:modelData.icon; color:modelData.on?"white":root.tokens.ink; font.pixelSize:25 }
                            Text { Layout.fillWidth:true; text:modelData.n; font.family:root.tokens.fontFamily; color:modelData.on?"white":root.tokens.ink; font.pixelSize:14; wrapMode:Text.WordWrap }
                            Text { text:modelData.on?root.l("Вкл.","On"):root.l("Выкл.","Off"); color:modelData.on?"white":root.tokens.muted; font.family:root.tokens.fontFamily; font.pixelSize:11 }
                        }
                    }
                }
                UI.VerticalControl { Layout.fillWidth:true; Layout.preferredHeight:184; tokens:root.tokens; iconName:"sun_max"; label:root.l("Яркость","Brightness"); available:root.simulation||!!(root.telemetry.brightness||{}).writable_mount; minimum:5; value:(root.telemetry.brightness||{}).percent===undefined?0:(root.telemetry.brightness||{}).percent; onChangeRequested:v=>deviceApi.brightness(v) }
                UI.VerticalControl { Layout.fillWidth:true; Layout.preferredHeight:184; tokens:root.tokens; iconName:value===0?"speaker_slash":"speaker_2"; label:root.l("Громкость","Volume"); available:root.simulation; value:root.telemetry.lab_volume||0; onChangeRequested:v=>deviceApi.volume(v) }
                Text { Layout.alignment:Qt.AlignHCenter; font.family:root.tokens.fontFamily; text:root.l("Яркость","Brightness"); color:root.tokens.muted; font.pixelSize:13 }
                Text { Layout.alignment:Qt.AlignHCenter; font.family:root.tokens.fontFamily; text:root.l("Громкость","Volume"); color:root.tokens.muted; font.pixelSize:13 }
            }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.dark?"Light appearance":"Dark appearance"; onClicked:root.tokens.dark=!root.tokens.dark }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.reduceMotion?"Enable motion":"Reduce motion"; onClicked:root.tokens.reduceMotion=!root.tokens.reduceMotion }
            UI.ActionPill { visible:root.mode==="control"; Layout.fillWidth:true; tokens:root.tokens; text:root.l("Экран блокировки","Lock screen preview"); onClicked:root.lockRequested() }
            Text { Layout.fillWidth:true; visible:root.mode==="notifications"; font.family:root.tokens.fontFamily; horizontalAlignment:Text.AlignHCenter; text:Qt.formatTime(root.clock,"HH:mm"); color:root.tokens.ink; font.pixelSize:64; font.weight:Font.Light }
            Text { Layout.fillWidth:true; visible:root.mode==="notifications"; font.family:root.tokens.fontFamily; horizontalAlignment:Text.AlignHCenter; text:root.clock.toLocaleDateString(Qt.locale(root.tokens.dateLocale),"dddd, d MMMM"); color:root.tokens.muted; font.pixelSize:16 }
            Rectangle { Layout.fillWidth:true; visible:root.mode==="notifications"; implicitHeight:90; radius:root.tokens.radius; color:root.tokens.surface
                ColumnLayout { anchors.fill:parent; anchors.margins:14
                    Text { Layout.fillWidth:true; text:root.l("Нет уведомлений","No notifications"); color:root.tokens.ink; font.family:root.tokens.fontFamily; font.pixelSize:17; font.weight:Font.DemiBold }
                    Text { Layout.fillWidth:true; text:root.l("Служба уведомлений ещё не подключена к Lab.","Notification service is not connected to Lab yet."); color:root.tokens.muted; font.family:root.tokens.fontFamily; wrapMode:Text.WordWrap; font.pixelSize:12 }
                }
            }
            Text { Layout.fillWidth:true; visible:root.mode==="recent"; font.family:root.tokens.fontFamily; text:root.l("История приложений · без фоновых снимков","App history · no background snapshots"); color:root.tokens.muted; wrapMode:Text.WordWrap; font.pixelSize:12 }
            Repeater { model:root.mode==="recent"?root.entries:[]
                delegate:Rectangle { id:recentCard; required property string modelData; Layout.fillWidth:true; implicitHeight:150; radius:root.tokens.radius; color:root.tokens.surface
                    ColumnLayout { anchors.centerIn:parent; UI.SpyderIcon { Layout.alignment:Qt.AlignHCenter; name:recentCard.modelData==="settings"?"gear":"waveform"; font.pixelSize:38; color:root.tokens.ink } Text { text:root.tokens.tr(recentCard.modelData==="settings"?"Settings":"System"); font.family:root.tokens.fontFamily; color:root.tokens.ink; font.pixelSize:17 } }
                    TapHandler { onTapped:root.appRequested(recentCard.modelData) }
                    DragHandler { target:null; xAxis.enabled:false; yAxis.enabled:true; property real dy:0; onActiveChanged:{if(active)dy=0;else if(dy< -45)root.removeRequested(recentCard.modelData)} onActiveTranslationChanged:if(active)dy=activeTranslation.y; onCanceled:dy=0 }
                }
            }
            Text { visible:root.mode==="recent"&&root.entries.length===0; text:root.l("Нет недавних приложений","No recent applications"); font.family:root.tokens.fontFamily; color:root.tokens.muted }
            UI.ActionPill { visible:root.mode==="recent"; Layout.fillWidth:true; tokens:root.tokens; text:root.l("Очистить историю","Clear history"); enabled:root.entries.length>0; onClicked:root.clearRequested() }
            Item { implicitHeight:24 }
        }
    }
}
