// Shared pure routing policy; no system authorization or external app launches.
function allowed(app) { return app === 'settings' || app === 'system' }
function remember(entries, app) {
    if (!allowed(app)) return entries.slice()
    return [app].concat(entries.filter(function(x){return allowed(x) && x !== app})).slice(0,2)
}
function bottomAction(delta, velocity, heldMs, height) {
    var distance = Math.max(48, Math.min(100, height * 0.12))
    if (delta < 24 || (delta < distance && velocity < 500)) return ''
    return heldMs >= 350 && Math.abs(velocity) < 180 ? 'recent' : 'home'
}
function metric(v, suffix) { return v === undefined || v === null ? 'Unavailable' : String(v) + suffix }
if (typeof module !== 'undefined' && module.exports) module.exports = {allowed,remember,bottomAction,metric}
