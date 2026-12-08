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
    font.family: theme.fontFamily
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
    property bool lockPreview: labEmbedded && Qt.application.arguments.indexOf("--self-test") < 0 || releaseSmoke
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
    readonly property bool identityGate: typeof identityLab!=="undefined" && !win.lockPreview && win.identityUIRequested
    property bool splashVisible: true
    Motion.MotionDriver { id:splashMotion; onSettled:win.splashVisible=false }
    Timer { interval:220; running:win.splashVisible; repeat:false; onTriggered:splashMotion.settle(1,0,0,win.height,240,theme.reduceMotion) }
    readonly property int samplingMode: screenAsleep && typeof labSimulation!=="undefined" && labSimulation ? 3 : lockPreview?1:(appRoute==="system"?2:0)
    onSamplingModeChanged:monitor.setMode(samplingMode)
    property bool preferencesReady:false
    Component.onCompleted: {
        if (deviceApi.language !== undefined) theme.language=deviceApi.language
        theme.dark=Qt.application.arguments.indexOf("--self-test-light") < 0 && deviceApi.preferences.dark
        theme.reduceMotion=deviceApi.preferences.reduceMotion
        win.reducedTransparency=deviceApi.preferences.reducedTransparency
        monitor.setMode(win.samplingMode)
        win.preferencesReady=true
    }
    onReducedTransparencyChanged:if(preferencesReady)deviceApi.savePreference("reducedTransparency",reducedTransparency)
    Design.Tokens { id: theme
        onLanguageChanged:if(win.preferencesReady && typeof deviceApi.setLanguage === "function")deviceApi.setLanguage(language)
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
        if (lockPreview || ["control","recent","side","notifications"].indexOf(name)<0) return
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
    // Release smoke runs only in the desktop host, without credentials or real device controls.
    readonly property bool releaseSmoke: !labEmbedded && Qt.application.arguments.indexOf("--release-smoke") >= 0
    property bool releaseSmokePassed: false
    property string releaseSmokeError: ""
    property int releaseSmokeStep: 0
    Timer { interval: 450; repeat: true; running: win.releaseSmoke && !win.splashVisible && !win.releaseSmokePassed && win.releaseSmokeError === ""
        onTriggered: function() {
            const names = ["side", "control", "notifications", "recent"]
            const step = win.releaseSmokeStep
            if (step === 0) {
                if (!win.lockPreview || !lockLoader.item) { win.releaseSmokeError = "Lock screen did not load"; return }
                lockLoader.item.previewDismissRequested()
            } else if (step === 1) {
                if (win.lockPreview) { win.releaseSmokeError = "Home did not load"; return }
                win.openApp("settings")
            } else if (step === 2) {
                if (!win.appLoaderItem || win.appRoute !== "settings") { win.releaseSmokeError = "Settings did not load"; return }
                win.appLoaderItem.navigate("Display")
            } else if (step === 3) {
                if (win.appLoaderItem.section !== "Display" || !win.appLoaderItem.back()) { win.releaseSmokeError = "Settings navigation failed"; return }
                win.openApp("system")
            } else if (step === 4) {
                if (!win.appLoaderItem || win.appRoute !== "system") { win.releaseSmokeError = "System did not load"; return }
                win.appLoaderItem.navigate("Processor")
            } else if (step === 5) {
                if (win.appLoaderItem.section !== "Processor" || !win.appLoaderItem.back()) { win.releaseSmokeError = "System navigation failed"; return }
                win.home()
            } else if (step >= 6 && step < 14) {
                const name = names[Math.floor((step - 6) / 2)]
                if (step % 2 === 0) win.panel(name, false)
                else {
                    if (!overlay.panelItem || !overlay.panelItem.item || overlay.panelItem.item.mode !== name) { win.releaseSmokeError = "Panel did not load: " + name; return }
                    overlay.reset()
                }
            } else if (step === 14) win.identityUIRequested = true
            else if (step === 15) {
                if (!identityLoader.item) { win.releaseSmokeError = "Identity screen did not load"; return }
                win.identityUIRequested = false
                win.releaseSmokePassed = true
            }
            win.releaseSmokeStep++
        }
    }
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
            id: overlay; anchors.fill: parent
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
                        Text { font.family:theme.fontFamily; text:Qt.formatTime(win.clock,"HH:mm"); color:theme.ink; font.pixelSize:14; font.weight:Font.DemiBold }
                        Item { Layout.fillWidth:true }
                        UI.SpyderIsland { visible:win.appRoute===""; tokens:theme; snapshot:win.snapshot; telemetry: deviceApi.data||({}); Layout.preferredWidth:92; Layout.preferredHeight:28; onActivated:win.openApp("system") }
                        Item { Layout.fillWidth:true }
                        Text { visible:typeof labSimulation!=="undefined" && labSimulation; text:theme.tr("SIMULATION"); font.family:theme.fontFamily; color:theme.muted; font.pixelSize:9 }
                        Text { text:win.battery<0?theme.tr("Battery —"):win.battery+"%"; font.family:theme.fontFamily; color:theme.ink; font.pixelSize:13 }
                    }
                    
                }
            }
            panelContent: Loader {
                sourceComponent: overlay.panel==="control" ? controlComponent : overlay.panel==="recent" ? recentComponent : overlay.panel==="notifications" ? notificationComponent : sideComponent
            }
        }
        Component { id: settingsComponent; FoundationSettings { tokens:theme; reducedTransparency:win.reducedTransparency; onTransparencyRequested:v=>win.reducedTransparency=v; onBackRequested:win.back(); onLockRequested:win.showLockPreview(); onIdentityRequested:win.identityUIRequested=true } }
        Component { id: systemComponent; FoundationSystem { tokens:theme; snapshot:win.snapshot; status:monitor.status; onRefreshRequested:monitor.refresh(); onBackRequested:win.back() } }
        Component { id: controlComponent; FoundationPanel { tokens:theme; mode:"control"; entries:win.recent; snapshot:win.snapshot; onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        Component { id: recentComponent; FoundationPanel { tokens:theme; mode:"recent"; entries:win.recent; snapshot:win.snapshot; onRemoveRequested: name=>{win.recent=win.recent.filter(x=>x!==name)}
                     onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        Component { id: sideComponent; FoundationPanel { tokens:theme; mode:"side"; entries:win.recent; snapshot:win.snapshot; onAppRequested:name=>win.openApp(name); onCloseRequested:overlay.close(); onLockRequested:win.showLockPreview(); onClearRequested:win.recent=[]; onWallpaperRequested:win.wallpaperStyle=(win.wallpaperStyle+1)%2 } }
        Component { id: notificationComponent; FoundationPanel { tokens:theme; mode:"notifications"; entries:win.recent; snapshot:win.snapshot; onCloseRequested:overlay.close() } }
        // Top-left is notifications, top-right is Control Center. Independent of side/back gesture.
        Repeater { model:["notifications","control"]
            delegate:Item { required property string modelData; required property int index
                x:index*scene.width/2; y:0; width:scene.width/2; height:42
                enabled:(!overlay.active || topDrag.active) && !keyboard.active
                DragHandler { id:topDrag; target:null; xAxis.enabled:false; yAxis.enabled:true
                    onActiveChanged: if(active) win.panel(modelData,true); else if(overlay.dragging) overlay.endDrag(centroid.velocity.y)
                    onActiveTranslationChanged: if(active) overlay.drag(Math.max(0,activeTranslation.y))
                    onCanceled: overlay.cancelDrag()
                }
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
        // Transparent gesture target; no reserved bottom bar or Back/Recent buttons.
        Item {
            id:gestureBar; anchors.bottom:parent.bottom; anchors.horizontalCenter:parent.horizontalCenter
            width:Math.min(parent.width,240); height:42; z:5; anchors.bottomMargin:labEmbedded?20:0; enabled:!keyboard.active
            Rectangle { width:110; height:4; radius:2; color:theme.ink; anchors.horizontalCenter:parent.horizontalCenter; anchors.bottom:parent.bottom; anchors.bottomMargin:8; opacity:0.8 }
            DragHandler { id:homeDrag; target:null
                property double started:0
                property real dy:0
                property real dx:0
                onActiveChanged: {
                    if(active){started=Date.now();dy=0;dx=0}
                    else if(Math.abs(dx)>60 && Math.abs(dx)>Math.abs(dy)*1.4) {
                        if(win.recent.length>1) win.openApp(win.recent[0]===win.appRoute?win.recent[1]:win.recent[0])
                    } else { const action=Nav.bottomAction(dy,-centroid.velocity.y,Date.now()-started,win.height); if(action==="recent")win.panel("recent",false); else if(action==="home")win.home() }
                }
                onActiveTranslationChanged: if(active){dy=-activeTranslation.y;dx=activeTranslation.x}
                onCanceled:{dy=0;dx=0}
            }
        }

    }
    Loader { id:lockLoader; anchors.fill:parent; active:win.lockPreview; sourceComponent:Shell.LockSurface { tokens:theme; preview:true; wallpaperStyle:win.wallpaperStyle; onWallpaperRequested:style=>win.wallpaperStyle=style; onSleepRequested:win.screenAsleep=true; batteryPercent:win.battery; clockRunning:win.active && !win.screenAsleep; onPreviewDismissRequested:win.lockPreview=false } }
    Loader { id:identityLoader; anchors.fill:parent; z:25; active:win.identityGate; visible:active; sourceComponent:Component { IdentityOnboarding { tokens:theme; onCloseRequested:win.identityUIRequested=false } } }
    InputPanel { id: keyboard; z: 10; width:parent.width; anchors.bottom:parent.bottom; visible:active && !win.lockPreview }
    Rectangle { anchors.fill:parent; z:20; color:"#000000"; visible:win.splashVisible; opacity:splashMotion.active?splashMotion.progress:1
        Column { anchors.centerIn: parent; spacing: 12
            Image { anchors.horizontalCenter:parent.horizontalCenter; source:"../icons/spyder-brand.png"; width:140; height:140; fillMode:Image.PreserveAspectFit; smooth:true }
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Spyder OS"; color: "#c8c8c8"; font.pixelSize: 15 }
        }
        MouseArea { anchors.fill:parent }
    }
    Rectangle { anchors.fill:parent; z:30; color:"black"; visible:win.screenAsleep; MouseArea { anchors.fill:parent; onDoubleClicked:win.screenAsleep=false } }
    Shortcut { sequence:"Escape"; onActivated:win.back() }
    Shortcut { sequence:"Ctrl+H"; onActivated:if(!win.lockPreview)win.home() }
    onActiveChanged: if(!active && overlay) { overlay.reset(); dismissKeyboard() }
}
