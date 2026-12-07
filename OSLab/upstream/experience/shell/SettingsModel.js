const sections=[
["Connections","Wi-Fi · Bluetooth · USB · Airplane mode"], ["Display","Brightness · appearance · screen timeout"], ["Sound & vibration","Audio · vibration"], ["Battery","Charge · temperature · health"], ["Gestures & navigation","Motion · gestures"], ["Lock screen","Preview · authentication"], ["Security & privacy","Permissions · system integrity"], ["Storage","Root filesystem usage"], ["General management","Language · keyboard · time"], ["Accessibility","Motion · transparency"], ["Software update","Build · recovery"], ["About Spyder","Device · kernel · version"]];
function iconKey(name){const keys={"Connections": "connections", "Display": "display", "Sound & vibration": "sound", "Battery": "battery", "Gestures & navigation": "gestures", "Lock screen": "lock", "Security & privacy": "security", "Storage": "storage", "General management": "general", "Accessibility": "accessibility", "Software update": "update", "About Spyder": "about"};return keys[name]||"about";}
function normalizeSearch(s){return s.toLowerCase().replace(/[^a-z0-9]+/g,"");}
function search(q){q=normalizeSearch(q);return sections.filter(s=>normalizeSearch(s[0]+" "+s[1]).includes(q));}
function value(v,suffix){return v===undefined||v===null||v===""?"Unavailable":String(v)+(suffix||"");}
function mb(v){return v===undefined||v===null?"Unavailable":(v/1048576).toFixed(0)+" MiB";}
function kv(n,v){return {n:n,v:v};}
function rows(section,d){const b=(d.battery||[])[0]||{},s=d.storage||{},dev=d.devices||{},br=d.brightness||{};switch(section){
case "Connections":return (d.network||[]).map(x=>kv(x.name,value(x.state))).concat([kv("Bluetooth controllers",value(dev.bluetooth)),kv("USB entries",value(dev.usb)),kv("Wi-Fi pairing / airplane mode","Not implemented")]);
case "Display":return [kv("Backlight",br.available?value(br.percent,"%"):"Unavailable"),kv("Automatic brightness / timeout","Not implemented")];
case "Sound & vibration":return [kv("Audio cards",value(dev.sound)),kv("Volume / vibration control","Not implemented")];
case "Battery":return [kv("Charge",value(b.percent,"%")),kv("Status",value(b.status)),kv("Health",value(b.health)),kv("Voltage",b.voltage_uv==null?"Unavailable":(b.voltage_uv/1000000).toFixed(3)+" V"),kv("Temperature",b.temp_tenths_c==null?"Unavailable":(b.temp_tenths_c/10).toFixed(1)+" °C"),kv("Cycles",value(b.cycles)),kv("Power profile","Not implemented")];
case "Gestures & navigation":return [kv("Home","Swipe up"),kv("Back","Swipe from left edge"),kv("Control Center","Swipe down from status bar")];
case "Lock screen":return [kv("Authentication","Not implemented — preview only")];
case "Security & privacy":return [kv("Application permissions","Not implemented"),kv("Device encryption / verified boot","Not verified"),kv("Hardware control","Restricted local service")];
case "Storage":return [kv("Root volume total",mb(s.total)),kv("Root volume used",mb(s.used)),kv("Root volume free",mb(s.free))];
case "General management":return [kv("Clock (UTC)",value(d.utc)),kv("Keyboard","Qt virtual keyboard"),kv("Language / timezone control","Not implemented")];
case "Accessibility":return [kv("Text scaling / screen reader","Not implemented")];
case "Software update":return [kv("Build","Foundation 0.2 · graphics checkpoint"),kv("OTA","Not implemented"),kv("Recovery","External recovery procedure")];
case "About Spyder":return [kv("OS","Spyder Foundation 0.2 (development)"),kv("Device",value(d.model)),kv("Kernel",value(d.kernel)),kv("Design layer","024"),kv("Graphics layer","026")];default:return [];}}
if(typeof module!=="undefined")module.exports={sections,iconKey,search,value,mb,rows};
