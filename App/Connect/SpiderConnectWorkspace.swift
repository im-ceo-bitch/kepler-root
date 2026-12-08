#if os(macOS)
import SwiftUI
import AppKit

struct SpiderConnectWorkspace: View {
    var body: some View {
        #if SPIDER_CONNECT_LOCAL
        SpiderConnectView()
        #else
        ContentUnavailableView {
            Label("Spider Connect", systemImage: "cable.connector")
        } description: {
            Text("Установка выполняется в отдельном Spider Connect для macOS. Скачайте DMG из GitHub Actions → Spider Connect DMG.")
        } actions: {
            Button("Открыть Spider Connect") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Spider Connect.app"))
            }
        }
        #endif
    }
}

@MainActor enum ConnectUSBActivity { static var inProgress = false }

final class ConnectRootAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        ConnectUSBActivity.inProgress ? .terminateCancel : .terminateNow
    }
}

#if SPIDER_CONNECT_LOCAL
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Combine
import CryptoKit

struct ConnectUSBDevice: Identifiable {
    let id: String
    let name: String
    let pid: Int
}
struct ConnectPackageInfo: Decodable {
    struct Image: Decodable, Identifiable { let role: String; let size: Int64; var id: String { role } }
    let version: String; let build: Int; let model: String; let codename: String; let purpose: String; let images: [Image]
}
struct ConnectVerification: Decodable { let ok: Bool; let message: String; let manifest: ConnectPackageInfo?; let release_id: String?; let authorization_id: String?; let install_ready: Bool? }
struct ConnectCommandResult { let status: Int32; let data: Data }
func connectCommand(_ path: String, _ arguments: [String], timeout: Double? = nil) throws -> ConnectCommandResult {
    let process = Process(); process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments
    // Avoid inherited Python configuration and user site packages.
    var env = ProcessInfo.processInfo.environment
    for key in Array(env.keys) where key.hasPrefix("PYTHON") || key.hasPrefix("DYLD_") { env.removeValue(forKey: key) }
    env["PYTHONNOUSERSITE"] = "1"; process.environment = env
    process.standardInput = FileHandle.nullDevice
    let out = Pipe(); process.standardOutput = out; process.standardError = FileHandle.nullDevice
    try process.run()
    let task = DispatchWorkItem { if process.isRunning { process.terminate() } }
    if let timeout = timeout { DispatchQueue.global().asyncAfter(deadline: .now()+timeout, execute: task) }
    let data = out.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit(); task.cancel()
    return ConnectCommandResult(status: process.terminationStatus, data: data)
}
func connectUSBScan() throws -> [ConnectUSBDevice] {
    let p = try connectCommand("/usr/sbin/ioreg", ["-a", "-r", "-c", "IOUSBHostDevice", "-l"], timeout: 8)
    guard p.status == 0 else { throw NSError(domain:"USB",code:1,userInfo:[NSLocalizedDescriptionKey:"ioreg не смог получить USB-устройства"]) }
    let plist = try PropertyListSerialization.propertyList(from: p.data, options: [], format: nil)
    var matches: [String:ConnectUSBDevice] = [:]
    func walk(_ obj: Any) {
        if let a = obj as? [Any] { a.forEach(walk) }
        else if let d = obj as? [String:Any] {
            if let vendor = d["idVendor"] as? NSNumber, vendor.intValue == 0x04e8 {
                let pid = (d["idProduct"] as? NSNumber)?.intValue ?? 0
                let name = d["USB Product Name"] as? String ?? d["IORegistryEntryName"] as? String ?? "Samsung USB"
                let key = String(describing: d["locationID"] ?? d["IORegistryEntryID"] ?? "\(pid)-\(name)")
                matches[key] = ConnectUSBDevice(id:key,name:name,pid:pid)
            }
            if let children=d["IORegistryEntryChildren"] { walk(children) }
        }
    }
    walk(plist); return matches.values.sorted { $0.id < $1.id }
}
@MainActor final class ConnectModel: ObservableObject {
    static let shared = ConnectModel()
    private init() {}
    @Published var devices: [ConnectUSBDevice] = []
    @Published var usbMessage = "Поиск USB-устройств…"
    @Published var package: URL?
    @Published var key: URL?
    @Published var fingerprint = ""
    @Published var verification: ConnectVerification?
    @Published var message = "Выберите подписанный пакет и доверенный публичный ключ."
    @Published var busy = false
    @Published var writing = false
    @Published var liveLog = ""
    private var activeLog: URL?
    private var activity: NSObjectProtocol?
    var canInstall: Bool { !busy && !diagnosing && !scanning && heimdallAvailable && devices.count == 1 && verification?.ok == true && verification?.manifest?.purpose == "heimdall-install" && verification?.release_id != nil && verification?.install_ready == true && verification?.authorization_id != nil && package?.pathExtension.lowercased() == "spu" }
    @Published var heimdallAvailable = false
    @Published var scanning = false
    @Published var diagnosing = false
    @Published var diagnostic = "Проверка Heimdall ещё не запускалась."
    @Published var log: [String] = []
    private var generation = UUID()
    private var trustedURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SpiderConnect/trusted-release.pub") }
    func loadTrust() {
        guard key == nil, let d=try? Data(contentsOf:trustedURL), d.count==32 else {return}
        key=trustedURL; fingerprint=SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()
        message="Доверенный ключ загружен. Перетащите пакет SPU."; if package != nil {verify()}
    }
    func addLog(_ s: String) { log.append("\(Date().formatted(date:.omitted,time:.standard))  \(s)"); if log.count > 100 { log.removeFirst() } }
    func refresh() {
        if let u=activeLog, let h=try? FileHandle(forReadingFrom:u) { let n=(try? h.seekToEnd()) ?? 0; try? h.seek(toOffset:n>32768 ? n-32768:0); liveLog=String(decoding:(try? h.readToEnd()) ?? Data(),as:UTF8.self); try? h.close() }; guard !scanning, !busy, !diagnosing else { return }; scanning = true
        heimdallAvailable = ["/usr/local/bin/heimdall", "/opt/homebrew/bin/heimdall", "/opt/local/bin/heimdall"].contains { FileManager.default.isExecutableFile(atPath: $0) }
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try connectUSBScan() }
            DispatchQueue.main.async {
                self.scanning = false
                switch result {
                case .success(let list): self.devices = list; self.usbMessage = list.isEmpty ? "Подключите Samsung через USB-кабель с передачей данных" : "Samsung USB обнаружен · модель не подтверждена"
                case .failure(let e): self.devices=[]; self.usbMessage=e.localizedDescription
                }
            }
        }
    }
    func selectPackage(_ u: URL) {
        guard u.isFileURL, !busy, !diagnosing else { return }; generation=UUID(); verification=nil; package=nil; guard ["spu", "zip"].contains(u.pathExtension.lowercased()) else { message="Поддерживаются подписанные SPU и ZIP для проверки; образ IMG нужно упаковать."; return }; package=u; message="Пакет выбран. Выберите ключ выпуска или нажмите «Проверить пакет»."; addLog("Выбран \(u.lastPathComponent)"); if key != nil { verify() }
    }
    func selectKey(_ u: URL) {
        guard !busy, !diagnosing else { return }
        do {
            let info=try u.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]); guard info.isRegularFile == true,info.fileSize==32 else { throw NSError(domain:"SPU",code:2,userInfo:[NSLocalizedDescriptionKey:"Публичный ключ должен быть обычным файлом размером 32 байта"]) }
            let d=try Data(contentsOf:u); guard d.count==32 else {return}
            let fp=SHA256.hash(data:d).map{String(format:"%02x",$0)}.joined()
            let alert=NSAlert(); alert.messageText="Доверять этому ключу выпуска?";alert.informativeText="Сверьте отпечаток с независимым доверенным источником. Ключ будет сохранён локально.\n\nSHA-256: "+fp;alert.addButton(withTitle:"Доверять");alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else {return}
            try FileManager.default.createDirectory(at:trustedURL.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]);try d.write(to:trustedURL,options:.atomic)
            generation=UUID();verification=nil;key=trustedURL;fingerprint=fp;message="Доверенный ключ сохранён.";addLog("Ключ выпуска подтверждён оператором"); if package != nil {verify()}
        } catch { message=error.localizedDescription; addLog(message) }
    }
    func verify() {
        guard !busy, !diagnosing, let p=package, let k=key else { return }
        guard let script=Bundle.main.url(forResource:"install",withExtension:"py",subdirectory:"SpiderConnect") else { message="Не найден встроенный SPU verifier"; return }
        busy=true; verification=nil; message="Проверка подписи и образов…"; let token=generation
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result { () -> ConnectVerification in
                let r=try connectCommand("/usr/bin/python3",["-E","-s","-B",script.path,"verify",p.path,"--public-key",k.path])
                let v=try JSONDecoder().decode(ConnectVerification.self,from:r.data)
                if r.status != 0 && v.ok { throw NSError(domain:"SPU",code:3,userInfo:[NSLocalizedDescriptionKey:"Проверка завершилась ошибкой"]) }; return v
            }
            DispatchQueue.main.async {
                self.busy=false; guard token==self.generation else { return }
                switch result {
                case .success(let v): self.verification=v; self.message=v.message
                case .failure(let e): self.message="Проверка не завершена: \(e.localizedDescription)"
                }; self.addLog(self.message)
            }
        }
    }
    func runUSB(_ args:[String], isWrite:Bool) {
        guard !busy, !diagnosing, !ConnectUSBActivity.inProgress, let script=Bundle.main.url(forResource:"install",withExtension:"py",subdirectory:"SpiderConnect") else { return }
        let directory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SpiderConnect",isDirectory:true)
        do { try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]) } catch { message=error.localizedDescription; return }
        let logURL=directory.appendingPathComponent(UUID().uuidString+".log")
        guard FileManager.default.createFile(atPath:logURL.path,contents:nil,attributes:[.posixPermissions:0o600]) else { message="Не удалось создать журнал"; return }
        activeLog=logURL; liveLog=""; busy=true; writing=isWrite
        activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"Spider Connect USB operation")
        ConnectUSBActivity.inProgress=true
        message=isWrite ? "Проверка, затем запись. Не отключайте кабель и питание." : "Чтение PIT (без записи)…"
        addLog("Журнал: "+logURL.path)
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result { () -> ConnectVerification in
                let r=try connectCommand("/usr/bin/python3",["-E","-s","-B",script.path]+args+["--log",logURL.path]); let v=try JSONDecoder().decode(ConnectVerification.self,from:r.data)
                if r.status != 0 && v.ok { throw NSError(domain:"USB",code:9,userInfo:[NSLocalizedDescriptionKey:"Ошибка процесса USB"]) };return v
            }
            DispatchQueue.main.async {
                if let a=self.activity { ProcessInfo.processInfo.endActivity(a); self.activity=nil }; ConnectUSBActivity.inProgress=false
                self.busy=false; self.writing=false
                if let h=try? FileHandle(forReadingFrom:logURL) { let n=(try? h.seekToEnd()) ?? 0; try? h.seek(toOffset:n>32768 ? n-32768:0); self.liveLog=String(decoding:(try? h.readToEnd()) ?? Data(),as:UTF8.self); try? h.close() }
                switch result { case .success(let v): self.message=v.message; if isWrite { self.verification=nil }; case .failure(let e): self.message="Операция не подтверждена: "+e.localizedDescription; self.verification=nil }
                self.addLog(self.message);self.refresh()
            }
        }
    }
    func install() {
        guard canInstall, let p=package, let k=key, let v=verification, let b=v.manifest?.build, let id=v.release_id, let auth=v.authorization_id else {return}
        runUSB(["install",p.path,"--public-key",k.path,"--confirm","SM-G960F-UNLOCKED-BACKUP","--expected-build",String(b),"--expected-id",id,"--expected-key",fingerprint,"--expected-authorization",auth],isWrite:true)
    }
    func restoreBackup() {
        guard !busy, !diagnosing, !scanning, heimdallAvailable, devices.count == 1, let p=package, let k=key, p.pathExtension.lowercased() == "spu" else { return }
        let a=NSAlert(); a.messageText="Восстановить прежние BOOT и SYSTEM?"; a.informativeText="Только для той же незавершённой инженерной сессии, на том же разблокированном SM-G960F в свежем Download Mode, с исправной батареей. Убедитесь, что выбрали исходный candidate.spu и его резервную копию. Это не восстанавливает пользовательские данные и не гарантирует загрузку."; a.addButton(withTitle:"Отмена"); a.addButton(withTitle:"Восстановить")
        guard a.runModal() == .alertSecondButtonReturn else { return }
        runUSB(["restore",p.path,"--public-key",k.path,"--confirm","SM-G960F-RESTORE-ORIGINAL-BOOT-SYSTEM","--expected-key",fingerprint],isWrite:true)
    }
    func closeTransaction() {
        guard !busy, !diagnosing else { return }
        let path=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SpiderConnect/Transactions/pending.json")
        guard let data=try? Data(contentsOf:path), let obj=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any], let id=obj["release_id"] as? String else { message="Нет незавершённой записи."; return }
        let a=NSAlert(); a.messageText="Завершить инженерную сессию?"; a.informativeText="Подтвердите только фактически проверенную загрузку или восстановление телефона. Это не подтверждает все функции ОС и не разрешает повторную запись тем же пакетом."; a.addButton(withTitle:"Отмена"); a.addButton(withTitle:"Загрузка проверена"); a.addButton(withTitle:"Восстановление проверено")
        let response=a.runModal(); if response == .alertSecondButtonReturn || response == .alertThirdButtonReturn { verification=nil; runUSB(["close-transaction","--release-id",id,"--result",response == .alertSecondButtonReturn ? "BOOT-CHECKED" : "RECOVERY-CHECKED"],isWrite:false) }
    }
    func capturePIT() {
        guard !busy, !diagnosing, devices.count == 1 else {return};let panel=NSSavePanel();panel.nameFieldStringValue="SM-G960F-device.pit";panel.message="Сохраните карту разделов. Телефон останется в Download Mode; перед прошивкой заново войдите в него."
        if panel.runModal() == .OK, let u=panel.url { runUSB(["capture-pit",u.path],isWrite:false) }
    }
    func checkHeimdall() {
        guard !diagnosing, !busy else { return }; diagnosing=true; diagnostic="Проверка Download Mode…"
        let paths=["/usr/local/bin/heimdall","/opt/homebrew/bin/heimdall","/opt/local/bin/heimdall"]
        DispatchQueue.global(qos:.utility).async {
            var report="Heimdall не найден. Для диагностики Download Mode установите проверенную версию Heimdall самостоятельно."
            if let path=paths.first(where:{FileManager.default.isExecutableFile(atPath:$0)}) {
                do { let r=try connectCommand(path,["detect"],timeout:12); let output=String(data:r.data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
                    report=r.status==0 ? "Heimdall detect: устройство обнаружено. Это не подтверждает модель или возможность записи." : "Heimdall detect: устройство не обнаружено или ошибка (код \(r.status))."
                    if !output.isEmpty { report += "\n"+String(output.prefix(1000)) }
                } catch { report=error.localizedDescription }
            }
            let result=report
            DispatchQueue.main.async { self.diagnosing=false; self.diagnostic=result; self.addLog(result) }
        }
    }
}
@MainActor struct SpiderConnectView: View {
    @ObservedObject private var model = ConnectModel.shared
    @State private var dropTarget=false
    @State private var showLogs=false
    @State private var confirmInstall=false
    @State private var consent=false
    @State private var reviewedRelease: String?
    @State private var reviewedKey = ""
    @State private var reviewedAuthorization: String?
    private let timer=Timer.publish(every:5,on:.main,in:.common).autoconnect()
    func choose(_ key: Bool) {
        let panel=NSOpenPanel(); panel.canChooseFiles=true; panel.canChooseDirectories=false; panel.allowsMultipleSelection=false
        panel.message=key ? "Выберите публичный ключ из доверенного источника, не приватный ключ." : "Выберите .spu или архив для проверки"
        if panel.runModal() == .OK, let url=panel.url { if key { model.selectKey(url) } else { model.selectPackage(url) } }
    }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack { VStack(alignment:.leading,spacing:5) { Text("Spider Connect").font(.system(size:30,weight:.semibold)); Text("Spyder OS · Device management").foregroundColor(.secondary) }; Spacer(); Text("Connect 0.3.0").font(.caption).foregroundColor(.secondary) }
                card {
                    HStack(alignment:.top,spacing:18) {
                        ZStack { RoundedRectangle(cornerRadius:13).fill(Color.black).frame(width:65,height:123); RoundedRectangle(cornerRadius:8).stroke(Color.white.opacity(0.2),lineWidth:1).frame(width:56,height:110); Image(systemName:"iphone").font(.system(size:34)).foregroundColor(.white.opacity(0.6)) }
                        VStack(alignment:.leading,spacing:8) { Text("Galaxy S9").font(.title2.weight(.semibold)); Text("Целевое устройство: SM-G960F · starlte").font(.subheadline).foregroundColor(.secondary); Label(model.usbMessage,systemImage:model.devices.isEmpty ? "cable.connector" : "checkmark.circle.fill").foregroundColor(model.devices.isEmpty ? .secondary : .green); ForEach(model.devices) { d in Text("\(d.name) · VID 04e8 / PID \(String(format:"%04x",d.pid))").font(.caption).foregroundColor(.secondary) } }
                        Spacer(); Button { model.refresh() } label: { Image(systemName:"arrow.clockwise") }.disabled(model.scanning).help("Обновить список USB")
                    }
                }
                card {
                    VStack(alignment:.leading,spacing:14) {
                        HStack { Text("Системное обновление").font(.headline); Spacer(); Text(model.verification?.manifest?.purpose == "heimdall-install" ? "RELEASE" : "ENGINEERING").font(.caption2.weight(.semibold)).foregroundColor(.orange) }
                        VStack(spacing:9) { Image(systemName:"shippingbox").font(.system(size:32,weight:.light)); Text(model.package?.lastPathComponent ?? "Перетащите сборку Spyder OS").font(.headline).lineLimit(2); Text(".spu · подписанный пакет; ZIP только для проверки").foregroundColor(.secondary).font(.caption); Button("Выбрать файл…") { choose(false) }.disabled(model.busy) }
                            .frame(maxWidth:.infinity,minHeight:140).background(RoundedRectangle(cornerRadius:14).fill(dropTarget ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035)))
                            .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.secondary.opacity(0.45),style:StrokeStyle(lineWidth:1,dash:[5,5])))
                            .onDrop(of:[UTType.fileURL.identifier],isTargeted:$dropTarget) { providers in
                                guard !model.busy, !model.diagnosing, providers.count==1, let provider=providers.first else {return false}
                                provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil) { item,_ in
                                    let u:URL? = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation:$0,relativeTo:nil) }
                                    if let u=u { DispatchQueue.main.async { model.selectPackage(u) } }
                                };return true
                            }
                        HStack { VStack(alignment:.leading,spacing:4) { Text("Доверенный публичный ключ").font(.subheadline.weight(.medium)); Text(model.key == nil ? "Не выбран" : "SHA-256: \(model.fingerprint)").font(.caption.monospaced()).foregroundColor(.secondary).textSelection(.enabled) }; Spacer(); Button("Выбрать ключ…") { choose(true) }.disabled(model.busy) }
                        if model.busy { ProgressView().progressViewStyle(.linear) }
                        Text(model.message).font(.subheadline).foregroundColor(model.verification?.ok == true ? .green : .secondary).textSelection(.enabled)
                        if let m=model.verification?.manifest { VStack(alignment:.leading,spacing:5) { Text("Spyder OS \(m.version) · build \(m.build)").font(.headline); Text("\(m.model) · \(m.codename) · \(m.purpose)").font(.caption); ForEach(m.images) { i in Text("\(i.role).img — \(ByteCountFormatter.string(fromByteCount:i.size,countStyle:.file))").font(.caption) } } }
                        Button { model.verify() } label: { Text("Проверить пакет").frame(maxWidth:.infinity).padding(.vertical,4) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.package==nil || model.key==nil || model.busy || model.diagnosing)
                        Button { consent=false;reviewedRelease=model.verification?.release_id;reviewedKey=model.fingerprint;reviewedAuthorization=model.verification?.authorization_id;confirmInstall=true } label: { Label("Установить обновление",systemImage:"arrow.down.to.line").frame(maxWidth:.infinity).padding(.vertical,4) }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.canInstall)
                        Text("SPU v2 + Installation 016: оставьте candidate.spu, подпись, PIT и резервную копию в одной подготовленной папке. Нужны разблокированный SM-G960F, исправная батарея и проверенный путь восстановления. Загрузка проверяется отдельно.").font(.caption).foregroundColor(.secondary)
                        if !model.liveLog.isEmpty { DisclosureGroup("USB журнал") { ScrollView { Text(model.liveLog).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:180) } }
                    }
                }
                card { VStack(alignment:.leading,spacing:10) { HStack { Label("Диагностика",systemImage:"waveform.path.ecg").font(.headline); Spacer(); Button("Проверить USB") { model.checkHeimdall() }.disabled(model.diagnosing || model.busy); Button("Сохранить PIT…") { model.capturePIT() }.disabled(model.busy || model.diagnosing || !model.heimdallAvailable || model.devices.count != 1) }; if !model.heimdallAvailable { Text("Heimdall CLI не установлен. Установите проверенную версию для macOS, затем обновите USB-статус.").font(.caption).foregroundStyle(.orange) }; Text(model.diagnostic).font(.caption).foregroundColor(.secondary).textSelection(.enabled); DisclosureGroup("Журнал",isExpanded:$showLogs) { Text(model.log.isEmpty ? "Нет событий" : model.log.joined(separator:"\n")).font(.caption.monospaced()).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) } } }
                Button("Восстановить BOOT / SYSTEM…") { model.restoreBackup() }.disabled(model.busy || model.diagnosing || model.scanning || !model.heimdallAvailable || model.devices.count != 1 || model.package == nil || model.key == nil)
                Button("Закрыть проверенную инженерную сессию…") { model.closeTransaction() }.disabled(model.busy || model.diagnosing)
                Text("Локальная USB-операция · данные прошивки не передаются в Root API").font(.caption).foregroundColor(.secondary).frame(maxWidth:.infinity)
            }.padding(24).frame(maxWidth:760).frame(maxWidth:.infinity)
        }.frame(minWidth: 0, minHeight: 0).sheet(isPresented:$confirmInstall) { VStack(alignment:.leading,spacing:16) { Text("Подтверждение записи прошивки").font(.title2.bold()); Text("Запись BOOT/SYSTEM может сделать телефон незагружаемым. Knox и данные могут быть затронуты. Не отключайте USB."); Toggle("На экране Download Mode указан SM-G960F, загрузчик разблокирован, есть резервная копия и проверенная аварийная прошивка, батарея исправна и заряжена. Пакет проверен на совместимость инженером.",isOn:$consent); HStack { Button("Отмена") { confirmInstall=false }; Spacer(); Button("Начать запись") { confirmInstall=false; if reviewedRelease == model.verification?.release_id && reviewedKey == model.fingerprint && reviewedAuthorization == model.verification?.authorization_id { model.install() } }.disabled(!consent || !model.canInstall || reviewedRelease != model.verification?.release_id || reviewedKey != model.fingerprint || reviewedAuthorization != model.verification?.authorization_id).buttonStyle(.borderedProminent) } }.padding(28).frame(width:520) }.onAppear { model.loadTrust(); model.refresh() }.onReceive(timer) { _ in model.refresh() }
    }
    func card<Content:View>(@ViewBuilder content:()->Content) -> some View { content().padding(18).frame(maxWidth:.infinity,alignment:.leading).background(RoundedRectangle(cornerRadius:18).fill(Color(nsColor:.controlBackgroundColor))).overlay(RoundedRectangle(cornerRadius:18).stroke(Color.primary.opacity(0.07),lineWidth:1)) }
}

#endif // SPIDER_CONNECT_LOCAL
#endif // macOS
