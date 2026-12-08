import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components" as Components

// Presentation only: this item never authorizes, unlocks or handles credentials.
// Host must supply authoritative session state and keep protected surfaces absent.
Item {
    id: root
    required property QtObject tokens
    property int wallpaperStyle:0
    signal sleepRequested()
    property bool authAvailable: false
    property bool authPending: false
    property int batteryPercent: -1
    property date clock: new Date()
    property bool clockRunning: visible
    signal authenticationRequested()
    signal isolationRequested()
    property bool isolationAvailable: false
    signal previewDismissRequested()
    property bool preview: false
    property bool editing: false
    property int clockWeight: Font.Light
    property color clockColor: tokens.ink
    signal wallpaperRequested(int style)
    Accessible.name: "Spyder lock screen"
    function requestAuthentication() {
        if (!authAvailable || authPending || preview) return false
        authenticationRequested()
        return true
    }
    function requestIsolation() {
        if (!isolationAvailable || preview) return false
        isolationRequested()
        return true
    }
    Timer {
        interval: 1000; running: root.clockRunning && root.visible
        repeat: true; triggeredOnStart: true
        onTriggered: root.clock = new Date()
    }
    Components.SpyderWallpaper { anchors.fill:parent; tokens:root.tokens; style:root.wallpaperStyle
        TapHandler { onDoubleTapped:root.sleepRequested(); onLongPressed:if(root.preview)root.editing=true }
    }
    // Static ornament, no blur, shader or persistent animation.
    Item {
        width: Math.min(parent.width * 0.82, 300); height: width
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        opacity: root.tokens.dark ? 0.35 : 0.17
        Repeater {
            model: [0.65, 0.82, 1.0]
            Rectangle {
                required property real modelData
                width: parent.width * modelData; height: width
                anchors.centerIn: parent; radius: width / 2
                color: "transparent"; border.width: 1; border.color: root.tokens.outline
            }
        }
    }
    ColumnLayout {
        anchors.fill: parent; anchors.margins: 18; spacing: 12
        RowLayout {
            Layout.fillWidth: true
            Text { font.family: root.tokens.fontFamily; text: "SPYDER"; font.pixelSize: 12; font.letterSpacing: 3; color: root.tokens.muted }
            Item { Layout.fillWidth: true }
            Text { font.family: root.tokens.fontFamily; text: root.batteryPercent >= 0 && root.batteryPercent <= 100 ? root.batteryPercent + "%" : root.tokens.tr("Battery —"); color: root.tokens.muted; font.pixelSize: 12 }
        }
        Item { Layout.fillHeight: true; Layout.minimumHeight: 0 }
        Text { font.family: root.tokens.fontFamily;
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: root.clock.toLocaleDateString(Qt.locale(root.tokens.dateLocale),"dddd, d MMMM")
            color: root.tokens.muted; font.pixelSize: 15
            elide: Text.ElideRight
        }
        Text { font.family: root.tokens.fontFamily;
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: Qt.formatTime(root.clock, "HH:mm")
            color: root.clockColor; font.pixelSize: Math.min(82, root.width * 0.22, root.height * 0.15)
            font.weight: root.clockWeight
        }
        Rectangle {
            Layout.alignment: Qt.AlignHCenter; width: 44; height: 44; radius: 16
            color: root.tokens.surface; border.width: 1; border.color: root.tokens.outline
            Text { font.family: root.tokens.fontFamily; anchors.centerIn: parent; text: "◆"; color: root.tokens.accent; font.pixelSize: 22 }
        }
        Text { font.family: root.tokens.fontFamily;
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: root.tokens.tr("Private by design.")
            font.pixelSize: 22; font.weight: Font.DemiBold; color: root.tokens.ink
            wrapMode: Text.WordWrap
        }
        Text { font.family: root.tokens.fontFamily;
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: root.tokens.tr(root.preview ? "Engineering preview · no device lock" : root.authPending ? "Waiting for authentication" : root.authAvailable ? "Authenticate to continue" : "Authentication service unavailable")
            font.pixelSize: 12; color: root.tokens.muted; wrapMode: Text.WordWrap
        }
        Item { Layout.fillHeight: true; Layout.minimumHeight: 0 }
        Components.ActionPill {
            Layout.fillWidth: true; tokens: root.tokens; prominent: true
            text: root.preview ? root.tokens.local("Открыть", "Open") : root.tokens.tr(root.authPending ? "Waiting…" : "Authenticate")
            enabled: root.preview || (root.authAvailable && !root.authPending)
            onClicked: { if (root.preview) root.previewDismissRequested(); else root.requestAuthentication() }
        }
        Components.ActionPill { Layout.fillWidth:true; tokens:root.tokens; visible:root.preview; text:root.tokens.local("Настроить","Customize"); onClicked:root.editing=true }
        Components.ActionPill {
            Layout.fillWidth: true; tokens: root.tokens; visible:!root.preview
            text: root.tokens.tr("Request isolation"); enabled: root.isolationAvailable && !root.preview
            onClicked: root.requestIsolation()
        }
        Item { Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 180; Layout.preferredHeight: 32
            Rectangle { anchors.horizontalCenter:parent.horizontalCenter; anchors.bottom:parent.bottom; anchors.bottomMargin:8; width:88; height:4; radius:2; color:root.tokens.muted }
            DragHandler { target:null; enabled:root.preview && !root.editing; xAxis.enabled:false; yAxis.enabled:true; property real upward:0
                onActiveChanged: { if(active) upward=0; else if(upward>38) root.previewDismissRequested() }
                onActiveTranslationChanged: if(active) upward=-activeTranslation.y
                onCanceled:upward=0
            }
        }
    }
    Rectangle { anchors.fill:parent; color:root.tokens.background; visible:root.preview&&root.editing; z:5
        ColumnLayout { anchors.fill:parent; anchors.margins:20; spacing:14
            Text { Layout.fillWidth:true; text:root.tokens.local("Экран блокировки","Lock screen"); color:root.tokens.ink; font.family:root.tokens.fontFamily; font.pixelSize:28; font.weight:Font.DemiBold; wrapMode:Text.WordWrap }
            Rectangle { Layout.alignment:Qt.AlignHCenter; Layout.preferredWidth:Math.min(root.width*0.65,220); Layout.fillHeight:true; Layout.maximumHeight:320; radius:28; clip:true; color:root.tokens.surface
                Components.SpyderWallpaper { anchors.fill:parent; tokens:root.tokens; style:root.wallpaperStyle }
                Column { anchors.top:parent.top; anchors.topMargin:24; anchors.horizontalCenter:parent.horizontalCenter; spacing:4
                    Text { anchors.horizontalCenter:parent.horizontalCenter; text:root.clock.toLocaleDateString(Qt.locale(root.tokens.dateLocale),"d MMMM"); color:root.clockColor; font.family:root.tokens.fontFamily }
                    Text { anchors.horizontalCenter:parent.horizontalCenter; text:Qt.formatTime(root.clock,"HH:mm"); color:root.clockColor; font.family:root.tokens.fontFamily; font.weight:root.clockWeight; font.pixelSize:42 }
                }
                DragHandler { target:null; xAxis.enabled:true; yAxis.enabled:false; property real dx:0; onActiveChanged:{if(active)dx=0;else if(Math.abs(dx)>45)root.wallpaperRequested((root.wallpaperStyle+1)%2)} onActiveTranslationChanged:if(active)dx=activeTranslation.x; onCanceled:dx=0 }
            }
            Components.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.local("Сменить обои","Change wallpaper"); onClicked:root.wallpaperRequested((root.wallpaperStyle+1)%2) }
            Components.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.local("Начертание часов","Clock weight"); onClicked:root.clockWeight=root.clockWeight===Font.Light?Font.DemiBold:Font.Light }
            Components.ActionPill { Layout.fillWidth:true; tokens:root.tokens; text:root.tokens.local("Цвет часов","Clock color"); onClicked:root.clockColor=root.clockColor===root.tokens.accent?root.tokens.ink:root.tokens.accent }
            Components.ActionPill { Layout.fillWidth:true; tokens:root.tokens; prominent:true; text:root.tokens.tr("Done"); onClicked:root.editing=false }
        }
    }

}
