import QtQuick
import "../design-system/IconMap.js" as Icons
Text {
    property string name: "info"
    text: Icons.glyph(name)
    font.family: typeof spyderIconFamily !== "undefined" ? spyderIconFamily : "CupertinoIcons"
    font.pixelSize: 24
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    Accessible.ignored: true
}
