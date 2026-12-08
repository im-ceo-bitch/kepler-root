import QtQuick
import QtQuick.Controls
Item {
    id: root
    required property QtObject tokens
    property string iconName: "sun_max"
    property string label: ""
    property real value: 0
    property int minimum: 0
    property bool available: true
    signal changeRequested(int value)
    implicitWidth: 84; implicitHeight: 174
    opacity: available ? 1 : 0.55
    Rectangle {
        anchors.fill: parent; radius: Math.min(width/2, 28); color: root.tokens.glass
        Rectangle {
            anchors.bottom:parent.bottom; width:parent.width; height:parent.height * Math.max(0,Math.min(100,root.value))/100
            radius:Math.min(28,height/2); color:root.tokens.dark?"#F4F4F7":"#53535A"
        }
        SpyderIcon { anchors.horizontalCenter:parent.horizontalCenter; anchors.bottom:parent.bottom; anchors.bottomMargin:14; name:root.iconName; color:root.value>30?(root.tokens.dark?"#242428":"#FFFFFF"):root.tokens.ink }
        Text { anchors.top:parent.top; anchors.topMargin:13; anchors.horizontalCenter:parent.horizontalCenter; text:Math.round(root.value)+"%"; color:root.value>85?(root.tokens.dark?"#242428":"#FFFFFF"):root.tokens.ink; font.family:root.tokens.fontFamily; font.pixelSize:13; font.weight:Font.DemiBold }
    }
    MouseArea {
        anchors.fill:parent; enabled:root.available; preventStealing:true
        function apply(y) { root.changeRequested(Math.round(Math.max(root.minimum,Math.min(100,100*(1-y/height))))) }
        onPressed: mouse=>apply(mouse.y)
        onPositionChanged: mouse=>{if(pressed)apply(mouse.y)}
    }
    Accessible.role: Accessible.Slider
    Accessible.name: root.label
    Accessible.description: Math.round(root.value)+"%"
}
