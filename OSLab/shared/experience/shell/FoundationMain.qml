import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.VirtualKeyboard
import "../design-system" as Design
import "../components" as UI
import "../core-motion" as Motion
import "../shell" as Shell
import "Navigation.js" as Nav

ApplicationWindow {
    id: win
    width: Qt.application.arguments.indexOf("--self-test-compact") >= 0 ? 360 : 412; height: Qt.application.arguments.indexOf("--self-test-compact") >= 0 ? 740 : 846
    visibility: spyderDeviceFullscreen ? Window.FullScreen : Window.Windowed
    title: "Spyder OS · Foundation"
    color: theme.background
    palette.window: theme.background
    palette.windowText: theme.ink
    palette.base: theme.surface
    palette.alternateBase: theme.glass
    palette.text: theme.ink
    palette.button: theme.glass
    palette.buttonText: theme.ink
    palette.highlight: theme.accent
    palette.highlightedText: theme.dark ? theme.background : theme.surface
    property int wallpaperStyle:0
    property bool screenAsleep:false
    property string appRoute: ""
    property var recent: []
    property bool lockPreview: false
    // Width is the actual logical window width, not panel pixel count.
    readonly property bool compact: width < 390
    readonly property bool lightAppearance: !theme.dark
    property bool reducedTransparency: false
    readonly property bool softwareProfile: Qt.application.arguments.indexOf("--spyder-opaque-effects") >= 0 || Qt.application.arguments.indexOf("--spyder-gpu-effects") < 0
    readonly property var snapshot: monitor.snapshot || ({})
    readonly property int battery: snapshot.battery_percent === undefined || snapshot.battery_percent === null ? -1 : snapshot.battery_percent
    property date clock: new Date()
    property bool appClosing: false
    property bool identityUIRequested: false
    readonly property bool identityGate: typeof identityLab!=="undefined" && (win.identityUIRequested || (labEmbedded && identityLab.state!=="ready"))
    property bool splashVisible: true
    Motion.MotionDriver { id:splashMotion; onSettled:win.splashVisible=false }
    Timer { interval:220; running:win.splashVisible; repeat:false; onTriggered:splashMotion.settle(1,0,0,win.height,240,theme.reduceMotion) }
    readonly property int samplingMode: screenAsleep && typeof labSimulation!=="undefined" && labSimulation ? 3 : lockPreview?1:(appRoute==="system"?2:0)
    onSamplingModeChanged:monitor.setMode(samplingMode)
    property bool preferencesReady:false
    Component.onCompleted: {
        theme.dark=Qt.application.arguments.indexOf("--self-test-light") < 0 && deviceApi.preferences.dark
        theme.reduceMotion=deviceApi.preferences.reduceMotion
        win.reducedTransparency=deviceApi.preferences.reducedTransparency
        monitor.setMode(win.samplingMode)
        win.preferencesReady=true
    }
    onReducedTransparencyChanged:if(preferencesReady)deviceApi.savePreference("reducedTransparency",reducedTransparency)
    Design.Tokens { id: theme
        onDarkChanged:if(win.preferencesReady)deviceApi.savePreference("dark",dark)
        onReduceMotionChanged:if(win.preferencesReady)deviceApi.savePreference("reduceMotion",reduceMotion)
    }
    Design.OverlayProfile { id: profile }
    Timer { interval: 15000; repeat: true; running: win.active && !win.lockPreview && !win.screenAsleep; triggeredOnStart: true; onTriggered: win.clock = new Date() }
    Motion.MotionDriver { id: appMotion; onSettled: if (win.appClosing) { win.appRoute=""; win.appClosing=false } }
    function dismissKeyboard() { Qt.inputMethod.hide(); if (activeFocusItem) activeFocusItem.focus=false }
    function openApp(name) {
        if (!Nav.allowed(name) || lockPreview) return
        dismissKeyboard(); overlay.reset(); appClosing=false
        if (appRoute !== name) { appRoute=name; appMotion.snap(0) }
        recent=Nav.remember(recent,name)
        appMotion.settle(appMotion.progress,1,0,width,300,theme.reduceMotion)
    }
    function home() {
        dismissKeyboard(); overlay.reset()
        if (appRoute !== "") { appClosing=true; appMotion.settle(appMotion.progress,0,0,width,260,theme.reduceMotion) }
    }
    function panel(name, interactive) {
        if (lockPreview || ["control","recent","side"].indexOf(name)<0) return
        dismissKeyboard(); if (overlay.active && overlay.panel!==name) overlay.reset()
        overlay.open(name,name==="side"?"left":"top",interactive)
    }
    function showLockPreview() {
        dismissKeyboard(); overlay.reset(); appMotion.snap(0); appClosing=false; appRoute=""; recent=[]; lockPreview=true
    }
    function back() {
        if (keyboard.active) { dismissKeyboard(); return }
        if (lockPreview) return
        if (overlay.active) overlay.close()
        else if (appLoaderItem && appLoaderItem.back && appLoaderItem.back()) return
        else home()
    }
    property var appLoaderItem: null
    property bool appsSmokePassed:false
    property int smokeStep:0
    Timer { interval:350; repeat:true; running:Qt.application.arguments.indexOf("--self-test")>=0 && !win.splashVisible && win.smokeStep<6
        onTriggered: function() {
            if(win.smokeStep===0) win.openApp("settings")
            else if(win.smokeStep===1) { if(!win.appLoaderItem||!win.appLoaderItem.navigate)return; win.appLoaderItem.navigate("Display") }
            else if(win.smokeStep===2) { if(!win.appLoaderItem||win.appLoaderItem.section!=="Display"||!win.appLoaderItem.back())return; win.openApp("system") }
            else if(win.smokeStep===3) { if(!win.appLoaderItem||!win.appLoaderItem.navigate)return; win.appLoaderItem.navigate("Processor") }
            else if(win.smokeStep===4) { if(!win.appLoaderItem||win.appLoaderItem.section!=="Processor"||!win.appLoaderItem.back())return; win.home() }
            else if(win.smokeStep===5) { if(win.appRoute!=="")return; win.appsSmokePassed=true }
            win.smokeStep++
        }
    }
    Item {
        id: scene; anchors.fill: parent; anchors.bottomMargin: keyboard.active ? keyboard.height : 0
        visible: !win.lockPreview; enabled: visible && !win.identityGate
        UI.GlassOverlay {
            id: overlay; anchors.fill: parent; anchors.bottomMargin: 48
            tokens: theme; profile: profile; effectsAvailable: !win.softwareProfile; reduceTransparency: win.reducedTransparency
            baseContent: Item {
                HomeScreen { anchors.fill: parent; tokens: theme; snapshot: win.snapshot; wallpaperStyle:win.wallpaperStyle; onSleepRequested: { win.showLockPreview(); win.screenAsleep=true }
                    visible: win.appRoute === "" || appMotion.active || appMotion.progress < 1; enabled: win.appRoute === ""; onAppRequested: name=>win.openApp(name); onPanelRequested: name=>win.panel(name,false) }
                Loader {
                    id: appLoader; anchors.fill: parent; anchors.topMargin: 42; active: win.appRoute!==""; visible: active
                    transform: Translate { x: theme.reduceMotion ? 0 : appLoader.width * (1-appMotion.progress) }
                    opacity: theme.reduceMotion ? appMotion.progress : 1
                    sourceComponent: win.appRoute==="settings" ? settingsComponent : systemComponent
                    onItemChanged: win.appLoaderItem=item
                }
                Rectangle { anchors.top:parent.top; width:parent.width; height:42; color:theme.background
                    RowLayout { anchors.fill:parent; anchors.leftMargin:win.compact?16:20; anchors.rightMargin:win.compact?16:20
                        Text { text:Qt.formatTime(win.clock,"HH:mm"); color:theme.ink; font.pixelSize:14; font.weight:Font.DemiBold }
                        Item { Layout.fillWidth:true }
                        Text { visible:typeof labSimulation!=="undefined" && labSimulation; text:"SIMULATION"; color:theme.muted; font.pixelSize:10 }
                        Text { text:win.battery<0?"Battery —":win.battery+"%"; color:theme.ink; font.pixelSize:13 }
                    }
                    TapHandler { onTapped:win.panel("control",false) }
                }
            }
            panelContent: Loader {
                sourceComponent: overlay.panel==="control" ? controlComponent : overlay.panel==="recent" ? recentComponent : sideComponent
            }
        }
        Component { id: settingsComponent; FoundationSettings { tokens:theme; reducedTransparency:win.reducedTransparency; onTransparencyRequested:v=>win.reducedTransparency=v; onBackRequested:win.back(); onLockRequested:win.showLockPreview(); onIdentityRequested:win.identityUIRequested=true } }
        Component { id: systemComponent; FoundationSystem { tokens:theme; snapshot:win.snapshot; status:monitor.status; onRefreshRequested:monitor.refresh(); onBackRequested:win.back() } }
        Component { id: controlComponent; FoundationPanel { tokens:theme; mode:"control"; entries:win.recent; snapshot:win.snapshot; onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        Component { id: recentComponent; FoundationPanel { tokens:theme; mode:"recent"; entries:win.recent; snapshot:win.snapshot; onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        Component { id: sideComponent; FoundationPanel { tokens:theme; mode:"side"; entries:win.recent; snapshot:win.snapshot; onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        // Top edge owns only the status-bar zone; scrollable application content is untouched.
        Item { anchors.top:parent.top; width:parent.width; height:42; enabled:(!overlay.active || topDrag.active) && !keyboard.active
            DragHandler { id:topDrag; target:null; xAxis.enabled:false; yAxis.enabled:true
                onActiveChanged: if(active) win.panel("control",true); else if(overlay.dragging) overlay.endDrag(centroid.velocity.y)
                onActiveTranslationChanged: if(active) overlay.drag(activeTranslation.y)
                onCanceled: overlay.cancelDrag()
            }
        }
        // Side gesture restricted to the edge. On home it opens the approved overlay;
        // in an application it drives the shared MotionDriver toward Home.
        Item { anchors.left:parent.left; y:52; width:22; height:Math.max(0,parent.height-110); enabled:(!overlay.active || edgeDrag.active) && !keyboard.active
            DragHandler { id:edgeDrag; target:null; xAxis.enabled:true; yAxis.enabled:false
                property bool appGesture:false
                property real origin:1
                property real lastDelta:0
                property bool nestedGesture:false
                onActiveChanged: function() {
                    if(active) { lastDelta=0; appGesture=win.appRoute!==""; nestedGesture=appGesture && win.appLoaderItem && win.appLoaderItem.section!==undefined && win.appLoaderItem.section!==""; if(nestedGesture) return; if(appGesture){win.appClosing=false; origin=appMotion.progress; appMotion.stop()} else win.panel("side",true) }
                    else if(nestedGesture) { if(lastDelta>50 || centroid.velocity.x>500) win.back(); nestedGesture=false }
                    else if(appGesture && win.appRoute!=="") { const close=appMotion.destination(appMotion.progress,-centroid.velocity.x,win.width,true)===false; win.appClosing=close; appMotion.settle(appMotion.progress,close?0:1,-centroid.velocity.x,win.width,280,theme.reduceMotion) }
                    else if(overlay.dragging) overlay.endDrag(centroid.velocity.x)
                }
                onActiveTranslationChanged: if(active) { lastDelta=activeTranslation.x; if(!nestedGesture) { if(appGesture) appMotion.snap(appMotion.drag(origin,-lastDelta,win.width)); else overlay.drag(lastDelta) } }
                onCanceled: function() { if(nestedGesture) {nestedGesture=false;return} if(appGesture && win.appRoute!==""){win.appClosing=false;appMotion.settle(appMotion.progress,1,0,win.width,260,theme.reduceMotion)} else overlay.cancelDrag() }
            }
        }
        Rectangle {
            id: navBar; anchors.bottom:parent.bottom; width:parent.width; height:48; color:theme.background
            RowLayout { anchors.fill:parent; anchors.leftMargin:14; anchors.rightMargin:14
                UI.ActionPill { tokens:theme; text:"‹"; implicitWidth:48; onClicked:win.back() }
                Item { Layout.fillWidth:true; Layout.fillHeight:true
                    Rectangle { width:Math.min(110,parent.width*0.75); height:4; radius:2; color:theme.ink; anchors.centerIn:parent }
                    TapHandler { onTapped:win.home() }
                    DragHandler { id:homeDrag; target:null; xAxis.enabled:false; yAxis.enabled:true; property double started:0; property real delta:0
                        onActiveChanged: { if(active){started=Date.now();delta=0} else {const action=Nav.bottomAction(delta,-centroid.velocity.y,Date.now()-started,win.height);if(action==="recent") win.panel("recent",false);else if(action==="home")win.home()} }
                        onActiveTranslationChanged: if(active) delta=-activeTranslation.y
                        onCanceled: delta=0
                    }
                }
                UI.ActionPill { tokens:theme; text:"▢"; implicitWidth:48; onClicked:win.panel("recent",false) }
            }
        }
    }
    Loader { anchors.fill:parent; active:win.lockPreview; sourceComponent:Shell.LockSurface { tokens:theme; preview:true; wallpaperStyle:win.wallpaperStyle; onSleepRequested:win.screenAsleep=true; batteryPercent:win.battery; clockRunning:win.active && !win.screenAsleep; onPreviewDismissRequested:win.lockPreview=false } }
    Loader { anchors.fill:parent; z:25; active:win.identityGate; visible:active; onLoaded:if(labEmbedded && identityLab.state!=="ready")win.identityUIRequested=true; sourceComponent:Component { IdentityOnboarding { tokens:theme; onCloseRequested:win.identityUIRequested=false } } }
    InputPanel { id: keyboard; z: 10; width:parent.width; anchors.bottom:parent.bottom; visible:active && !win.lockPreview }
    Rectangle { anchors.fill:parent; z:20; color:"#000000"; visible:win.splashVisible; opacity:splashMotion.active?splashMotion.progress:1
        Column { anchors.centerIn: parent; spacing: 12
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Spyder."; color: "#ffffff"; font.pixelSize: 60; font.weight: Font.DemiBold }
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Powered by Spyder OS"; color: "#c8c8c8"; font.pixelSize: 15 }
        }
        MouseArea { anchors.fill:parent }
    }
    Rectangle { anchors.fill:parent; z:30; color:"black"; visible:win.screenAsleep; MouseArea { anchors.fill:parent; onDoubleClicked:win.screenAsleep=false } }
    Shortcut { sequence:"Escape"; onActivated:win.back() }
    Shortcut { sequence:"Ctrl+H"; onActivated:if(!win.lockPreview)win.home() }
    onActiveChanged: if(!active && overlay) { overlay.reset(); dismissKeyboard() }
}
