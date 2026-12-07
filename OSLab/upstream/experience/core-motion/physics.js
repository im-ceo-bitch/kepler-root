// Pure, allocation-light normalized gesture physics. Time in seconds, velocity in progress/s.
// Qt imports this as a JS resource; Node uses the same implementation for tests.
function finite(v, fallback) { return typeof v === 'number' && isFinite(v) ? v : fallback }
function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, finite(v, lo))) }
function progress(origin, delta, distance) {
    return clamp(clamp(origin, 0, 1) + finite(delta, 0) / Math.max(1, finite(distance, 1)), 0, 1)
}
function destination(p, velocity, distance, wasOpen) {
    p = clamp(p, 0, 1)
    var predicted = clamp(p + clamp(finite(velocity, 0) / Math.max(1, finite(distance, 1)), -8, 8) * 0.12, 0, 1)
    if (Math.abs(predicted-p) > 0.18 && Math.abs(p-(wasOpen?1:0)) > 0.045) return predicted > p
    return p >= (wasOpen ? 0.58 : 0.42)
}
// Critically damped analytical response. Limit velocity toward target to prevent overshoot;
// outward velocity is discarded rather than reversing beyond the gesture bounds.
function plan(from, to, velocity, distance, durationMs, reduced) {
    from = clamp(from, 0, 1); to = clamp(to, 0, 1)
    var delta = to-from
    var ms = reduced ? 120 : Math.round(clamp(finite(durationMs, 300) * (0.45+0.55*Math.abs(delta)), 100, 500))
    if (Math.abs(delta) < 0.0001) return {from:to,to:to,duration:0,omega:0,v:0,reduced:!!reduced}
    var omega = 8 / (ms / 1000)
    var v = reduced ? 0 : clamp(finite(velocity,0)/Math.max(1,finite(distance,1)) * Math.sign(delta),0,omega*Math.abs(delta))*Math.sign(delta)
    return {from:from,to:to,duration:ms,omega:omega,v:v,reduced:!!reduced}
}
function sample(p, elapsedMs) {
    if (p.duration <= 0 || elapsedMs >= p.duration) return p.to
    if (!(elapsedMs > 0)) return p.from
    var t = clamp(elapsedMs,0,p.duration)/1000
    if (p.reduced) return p.from+(p.to-p.from)*t/(p.duration/1000)
    var offset = p.from-p.to
    var raw = p.to+(offset+(p.v+p.omega*offset)*t)*Math.exp(-p.omega*t)
    // Rescale the finite tail to make the endpoint continuous, without an end-frame snap.
    var end = p.duration/1000
    var tail = p.to+(offset+(p.v+p.omega*offset)*end)*Math.exp(-p.omega*end)
    return clamp(p.from+(raw-p.from)*(p.to-p.from)/(tail-p.from),Math.min(p.from,p.to),Math.max(p.from,p.to))
}
if (typeof module !== 'undefined' && module.exports) module.exports = {clamp,progress,destination,plan,sample}
