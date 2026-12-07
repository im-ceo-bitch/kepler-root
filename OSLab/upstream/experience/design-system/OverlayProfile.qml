import QtQuick

// Presentation tokens, derived from NavigationOverlayKit 0.2.0 reference.
// Logical units, not calibrated iOS blur radii. Core owns production motion/effects.
QtObject {
    readonly property int openMs: 340
    readonly property int closeMs: 300
    readonly property int reducedMs: 150
    readonly property real backdropRadius: 25
    readonly property real menuRadius: 9
    readonly property real travel: 52
    readonly property real widthFraction: 0.74
    readonly property real maximumWidth: 420
    readonly property real dismissWidth: 76
    readonly property real edgeWidth: 22
    readonly property real dragDistance: 260
    function clamp(v) { return Math.max(0, Math.min(1, isFinite(v) ? v : 0)) }
    function phase(p, a, b) { return clamp((p-a)/(b-a)) }
    function smooth(p) { const t = clamp(p); return t*t*(3-2*t) }
    // Reference position mapping only; not a timer or a motion runtime.
    function settle(p) { const t=clamp(p); return clamp((1-(1+6*t)*Math.exp(-6*t))/(1-7*Math.exp(-6))) }
    function background(p) { return smooth(phase(p,0,0.84)) }
    function menuOpacity(p) { return smooth(phase(p,0.18,0.73)) }
    function menuPosition(p) { return settle(phase(p,0.12,1)) }
    function menuFocus(p) { return smooth(phase(p,0.30,0.92)) }
    function controls(p) { return smooth(phase(p,0.19,0.70)) }
    function originalControls(p) { return 1-smooth(phase(p,0,0.36)) }
    function panelWidth(w) { const width=Math.max(0,w); return Math.max(0,Math.min(width*widthFraction, maximumWidth,width-Math.min(dismissWidth,width*0.45))) }
    function destination(p,q,wasOpen) { p=clamp(p); q=clamp(q); if(Math.abs(q-p)>0.18 && Math.abs(p-(wasOpen?1:0))>0.045) return q>p; return p>=(wasOpen?0.58:0.42) }
}
