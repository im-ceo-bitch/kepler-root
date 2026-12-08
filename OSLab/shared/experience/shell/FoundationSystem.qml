import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as UI
import "../core-motion" as Motion
import "SettingsModel.js" as M
Item {
    id:root
    required property QtObject tokens
    required property var snapshot
    required property string status
    signal refreshRequested()
    signal backRequested()
    property string section:""
    readonly property var deviceData:deviceApi.data || ({})
    property var history:[]
    readonly property var detailRows: root.rows()
    property bool live:true
    Motion.MotionDriver { id:pageMotion; progress:1 }
    function refreshData(force) { if(force) deviceApi.refreshNow(section==="Processes"); else if(section==="Processes") deviceApi.refreshProcesses(); else deviceApi.refresh() }
    function navigate(s){section=s;scroll.contentItem.contentY=0;pageMotion.snap(0);pageMotion.settle(0,1,0,width,240,tokens.reduceMotion);root.refreshData(false)}
    function back(){if(section!==""){navigate("");return true}return false}
    function val(v,u){return M.value(v,u)}
    function rows(){const d=deviceData,b=(d.battery||[])[0]||{},mem=d.memory||{},load=d.cpu_load||{};
        switch(section){
        case "Processor":return Object.keys(load).map(k=>M.kv(k,val(load[k],"%"))).concat((d.cpu_policies||[]).map(x=>M.kv(x.name,val(x.frequency_khz," kHz")+" · "+val(x.governor))));
        case "Memory":return Object.keys(mem).map(k=>M.kv(k,val(mem[k]," KiB")));
        case "Graphics":return (d.gpu||[]).map(x=>M.kv(x.name,val(x.frequency_hz," Hz"))).concat([M.kv("GPU utilization / FPS","Not measured in this view")]);
        case "Thermal":return (d.thermal||[]).map(x=>M.kv(x.name,val(x.celsius," °C")));
        case "Battery":return M.rows("Battery",d).concat([M.kv("Current",val(b.current_ua," µA")),M.kv("Deep sleep",val(snapshot.sleep_active))]);
        case "Storage":return M.rows("Storage",d);
        case "Processes":return (d.processes_sampled?d.processes||[]:[]).map(x=>M.kv(x.name+" · PID "+x.pid,val(x.rss_kib," KiB RSS")));
        case "Hardware diagnostics":return Object.keys(d.devices||{}).map(k=>M.kv(k,val(d.devices[k]," entries"))).concat([M.kv("Interpretation","Enumeration only — not a functional hardware test")]);
        case "Performance & reliability": {
            const p=d.performance||{}, psi=p.pressure||{}, sleep=p.suspend||{};
            return ["cpu","memory","io"].map(k=>M.kv(k+" pressure · avg10",val(((psi[k]||{}).some||{}).avg10,"%"))).concat([M.kv("Suspend successes",val(sleep.success)),M.kv("Suspend failures",val(sleep.fail)),M.kv("Kernel sleep modes",val(p.sleep_modes)),M.kv("Frame pacing","Requires explicit frame trace"),M.kv("Watchdog","GUI event loop only; not display or hardware verification")]);
        }
        case "System logs":return [M.kv("Pstore entries",val((d.devices||{}).pstore)),M.kv("Crash attribution","Not available; raw logs are not exposed"),M.kv("Kernel",val(d.kernel))];
        default:return [];
        }
    }
    Component.onCompleted:root.refreshData(false)
    Timer { interval:5000; repeat:true; running:root.visible&&root.live&&Qt.application.state===Qt.ApplicationActive; onTriggered:root.refreshData(false) }
    Connections { target:deviceApi; function onChanged(){const v=(root.deviceData.cpu_load||{}).cpu;if(root.visible&&root.live&&root.section===""&&(deviceApi.message==="Live snapshot" || (typeof labSimulation!=="undefined"&&labSimulation))&&v!==undefined){root.history=root.history.concat([v]).slice(-30)}} }
    Rectangle { anchors.fill:parent; color:root.tokens.background }
    ColumnLayout { anchors.fill:parent; anchors.margins:root.tokens.pageMargin; anchors.bottomMargin:34; spacing:12
        RowLayout { Layout.fillWidth:true
            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(root.section||"System"); color:root.tokens.ink; font.pixelSize:32; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
            UI.ActionPill { tokens:root.tokens; text:"↻"; implicitWidth:48; enabled:!deviceApi.busy; onClicked:{root.refreshData(true);root.refreshRequested()} }
        }
        Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(deviceApi.message); color:root.tokens.muted; wrapMode:Text.WordWrap }
        ScrollView { id:scroll; Layout.fillWidth:true; Layout.fillHeight:true; contentWidth:availableWidth; clip:true
            ColumnLayout { width:scroll.availableWidth; spacing:10; opacity:pageMotion.progress; transform:Translate { x:root.tokens.reduceMotion?0:18*(1-pageMotion.progress) }
                Rectangle { Layout.fillWidth:true; visible:root.section===""; implicitHeight:112; radius:root.tokens.radius; color:root.tokens.surface
                    ColumnLayout { anchors.fill:parent; anchors.margins:12
                        Text { font.family: root.tokens.fontFamily; text:"CPU · "+root.val((root.deviceData.cpu_load||{}).cpu,"%"); color:root.tokens.ink; font.pixelSize:22; font.weight:Font.DemiBold }
                        Row { Layout.fillWidth:true; Layout.fillHeight:true; spacing:3
                            Repeater { model:root.section===""?root.history:[]; delegate:Item { required property real modelData; width:Math.max(2,(parent.width-87)/30); height:parent.height; Rectangle { anchors.bottom:parent.bottom; width:parent.width; height:Math.max(1,parent.height*modelData/100); radius:2; color:root.tokens.accent } } }
                        }
                    }
                }
                GridLayout { Layout.fillWidth:true; columns:2; visible:root.section===""; rowSpacing:8; columnSpacing:8
                    Repeater { model:root.section!==""?[]:[{n:"Memory",v:root.snapshot.memory_used_kib==null?"Unavailable":Math.round(root.snapshot.memory_used_kib/1024)+" MiB"},{n:"Thermal",v:root.val(root.snapshot.max_thermal_c," °C")},{n:"Battery",v:root.val(root.snapshot.battery_percent,"%")},{n:"Graphics",v:"Details"},{n:"Processor",v:root.val((root.deviceData.cpu_load||{}).cpu,"%")},{n:"Storage",v:M.mb((root.deviceData.storage||{}).free)+" free"}]
                        delegate:Rectangle { required property var modelData; Layout.fillWidth:true; Layout.minimumWidth:0; implicitHeight:112; radius:root.tokens.radius; color:root.tokens.surface
                            ColumnLayout { anchors.fill:parent; anchors.margins:12; Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.n); font.pixelSize:14; color:root.tokens.muted; wrapMode:Text.WordWrap }
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.v); color:root.tokens.ink; font.pixelSize:21; wrapMode:Text.WordWrap }
                            Item { Layout.fillHeight:true } }
                            TapHandler { onTapped:root.navigate(modelData.n) }
                        }
                    }
                }
                Repeater { model:root.section===""?["Processes","Hardware diagnostics","System logs","Performance & reliability"]:[]; delegate:UI.OverlayRow { required property string modelData; Layout.fillWidth:true; tokens:root.tokens; text:modelData; onClicked:root.navigate(modelData) } }
                UI.ActionPill { Layout.fillWidth:true; visible:root.section===""; tokens:root.tokens; text:root.tokens.tr(root.live?"Pause sampling":"Resume sampling"); onClicked:{root.live=!root.live;if(root.live)root.refreshData(false)} }
                Repeater { model:root.detailRows; delegate:Rectangle { required property var modelData; Layout.fillWidth:true; implicitHeight:info.implicitHeight+24; radius:root.tokens.radius; color:root.tokens.surface
                    ColumnLayout { id:info; anchors.left:parent.left; anchors.right:parent.right; anchors.top:parent.top; anchors.margins:12; Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.n); font.pixelSize:14; color:root.tokens.muted; wrapMode:Text.WordWrap }
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.v); color:root.tokens.ink; font.pixelSize:16; wrapMode:Text.WordWrap } }
                } }
                Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; visible:root.section!==""&&root.detailRows.length===0; text: root.tokens.tr("No data reported by the current kernel"); color:root.tokens.muted; wrapMode:Text.WordWrap }
            }
        }
    }
}
