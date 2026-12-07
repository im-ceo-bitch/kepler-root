import QtQuick
import "physics.js" as Physics

// A single Qt animation clock. No independent per-frame Timer or hardware access.
QtObject {
    id: driver
    property real progress: 0
    property real elapsed: 0
    property var trajectory: null
    property bool active: false
    signal settled()
    onElapsedChanged: if (active && trajectory) progress = Physics.sample(trajectory, elapsed)
    property NumberAnimation clock: NumberAnimation {
        target: driver; property: "elapsed"; easing.type: Easing.Linear
        onFinished: function() {
            if (!driver.active) return
            driver.progress = driver.trajectory.to
            driver.active = false
            driver.settled()
        }
    }
    function stop() { active = false; clock.stop(); trajectory = null }
    function snap(value) { stop(); progress = Physics.clamp(value, 0, 1) }
    function settle(from, to, velocity, distance, durationMs, reduced) {
        stop(); trajectory = Physics.plan(from,to,velocity,distance,durationMs,reduced)
        progress = trajectory.from; elapsed = 0
        if (!trajectory.duration) { progress = trajectory.to; settled(); return }
        clock.from = 0; clock.to = trajectory.duration; clock.duration = trajectory.duration
        active = true; clock.start()
    }
    function drag(origin,delta,distance) { return Physics.progress(origin,delta,distance) }
    function destination(value,velocity,distance,wasOpen) { return Physics.destination(value,velocity,distance,wasOpen) }
}
