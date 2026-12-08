import QtQuick
import "Strings.js" as Strings

QtObject {
    property bool dark: true
    property string language: "ru"
    readonly property string fontFamily: typeof spyderFontFamily !== "undefined" ? spyderFontFamily : "Inter Variable"
    function tr(s) { return Strings.translate(s,language) }
    function local(ru,en) { return language==="ru" ? ru : en }
    readonly property string dateLocale: language==="ru"?"ru_RU":"en_US"
    property bool reduceMotion: false
    readonly property color background: dark ? "#111113" : "#F2F2F7"
    readonly property color surface: dark ? "#202024" : "#FFFFFF"
    readonly property color glass: dark ? "#303035" : "#E8E8ED"
    readonly property color ink: dark ? "#F6F6F8" : "#17171A"
    readonly property color muted: dark ? "#B0B0BA" : "#595963"
    readonly property color outline: dark ? "#505058" : "#D3D3DA"
    readonly property color accent: dark ? "#FF6576" : "#B92339"
    readonly property int radius: 28
    readonly property int touch: 54
    readonly property int transitionMs: reduceMotion ? 0 : 240
    readonly property int pageMargin: 16
    readonly property int appIcon: 68
}
