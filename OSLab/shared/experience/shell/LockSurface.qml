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
    Components.SpyderWallpaper { anchors.fill:parent; tokens:root.tokens; style:root.wallpaperStyle; TapHandler { onDoubleTapped:root.sleepRequested() } }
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
            Text { text: "SPYDER"; font.pixelSize: 12; font.letterSpacing: 3; color: root.tokens.muted }
            Item { Layout.fillWidth: true }
            Text { text: root.batteryPercent >= 0 && root.batteryPercent <= 100 ? root.batteryPercent + "%" : "Battery —"; color: root.tokens.muted; font.pixelSize: 12 }
        }
        Item { Layout.fillHeight: true; Layout.minimumHeight: 0 }
        Text {
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: Qt.formatDate(root.clock, "dddd, d MMMM")
            color: root.tokens.muted; font.pixelSize: 15
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: Qt.formatTime(root.clock, "HH:mm")
            color: root.tokens.ink; font.pixelSize: Math.min(82, root.width * 0.22, root.height * 0.15)
            font.weight: Font.Light
        }
        Rectangle {
            Layout.alignment: Qt.AlignHCenter; width: 44; height: 44; radius: 16
            color: root.tokens.surface; border.width: 1; border.color: root.tokens.outline
            Text { anchors.centerIn: parent; text: "◆"; color: root.tokens.accent; font.pixelSize: 22 }
        }
        Text {
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: "Private by design."
            font.pixelSize: 22; font.weight: Font.DemiBold; color: root.tokens.ink
            wrapMode: Text.WordWrap
        }
        Text {
            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
            text: root.preview ? "Engineering preview · no device lock" : root.authPending ? "Waiting for authentication" : root.authAvailable ? "Authenticate to continue" : "Authentication service unavailable"
            font.pixelSize: 12; color: root.tokens.muted; wrapMode: Text.WordWrap
        }
        Item { Layout.fillHeight: true; Layout.minimumHeight: 0 }
        Components.ActionPill {
            Layout.fillWidth: true; tokens: root.tokens; prominent: true
            text: root.preview ? "Exit preview" : root.authPending ? "Waiting…" : "Authenticate"
            enabled: root.preview || (root.authAvailable && !root.authPending)
            onClicked: { if (root.preview) root.previewDismissRequested(); else root.requestAuthentication() }
        }
        Components.ActionPill {
            Layout.fillWidth: true; tokens: root.tokens
            text: "Request isolation"; enabled: root.isolationAvailable && !root.preview
            onClicked: root.requestIsolation()
        }
        Rectangle { Layout.alignment: Qt.AlignHCenter; width: 88; height: 4; radius: 2; color: root.tokens.muted }
    }
}
