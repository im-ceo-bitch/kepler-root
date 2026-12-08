import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
Item {
    id: root
    required property QtObject tokens
    required property var snapshot
    required property var telemetry
    property int page: pages.currentIndex
    readonly property int dockHeight: 112
    implicitHeight: dockHeight
    Rectangle { anchors.fill: parent; color: root.tokens.surface; radius: root.tokens.radius; border.color:root.tokens.outline; border.width:1 }
    SwipeView {
        id:pages; anchors.fill:parent; anchors.margins:12; anchors.bottomMargin:24; clip:true
        interactive: true
        Repeater {
            model: 3
            delegate: Item {
                required property int index
                readonly property var pageData: root.pageModels[index]
                ColumnLayout { anchors.fill:parent; spacing:5
                    Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(pageData.title); color:root.tokens.ink; font.pixelSize:15; font.weight:Font.DemiBold }
                    RowLayout { Layout.fillWidth:true; Layout.fillHeight:true; spacing:4
                        Repeater { model:pageData.values; delegate:ColumnLayout { required property var modelData; Layout.fillWidth:true; Layout.minimumWidth:0; spacing:2
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.v); color:root.tokens.ink; font.pixelSize:15; font.weight:Font.DemiBold; elide:Text.ElideRight }
                            Text { font.family: root.tokens.fontFamily; Layout.fillWidth:true; text:root.tokens.tr(modelData.n); color:root.tokens.muted; font.pixelSize:11; elide:Text.ElideRight }
                        } }
                    }
                }
            }
        }
    }
    readonly property var pageModels: [
                {title:"System overview", values:[{n:"CPU",v:root.metric((root.telemetry.cpu_load||{}).cpu,"%")},{n:"RAM",v:root.metric(root.snapshot.memory_used_kib==null?null:Math.round(root.snapshot.memory_used_kib/1024)," MiB")},{n:"Thermal",v:root.metric(root.snapshot.max_thermal_c,"°")},{n:"Battery",v:root.metric(root.snapshot.battery_percent,"%")}]},
                {title:"Power & thermal",values:[{n:"Charge",v:root.metric(root.snapshot.battery_percent,"%")},{n:"Temperature",v:root.metric(root.snapshot.max_thermal_c,"°C")},{n:"State",v:((root.telemetry.battery||[])[0]||{}).status||"—"}]},
                {title:"Connectivity",values:[{n:"Wi-Fi",v:root.telemetry.lab_wifi===undefined?"—":root.telemetry.lab_wifi?"On":"Off"},{n:"Bluetooth",v:root.telemetry.lab_bluetooth===undefined?"—":root.telemetry.lab_bluetooth?"On":"Off"},{n:"Sound",v:root.metric(root.telemetry.lab_volume,"%")}]}
    ]
    function metric(v,s) { return v===undefined||v===null?"—":String(v)+s }
    PageIndicator { anchors.bottom:parent.bottom; anchors.bottomMargin:3; anchors.horizontalCenter:parent.horizontalCenter; count:pages.count; currentIndex:pages.currentIndex; interactive:false }
}
