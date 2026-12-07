import QtQuick

QtObject {
    property bool dark: true
    property bool reduceMotion: false
    readonly property color background: dark ? "#111113" : "#F5F5F7"
    readonly property color surface: dark ? "#202024" : "#FFFFFF"
    readonly property color glass: dark ? "#303035" : "#E8E8ED"
    readonly property color ink: dark ? "#F6F6F8" : "#17171A"
    readonly property color muted: dark ? "#B0B0BA" : "#595963"
    readonly property color outline: dark ? "#505058" : "#D3D3DA"
    readonly property color accent: dark ? "#FF6576" : "#B92339"
    readonly property int radius: 24
    readonly property int touch: 48
    readonly property int transitionMs: reduceMotion ? 0 : 240
    readonly property int pageMargin: 20
    readonly property int appIcon: 68
}
