import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import "../core-motion" as CoreMotion

// Standalone UI preview adapter. Uses Qt's native animation/effect components,
// no custom render backend, frame clock, system gesture grab, or security engine.
FocusScope {
    id: root
    required property QtObject tokens
    required property QtObject profile
    property bool reduceTransparency: false
    property bool effectsAvailable: true
    property real progress: 0
    property string panel: ""
    property string side: "left" // left, right, top
    property bool desiredOpen: false
    property bool dragging: false
    property real dragOrigin: 0
    property bool dragWasOpen: false
    property bool active: panel !== ""
    property alias baseContent: baseLoader.sourceComponent
    property alias panelContent: menuLoader.sourceComponent
    property alias panelItem: menuLoader.item
    readonly property bool blurActive: active && effectsAvailable && !reduceTransparency && !tokens.reduceMotion && width*height <= 500000
    readonly property bool menuBlurActive: blurActive && progress < 0.92 && progress > 0
    readonly property real bg: profile.background(progress)
    readonly property real mp: profile.menuPosition(progress)
    readonly property real menuWidth: side === "top" ? width : profile.panelWidth(width)
    signal closed()
    signal opened()
    signal navigateRequested(string name)
    function open(name, edge, interactive) {
        if (!name || ["left","right","top"].indexOf(edge)<0 || (active && panel!==name)) return false
        if (!active) { panel=name; side=edge; progress=0 }
        if (interactive) beginDrag(); else finish(true)
        return true
    }
    function beginDrag() { motion.stop(); dragOrigin=progress; dragWasOpen=desiredOpen; dragging=true }
    function dragDistance() { return Math.max(1,Math.min(profile.dragDistance,(side==="top"?height:width)*0.75)) }
    function drag(delta) { if(dragging) progress=motion.drag(dragOrigin,delta,dragDistance()) }
    function endDrag(velocity) {
        if(!dragging) return
        const d=Math.max(1,Math.min(profile.dragDistance,(side==="top"?height:width)*0.75))
        finish(motion.destination(progress,velocity,d,dragWasOpen),velocity)
    }
    function cancelDrag() { if(dragging) finish(dragWasOpen) }
    function close() { if(active) finish(false) }
    function finish(openedState,velocity) {
        motion.stop(); dragging=false; desiredOpen=openedState
        const target=openedState?1:0
        if(Math.abs(progress-target)<0.0001) { progress=target; settled(); return }
        motion.settle(progress,target,velocity || 0,dragDistance(),openedState?profile.openMs:profile.closeMs,tokens.reduceMotion)
    }
    function settled() {
        if(!desiredOpen) { panel=""; progress=0; closed() }
        else { menuScope.forceActiveFocus(); opened() }
    }
    function reset() { motion.stop(); dragging=false; desiredOpen=false; progress=0; panel="" }
    CoreMotion.MotionDriver {
        id: motion
        onProgressChanged: if (active || !root.dragging) root.progress=progress
        onSettled: root.settled()
    }
    Loader {
        id: baseLoader; anchors.fill: parent
        enabled: !root.active
        layer.enabled: root.blurActive
        layer.effect: MultiEffect { blurEnabled: true; blurMax: 32; blur: root.profile.backdropRadius/32*root.bg; autoPaddingEnabled: false }
    }
    // Reference tint precedes the menu. Opaque fallback never pretends to be blur.
    Rectangle {
        anchors.fill: parent; visible: root.active
        color: root.tokens.dark ? "#000000" : "#ffffff"
        opacity: root.reduceTransparency || !root.effectsAvailable ? 0.97*root.bg : 0.62*root.bg
    }
    Rectangle {
        anchors.fill: parent; visible: root.active && root.effectsAvailable && !root.reduceTransparency
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: root.tokens.dark ? "#b3212121" : "#b3d4d4d4" }
            GradientStop { position: 0.62; color: root.tokens.dark ? "#78000000" : "#78ffffff" }
            GradientStop { position: 1; color: root.tokens.dark ? "#24000000" : "#24ffffff" }
        }
        rotation: root.side==="right"?180:0; opacity: root.bg
    }
    MouseArea { anchors.fill: parent; enabled: root.active; visible: root.active; onClicked: root.close(); Accessible.name: "Dismiss panel" }
    FocusScope {
        id: menuScope
        visible: root.active; enabled: root.active
        width: root.menuWidth; height: root.height
        x: root.side==="right" ? root.width-width+(root.tokens.reduceMotion?0:root.profile.travel*(1-root.mp)) : root.side==="left" ? -(root.tokens.reduceMotion?0:root.profile.travel*(1-root.mp)) : 0
        y: root.side==="top" && !root.tokens.reduceMotion ? -root.profile.travel*(1-root.mp):0
        opacity: root.profile.menuOpacity(root.progress)
        clip: true
        Keys.onEscapePressed: root.close()
        // Consume taps inside the menu; outside remains independently dismissible.
        MouseArea { anchors.fill: parent; onClicked: {} }
        Loader {
            id: menuLoader; anchors.fill: parent; active: root.active
            enabled: root.desiredOpen && root.progress>0.74 && !root.dragging
            layer.enabled: root.menuBlurActive
            layer.effect: MultiEffect { blurEnabled:true; blurMax:16; blur:root.profile.menuRadius/16*(1-root.profile.menuFocus(root.progress)); autoPaddingEnabled:false }
        }
    }
    // Reference controls have a separate opacity phase, not tied to the menu rows.
    AbstractButton {
        id: closeControl
        visible: root.active && root.side!=="top"
        enabled: visible && root.desiredOpen && root.progress>0.74 && !root.dragging
        width:44; height:44; y:root.height-height-18
        x:root.side==="left"?root.menuWidth+(root.width-root.menuWidth-width)/2:(root.width-root.menuWidth-width)/2
        opacity:root.profile.controls(root.progress)
        Accessible.name:"Close overlay"
        background:Rectangle { radius:22; color:root.tokens.glass; opacity:closeControl.down?0.70:0.95; border.color:root.tokens.outline; border.width:closeControl.activeFocus?2:1 }
        contentItem:Text { text:"×"; font.pixelSize:28; horizontalAlignment:Text.AlignHCenter; verticalAlignment:Text.AlignVCenter; color:root.tokens.ink }
        onClicked:root.close()
    }
    // Dedicated trailing/leading strip while open. Does not compete with menu scrolling.
    Item {
        id: dismissStrip; visible: root.active && root.side!=="top"; enabled: visible
        width: Math.max(0,root.width-root.menuWidth); height: root.height
        x: root.side==="left"?root.menuWidth:0
        DragHandler {
            id: dismissDrag; target:null; xAxis.enabled:true; yAxis.enabled:false
            onActiveChanged: { if(active) root.beginDrag(); else if(root.dragging) root.endDrag(centroid.velocity.x*(root.side==="right"?-1:1)) }
            onActiveTranslationChanged: if(active) root.drag(activeTranslation.x*(root.side==="right"?-1:1))
            onCanceled: root.cancelDrag()
        }
    }
}
