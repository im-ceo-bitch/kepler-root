import SwiftUI
import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

struct EngineResult: Decodable {
    let ok: Bool?
    let message: String?
    let event: String?
    let session: String?
    let release_id: String?
    let pending: PendingWrite?
    struct PendingWrite: Decodable { let release_id: String; let status: String }
}

@MainActor final class DesktopInstallModel: ObservableObject {
    @Published var selected: URL?
    @Published var session: String?
    @Published var release: String?
    @Published var busy = false
    @Published var pending = false
    @Published var message = "Выберите исходный ARM64 Build ZIP. Телефон должен быть в TWRP."
    @Published var history: [String] = []
    @Published var stage = 0
    static let shared = DesktopInstallModel()
    private init() {}
    func log(_ text: String) { message = text; history.append(text); if history.count > 100 { history.removeFirst() } }
    func select(_ url: URL) {
        guard !busy, !pending, session == nil, url.isFileURL, url.pathExtension.lowercased() == "zip" else { return }
        selected = url; stage = 0; log("Выбран \(url.lastPathComponent)")
    }
    func pick() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.zip]; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { select(u) }
    }
    func run(_ arguments: [String], onDone: @escaping (EngineResult) -> Void) {
        guard !busy, let exe = Bundle.main.url(forResource:"connect-engine",withExtension:nil,subdirectory:"Engine") else { log("Встроенный установщик отсутствует или занят."); return }
        busy = true
        DispatchQueue.global(qos:.userInitiated).async {
            let process = Process(); process.executableURL=exe; process.arguments=arguments
            var env=ProcessInfo.processInfo.environment
            for k in Array(env.keys) where k.hasPrefix("PYTHON") || k.hasPrefix("DYLD_") || k == "ADB_SERVER_SOCKET" || k == "ANDROID_ADB_SERVER_ADDRESS" || k == "ANDROID_ADB_SERVER_PORT" { env.removeValue(forKey:k) }
            process.environment=env; process.standardInput=FileHandle.nullDevice
            let pipe=Pipe(); process.standardOutput=pipe; process.standardError=FileHandle.nullDevice
            var final: EngineResult?; var failure: String?
            do {
                try process.run()
                var buffer=Data()
                while let chunk=try pipe.fileHandleForReading.read(upToCount:65536), !chunk.isEmpty {
                    buffer.append(chunk)
                    while let idx=buffer.firstIndex(of:10) {
                        let line=Data(buffer.prefix(upTo:idx)); buffer.removeSubrange(...idx)
                        if let r=try? JSONDecoder().decode(EngineResult.self,from:line) {
                            if let e=r.event { DispatchQueue.main.async { self.log(e) } } else { final=r }
                        }
                    }
                    if buffer.count > 1024*1024 { buffer.removeAll() }
                }
                process.waitUntilExit()
                if process.terminationStatus != 0 { failure=final?.message ?? "Установщик завершился с кодом \(process.terminationStatus)." }
            } catch { failure=error.localizedDescription }
            let result=final; let err=failure
            DispatchQueue.main.async {
                self.busy=false
                if let err { self.log(err); if arguments.first == "flash" { self.pending=true; self.stage=3 }; return }
                guard let result, result.ok == true else { self.log("Установщик не вернул подтверждение."); if arguments.first == "flash" { self.pending=true; self.stage=3 }; return }
                if let text=result.message { self.log(text) }; onDone(result)
            }
        }
    }
    func status() { run(["status"]) { r in
        if let p=r.pending { self.pending=true; self.stage=3; self.release = p.status == "HEIMDALL_RETURNED_BOOT_UNVERIFIED" ? p.release_id : nil; self.log("Есть незавершённая установка: \(p.status). Проверьте телефон.") }
        else { self.pending=false; self.stage=self.session == nil ? 0 : 1; self.release=nil }
    } }
    func start() {
        guard let selected, !busy, !pending else { return }
        let a=NSAlert(); a.messageText="Подготовить обновление Galaxy S9?"; a.informativeText="Инженерный профиль 005, SM-G960F. Телефон в TWRP, аккумулятор исправен, заряд не ниже 60%. Будет сохранена системная копия на Mac. Это не резервная копия личных данных."; a.addButton(withTitle:"Подготовить"); a.addButton(withTitle:"Отмена")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        run(["prepare",selected.path]) { r in self.session=r.session; self.stage=1 }
    }
    func install() {
        guard let session, !busy, !pending else { return }
        let a=NSAlert(); a.alertStyle = .critical; a.messageText="Установить инженерную прошивку?"; a.informativeText="На экране этого же телефона в Download Mode проверьте PRODUCT NAME: SM-G960F, разблокированный загрузчик и отсутствие запрета записи. Не меняйте USB-порт. Продолжайте только если исправна батарея и вами независимо проверен способ восстановления. BOOT и SYSTEM будут перезаписаны; загрузка не гарантирована."; a.addButton(withTitle:"Условия проверены — установить"); a.addButton(withTitle:"Отмена")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        stage=2
        run(["flash",session,"--ack","OPERATOR-VERIFIED-RECOVERY-AND-UNLOCKED"]) { r in self.release=r.release_id; self.pending=true; self.stage=3 }
    }
    func finish() {
        guard let release, !busy else { return }
        let a=NSAlert(); a.messageText="Spyder OS действительно загрузилась?"; a.informativeText="Подтверждайте только после проверки фактического запуска на смартфоне."; a.addButton(withTitle:"Да, загрузилась");a.addButton(withTitle:"Отмена")
        guard a.runModal() == .alertFirstButtonReturn else {return}
        run(["close",release]) { _ in self.release=nil;self.pending=false;self.session=nil;self.selected=nil;self.stage=4 }
    }
}

final class DesktopDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { DesktopInstallModel.shared.busy ? .terminateCancel : .terminateNow }
}

@MainActor struct DesktopInstallView: View {
    @StateObject private var model=DesktopInstallModel.shared
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                HStack(spacing:16) {
                    Image(systemName:"iphone").font(.system(size:48,weight:.light)).frame(width:72,height:88).background(.quaternary,in:RoundedRectangle(cornerRadius:20))
                    VStack(alignment:.leading,spacing:5) { Text("Galaxy S9").font(.title.bold()); Text("SM-G960F · starlte").foregroundStyle(.secondary); Text("Spyder OS · Engineering 005").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                }
                VStack(spacing:12) {
                    Image(systemName:"shippingbox").font(.system(size:36,weight:.light))
                    Text(model.selected?.lastPathComponent ?? "Перетащите сборку Spyder OS").font(.headline).multilineTextAlignment(.center)
                    Button("Выбрать Build ZIP…") { model.pick() }.disabled(model.busy || model.pending || model.session != nil)
                }.frame(maxWidth:.infinity).padding(28).background(.quaternary,in:RoundedRectangle(cornerRadius:24))
                    .dropDestination(for:URL.self) { urls,_ in if let u=urls.first { model.select(u); return true };return false }
                VStack(alignment:.leading,spacing:10) {
                    Text("Системное обновление").font(.headline)
                    Label("1. Проверка и резервная копия в TWRP",systemImage:model.stage >= 1 ? "checkmark.circle.fill" : "1.circle")
                    Label("2. Download Mode и установка",systemImage:model.stage >= 3 ? "checkmark.circle" : "2.circle")
                    Label("3. Подтверждение запуска",systemImage:model.stage == 4 ? "checkmark.circle.fill" : "3.circle")
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.message).font(.callout).textSelection(.enabled)
                    if model.session != nil && !model.pending && model.stage == 1 {
                        Text("На телефоне: TWRP → Reboot → Download. Затем нажмите кнопку ниже.").foregroundStyle(.secondary)
                        Button("Установить обновление") { model.install() }.buttonStyle(.borderedProminent).disabled(model.busy)
                        Button("Выбрать другую сборку") { model.session=nil; model.selected=nil; model.stage=0 }.disabled(model.busy)
                    } else if model.pending {
                        if model.release != nil { Button("Подтвердить успешный запуск") { model.finish() }.disabled(model.busy) }
                        Button("Проверить состояние установки") { model.status() }.disabled(model.busy)
                    } else {
                        Button("Установить обновление") { model.start() }.buttonStyle(.borderedProminent).disabled(model.busy || model.selected == nil || model.session != nil)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(22).background(.quaternary,in:RoundedRectangle(cornerRadius:24))
                DisclosureGroup("Журнал") { Text(model.history.joined(separator:"\n")).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                Button("Открыть папку диагностики и копий") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SpiderConnect/Desktop017")) }.disabled(model.busy)
            }.padding(26)
        }.frame(minWidth:620,minHeight:620).task { model.status() }
    }
}
@main @MainActor struct SpiderConnectDesktopApp: App {
    @NSApplicationDelegateAdaptor(DesktopDelegate.self) private var delegate
    var body: some Scene { WindowGroup("Spider Connect") { DesktopInstallView() }.defaultSize(width:720,height:760) }
}
