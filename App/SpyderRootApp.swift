import SwiftUI
import CoreImage.CIFilterBuiltins
import Vision
import UniformTypeIdentifiers
#if os(iOS)
import VisionKit
import AVFoundation
import UIKit
#elseif os(macOS)
import AppKit
#endif

@main struct SpyderRootApp: App {
    @StateObject private var root = RootStore()
    #if os(macOS)
    @NSApplicationDelegateAdaptor(ConnectRootAppDelegate.self) private var connectDelegate
    #endif
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootScene()
                .environmentObject(root)
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 560)
                #endif
                .onChange(of: phase) { _, next in
                    if next == .background { root.lock() }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1080, height: 740)
        #endif
    }
}

@MainActor struct RootScene: View {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var root: RootStore
    #if os(macOS) && SPIDER_CONNECT_LOCAL
    @State private var localConnect = true
    @ObservedObject private var localConnectModel = ConnectModel.shared
    #endif
    private var concealRoot: Bool {
        #if os(macOS) && SPIDER_CONNECT_LOCAL
        if localConnect { return false }
        #endif
        return phase != .active
    }
    var body: some View {
        Group {
            #if os(macOS) && SPIDER_CONNECT_LOCAL
            if localConnect {
                NavigationSplitView {
                    List {
                        Section("Устройства") {
                            Label("Spider Connect", systemImage: "cable.connector")
                                .foregroundStyle(RootDesign.accent)
                                .accessibilityAddTraits(.isSelected)
                        }
                        Section("Spyder Root") {
                            Button { localConnect = false } label: {
                                Label("Открыть Root", systemImage: "square.grid.2x2")
                            }.buttonStyle(.plain).disabled(localConnectModel.busy || localConnectModel.diagnosing)
                        }
                    }.listStyle(.sidebar).navigationTitle("Spyder Root")
                        .navigationSplitViewColumnWidth(min: 185, ideal: 215)
                } detail: {
                    SpiderConnectWorkspace().navigationTitle("Spider Connect")
                }
            } else if root.unlocked { RootConsole() } else {
                VStack(spacing: 0) {
                    RootWelcome()
                    Text("Локальная инженерная сборка без App Sandbox. Не импортируйте основные ключи Root или Treasury.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
                    Button { localConnect = true } label: { Label("Spider Connect · локальное обновление", systemImage: "cable.connector") }
                        .buttonStyle(.bordered).padding(16)
                }
            }
            #elseif os(iOS) && SPYDER_OS_LAB
            RootLabWorkspace()
            #else
            if root.unlocked { RootConsole() } else { RootWelcome() }
            #endif
        }
            .tint(RootDesign.accent)
            .overlay {
                if concealRoot {
                    Rectangle().fill(.background).ignoresSafeArea()
                        .overlay { Label("Spyder Root", systemImage: "lock.fill").font(.title2) }
                }
            }
            .alert("Spyder Root", isPresented: Binding(get: { root.error != nil }, set: { if !$0 { root.error = nil } })) {
                Button("Понятно", role: .cancel) { root.error = nil }
            } message: { Text(RootPresentationError.summary(root.error ?? "")) }
    }
}

#if os(iOS) && SPYDER_OS_LAB
// The native host selects a workspace only; Spyder OS itself remains QML/C++.
@MainActor private struct RootLabWorkspace: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.scenePhase) private var phase
    @State private var initialLaunchAttempted = false
    @State private var showAdminAccess = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Button { _ = SpyderOSLabLauncher.present() } label: {
                    Text("Spyder OS").font(.caption.weight(.semibold))
                        .padding(.horizontal, 12).frame(height: 30)
                }.buttonStyle(.plain).disabled(root.busy)
                    .accessibilityHint("Открыть прототип операционной системы")
                Text("Root").font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(RootDesign.surface, in: Capsule())
                    .accessibilityAddTraits(.isSelected)
            }
            .padding(3).background(Color.primary.opacity(0.07), in: Capsule())
            .padding(.top, 3).padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            RootConsole(requestAdminAccess: { showAdminAccess = true })
        }
        .background(RootDesign.canvas)
        // Wait only for UIKit's active, attached window. Never read a Keychain key here.
        .task(id: phase) {
            guard phase == .active, !initialLaunchAttempted else { return }
            for _ in 0..<30 {
                guard !Task.isCancelled else { return }
                if SpyderOSLabLauncher.present(animated: false) {
                    initialLaunchAttempted = true
                    return
                }
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
            // If UIKit cannot present, keep the explicit OS switch available.
            initialLaunchAttempted = true
        }
        .sheet(isPresented: $showAdminAccess) { RootWelcome(showWorkspaces: false) }
        .onChange(of: root.unlocked) { _, unlocked in if unlocked { showAdminAccess = false } }
        .onChange(of: phase) { _, next in if next == .background { showAdminAccess = false } }
    }
}
#endif

// UI-only error translation. Unknown and security-specific errors retain their original reason.
private enum RootPresentationError {
    static func summary(_ message: String) -> String {
        let text = message.lowercased()
        if text.contains("unauthorized") || text.contains("http 401") {
            return "Сервер не подтвердил доступ этого устройства. Проверьте подключение в разделе «Устройства»."
        }
        if text.contains("tls") || text.contains("certificate") {
            return "Не удалось установить защищённое соединение. Проверьте адрес сервера и подключение к интернету."
        }
        return message
    }
}

// Shared presentation system. Native tab/sidebar/toolbar materials are left to SwiftUI.
enum RootDesign {
    static let brandRed = Color(red: 0.851, green: 0.176, blue: 0.169)
    static var accent: Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.384, blue: 0.384, alpha: 1) : UIColor(red: 0.851, green: 0.176, blue: 0.169, alpha: 1)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(red: 1, green: 0.384, blue: 0.384, alpha: 1) : NSColor(red: 0.851, green: 0.176, blue: 0.169, alpha: 1)
        })
        #endif
    }
    static let darkAccent = Color(red: 1, green: 0.384, blue: 0.384)
    static let night = Color(red: 0.035, green: 0.035, blue: 0.035)
    static let radius: CGFloat = 28
    static let spacing: CGFloat = 16
    static let line = Color.primary.opacity(0.075)
    static var canvas: Color {
        #if os(iOS)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .systemGroupedBackground : .white })
        #else
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .windowBackgroundColor : .white })
        #endif
    }
    static var surface: Color {
        #if os(iOS)
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .secondarySystemGroupedBackground : UIColor(white: 0.961, alpha: 1) })
        #else
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .controlBackgroundColor : NSColor(white: 0.961, alpha: 1) })
        #endif
    }
}

struct RootActionStyle: ButtonStyle {
    enum Kind: Equatable { case primary, secondary, destructive }
    var kind: Kind = .primary
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(kind == .primary ? Color.white : kind == .destructive ? (scheme == .dark ? RootDesign.darkAccent : RootDesign.accent) : Color.primary)
            .background(kind == .primary ? RootDesign.brandRed : kind == .destructive ? RootDesign.accent.opacity(0.09) : Color.primary.opacity(0.065), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
            .contentShape(Capsule())
    }
}

private extension View {
    @ViewBuilder func rootPrimaryAction() -> some View {
        buttonStyle(RootActionStyle())
    }
}

struct RootPanel<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(RootDesign.surface, in: RoundedRectangle(cornerRadius: RootDesign.radius, style: .continuous))

    }
}

struct RootPage<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: RootDesign.spacing) { content }
                    .padding(.horizontal, 16).padding(.vertical, 20)
                    .frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .coordinateSpace(name: "RootPageViewport")
            .environment(\.rootViewportHeight, viewport.size.height)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .background(RootDesign.canvas)
    }
}

private struct RootFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain)
            .padding(14).frame(minHeight: 48)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct RootBrandMark: View {
    let size: CGFloat
    var body: some View {
        Image("RootBrandMark").resizable().aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct RootPageHeading: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.bottom, 3)
    }
}

struct RootStatusPill: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(text).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 10).padding(.vertical, 7)
            .foregroundStyle(.primary).background(color.opacity(0.09), in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

struct RootMenuRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var chevron = true
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3.weight(.medium)).foregroundStyle(RootDesign.accent)
                .frame(width: 42, height: 42).background(RootDesign.accent.opacity(0.085), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
        }.frame(minHeight: 48).contentShape(Rectangle())
    }
}

struct RootTechnicalText: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if os(iOS)
// Independent engineering entry points, never receive RootStore or production keys.
private struct RootEngineeringWorkspaces: View {
    var showLab = true
    init(showLab: Bool = true) { self.showLab = showLab }
    @State private var showMobileConnect = false
    @MainActor private func openOSLab() {
        #if SPYDER_OS_LAB
        SpyderOSLabLauncher.present()
        #endif
    }
    var body: some View {
        RootPanel("Рабочие среды") {
            Label("Spyder Root", systemImage: "network")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { showMobileConnect = true } label: {
                Label("Spider Connect", systemImage: "cable.connector").frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(RootActionStyle(kind: .secondary))
            #if SPYDER_OS_LAB
            if showLab {
                Button { openOSLab() } label: {
                    Label("Spyder OS Lab", systemImage: "cpu").frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(RootActionStyle())
                Text("Изолированная лаборатория · системные функции симулируются. Используйте только тестовый Spyder ID.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif
        }
        .fullScreenCover(isPresented: $showMobileConnect) { SpiderConnectMobileWorkspace() }
    }
}
#endif

private struct RootWelcome: View {
    var showWorkspaces = true
    init(showWorkspaces: Bool = true) { self.showWorkspaces = showWorkspaces }
    @EnvironmentObject private var root: RootStore
    @Environment(\.scenePhase) private var phase
    @State private var phrase = ""
    @State private var generated = ""
    @State private var backedUp = false
    @FocusState private var phraseFocused: Bool
    @State private var showPair = false
    var body: some View {
        RootPage {
            VStack(spacing: 12) {
                SpiderWaveView().frame(height: 108).clipShape(RoundedRectangle(cornerRadius: RootDesign.radius, style: .continuous))
                RootBrandMark(size: 78)
                Text("Spyder Root").font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Управление вашей сетью")
                    .font(.subheadline).foregroundStyle(.secondary)
                Label("Private Devnet", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RootDesign.canvas, in: Capsule())
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
            if root.hasIdentity {
                RootPanel("Защищённый доступ") {
                    Text("Подтвердите вход на этом устройстве.").font(.subheadline).foregroundStyle(.secondary)
                    Button { Task { await root.enter() } } label: {
                        if root.busy { ProgressView().tint(.secondary) }
                        else { Label("Открыть Root", systemImage: "lock.open") }
                    }.buttonStyle(RootActionStyle()).disabled(root.busy)
                    Button { showPair = true } label: { Label("Подключить по QR", systemImage: "qrcode.viewfinder") }
                        .buttonStyle(RootActionStyle(kind: .secondary)).disabled(root.busy)
                }
            } else if !generated.isEmpty {
                RootPanel("Резервная копия ключа") {
                    Label("Не передавай эту фразу никому", systemImage: "exclamationmark.shield")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    Text(generated).font(.system(.body, design: .monospaced))
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RootDesign.canvas, in: RoundedRectangle(cornerRadius: 14)).privacySensitive()
                    Text("Сохраните фразу офлайн. Она восстанавливает административный доступ. Финансовый ключ хранится отдельно. Сервер фразу не получает.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("Я сохранил фразу", isOn: $backedUp)
                    Button("Сохранить ключ на устройстве") {
                        Task { await root.enter(generated); if root.unlocked { generated = "" } }
                    }.buttonStyle(RootActionStyle()).disabled(!backedUp || root.busy)
                    Button("Назад") { generated = ""; backedUp = false }
                        .buttonStyle(RootActionStyle(kind: .secondary)).disabled(root.busy)
                }
            } else {
                RootPanel("Войти в Root") {
                    Text("Восстановите существующий административный доступ.").font(.subheadline).foregroundStyle(.secondary)
                    SecureField("Административная сид-фраза", text: $phrase)
                        .focused($phraseFocused).modifier(RootFieldStyle())
                        .accessibilityLabel("Административная сид-фраза")
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                        .privacySensitive()
                    Button { phraseFocused = false; Task { await root.enter(phrase); if root.unlocked { phrase = "" } } } label: {
                        if root.busy { ProgressView().tint(.secondary) }
                        else { Label("Войти", systemImage: "arrow.right") }
                    }.buttonStyle(RootActionStyle()).disabled(phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || root.busy)
                    Button { phraseFocused = false; showPair = true } label: {
                        Label("Подключить по QR", systemImage: "qrcode.viewfinder")
                    }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(root.busy)
                    Divider()
                    Text("Первый запуск?").font(.subheadline.weight(.medium))
                    Button { phraseFocused = false; do { generated = try RootIdentity.generate(); backedUp = false } catch { root.error = error.localizedDescription } } label: {
                        Label("Создать новый ключ", systemImage: "plus")
                    }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(root.busy)
                    Text("Новый ключ сам по себе не даёт доступа к существующей сети. Требуется подтверждение владельца.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            #if os(iOS)
            if showWorkspaces && generated.isEmpty && phrase.isEmpty && !root.busy { RootEngineeringWorkspaces() }
            #endif
            Label("Ключ хранится на устройстве", systemImage: "lock.shield")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RootDesign.canvas)
        .sheet(isPresented: $showPair) { RootPairJoin() }
        .onChange(of: phase) { _, next in
            if next == .background { showPair = false; phrase = ""; generated = ""; backedUp = false; phraseFocused = false }
        }
    }
}

enum RootSection: String, CaseIterable, Identifiable, Hashable {
    case overview = "Обзор", network = "Сеть", treasury = "SPD", validators = "Ноды", audit = "Журнал", connection = "Система"
    #if os(macOS)
    case spiderConnect = "Spider Connect"
    #endif
    static let primary: [Self] = [.overview, .network, .treasury, .validators, .connection]
    #if os(macOS)
    static let desktop: [Self] = [.overview, .network, .treasury, .validators, .spiderConnect, .connection]
    #endif
    var requiresServer: Bool {
        #if os(macOS)
        if self == .spiderConnect { return false }
        #endif
        return self != .overview && self != .connection
    }
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .network: "network"
        case .treasury: "wallet.bifold"
        case .validators: "server.rack"
        case .audit: "list.bullet.rectangle"
        case .connection: "gearshape"
        #if os(macOS)
        case .spiderConnect: "cable.connector"
        #endif
        }
    }
}

private struct RootPairJoin: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.dismiss) private var dismiss
    @State private var importer = false
    @State private var camera = false
    @State private var payload: String?
    @State private var comparison: String?
    @State private var failure: String?
    var body: some View {
        NavigationStack {
            RootPage {
                RootPanel("Подключение устройства") {
                    if let comparison {
                        Text(comparison).font(.title.monospaced().bold())
                        Text("Сравни этот код с кодом на устройстве владельца. Если они совпадают, подтверди подключение на устройстве владельца.")
                        Button("Владелец подтвердил") {
                            Task {
                                failure = nil
                                do { try await root.finishPairing(); dismiss() }
                                catch { failure = "Сервер пока не подтвердил доступ. Проверь подтверждение на устройстве владельца." }
                            }
                        }.rootPrimaryAction().disabled(root.busy)
                    } else if payload != nil && failure == nil {
                        ProgressView("Отправляем запрос…")
                    } else {
                        Text("Открой приглашение на устройстве владельца.").foregroundStyle(.secondary)
                        #if os(iOS)
                        if DataScannerViewController.isSupported {
                            Button { Task { await openCamera() } } label: { Label("Сканировать QR", systemImage: "qrcode.viewfinder") }
                                .buttonStyle(RootActionStyle())
                        }
                        #endif
                        Button { importer = true } label: { Label("Открыть изображение QR", systemImage: "photo") }
                            .buttonStyle(RootActionStyle(kind: .secondary))
                    }
                    if let failure { Text(failure).foregroundStyle(.secondary).font(.footnote) }
                }
            }.navigationTitle("Подключение по QR")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .frame(minWidth: 300, minHeight: 300)
        .task(id: payload) {
            guard let payload else { return }
            do { comparison = try await root.claimPairing(.init(qr: payload)) }
            catch {
                if !Task.isCancelled { failure = "Не удалось отправить запрос. Проверь адрес сервера и отсканируй новое приглашение."; self.payload = nil }
            }
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.image]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let count = values.fileSize, count <= 10_000_000 else {
                    throw RootFailure.message("Выбери изображение размером до 10 МБ.")
                }
                let scan = VNDetectBarcodesRequest(); scan.symbologies = [.qr]
                try VNImageRequestHandler(url: url).perform([scan])
                let codes = (scan.results ?? []).compactMap(\.payloadStringValue).filter { $0.hasPrefix("spyder-root-pair-v1:") }
                guard codes.count == 1, let code = codes.first else { throw RootFailure.message("На изображении должно быть одно приглашение Spyder Root.") }
                accept(code)
            } catch { failure = "Не удалось прочитать QR с этого изображения." }
        }
        #if os(iOS)
        .sheet(isPresented: $camera) {
            RootPairScanner { code in
                camera = false
                if let code { accept(code) }
                else { failure = "Камера недоступна. Открой изображение QR или разреши доступ к камере в настройках." }
            }
            .presentationDragIndicator(.visible)
        }
        #endif
    }
    private func accept(_ code: String) { failure = nil; payload = code }
    #if os(iOS)
    private func openCamera() async {
        guard await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable else {
            failure = "Камера недоступна. Открой изображение QR или разреши доступ к камере в настройках."; return
        }
        camera = true
    }
    #endif
}

#if os(iOS)
private struct RootPairScanner: UIViewControllerRepresentable {
    let outcome: (String?) -> Void
    func makeCoordinator() -> Reader { Reader(outcome) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        DispatchQueue.main.async { [weak scanner] in
            guard let scanner else { return }
            do { try scanner.startScanning() } catch { context.coordinator.finish(scanner, nil) }
        }
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Reader) { scanner.stopScanning() }
    @MainActor final class Reader: NSObject, DataScannerViewControllerDelegate {
        let outcome: (String?) -> Void
        var done = false
        init(_ outcome: @escaping (String?) -> Void) { self.outcome = outcome }
        func finish(_ scanner: DataScannerViewController, _ value: String?) {
            guard !done else { return }; done = true; scanner.stopScanning(); outcome(value)
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue, value.hasPrefix("spyder-root-pair-v1:") {
                    finish(scanner, value); return
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(scanner, nil)
        }
    }
}
#endif

private struct RootPairImage: View {
    let payload: String
    var body: some View {
        if let image = makeImage() {
            Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
                .frame(maxWidth: 218).padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Одноразовый QR-код подключения")
        }
    }
    private func makeImage() -> CGImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = Data(payload.utf8); filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}

private struct RootPairOwner: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.dismiss) private var dismiss
    @State private var ticket: RootStore.PairInvitation?
    @State private var claim: String?
    @State private var failure: String?
    @State private var processing = false
    var body: some View {
        NavigationStack {
            RootPage {
                RootPanel("Подключить устройство") {
                    if let ticket, ticket.valid {
                        if let claim {
                            Text(ticket.comparison(claim)).font(.title.monospaced().bold())
                            Text("Сравни коды на обоих экранах. Подтверждай только совпадающий код.")
                            Button("Коды совпадают — подтвердить") {
                                processing = true
                                Task {
                                    defer { processing = false }
                                    do { try await root.approvePairing(ticket, target: claim); dismiss() }
                                    catch { failure = "Доступ не подтверждён. Проверь подтверждение системы или создай новый QR." }
                                }
                            }.rootPrimaryAction().disabled(processing)
                        } else {
                            RootPairImage(payload: ticket.qr)
                            Text("Открой Spyder Root на втором устройстве и сканируй QR. Приглашение действует 3 минуты.")
                        }
                    } else if failure == nil { ProgressView("Создаём приглашение…") }
                    if let failure { Text(failure).font(.footnote).foregroundStyle(.secondary) }
                }
            }.navigationTitle("Новое устройство")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() }.disabled(processing) } }
        }
        .frame(minWidth: 310, minHeight: 320)
        .task {
            do {
                let next = try await root.createPairInvitation(); ticket = next
                while next.valid && !Task.isCancelled {
                    if let target = try await root.pairingClaim(next) { claim = target; break }
                    try await Task.sleep(for: .seconds(2))
                }
                if claim != nil {
                    let wait = max(0, Double(next.expires) - Date().timeIntervalSince1970)
                    try await Task.sleep(for: .seconds(wait))
                }
                if !Task.isCancelled { ticket = nil; failure = "Приглашение истекло. Закрой окно и создай новый QR." }
            } catch {
                if !Task.isCancelled { ticket = nil; failure = "Не удалось получить приглашение от сервера." }
            }
        }
    }
}

private struct RootDevicesSheet: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.dismiss) private var dismiss
    @State private var owner = ""
    @State private var outgoing = ""
    @State private var incoming = ""
    @State private var approvalKey: String?
    @State private var approvalProof: RootDeviceProof?
    @State private var askApproval = false
    @State private var problem: String?
    @State private var showPairOwner = false
    @State private var showPairJoin = false

    var body: some View {
        NavigationStack {
            RootPage {
                RootPageHeading(title: "Устройства", subtitle: "Административный доступ к Root")
                RootPanel {
                    RootMenuRow(icon: "laptopcomputer.and.iphone", title: "Это устройство", subtitle: root.connected ? "Доступ подтверждён сервером" : "Доступ пока не подтверждён", chevron: false)
                    if root.devices?.owner == root.publicKey {
                        Button { showPairOwner = true } label: { Label("Подключить устройство", systemImage: "qrcode") }
                            .rootPrimaryAction().disabled(root.busy)
                    } else if !root.connected {
                        Button { showPairJoin = true } label: { Label("Подключить по QR", systemImage: "qrcode.viewfinder") }
                            .rootPrimaryAction().disabled(root.busy)
                    }
                }
                RootPanel {
                    DisclosureGroup("Восстановление и совместимость") {
                    Text(root.publicKey).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    TextField("Публичный ключ владельца", text: $owner).modifier(RootFieldStyle())
                    Button("Создать запрос на подключение") {
                        outgoing = ""; problem = nil
                        do { outgoing = try root.deviceEnrollmentProof(owner: owner.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        catch { problem = error.localizedDescription }
                    }
                    if !outgoing.isEmpty { ShareLink(item: outgoing) { Label("Передать запрос владельцу (5 минут)", systemImage: "square.and.arrow.up") } }
                    }
                }
                if root.connected {
                    RootPanel("Управление доступом") {
                        if let devices = root.devices {
                            Text("Только основной владелец может выдавать и отзывать доступ. Его ключ нельзя отозвать здесь.").font(.footnote)
                            TextField("Вставь запрос устройства", text: $incoming).modifier(RootFieldStyle())
                            Button("Проверить запрос") {
                                problem = nil
                                guard incoming.utf8.count <= 2048,
                                      let proof = try? JSONDecoder().decode(RootDeviceProof.self, from: Data(incoming.utf8)),
                                      TrustedDevnet.isHex(proof.public_key, 64) else { problem = "Запрос устройства недействителен."; return }
                                approvalProof = proof; approvalKey = proof.public_key; askApproval = true
                            }.disabled(root.busy)
                            ForEach(devices.devices) { device in
                                RootMenuRow(icon: "person.badge.key", title: "Подключённое устройство", subtitle: "Авторизовано · администратор", chevron: false)
                                if let enrolled = device.enrolled { LabeledContent("Подключено") { Text(Date(timeIntervalSince1970: TimeInterval(enrolled)), format: .dateTime.day().month().year()) } }
                                DisclosureGroup("Идентификатор") { RootTechnicalText(label: "Публичный ключ", value: device.public_key) }
                                Button("Отозвать доступ", role: .destructive) {
                                    approvalProof = nil; approvalKey = device.public_key; askApproval = true
                                }.disabled(root.busy)
                            }
                        } else {
                            Button("Загрузить список как владелец") { Task { await root.loadDevices() } }.disabled(root.busy)
                        }
                    }
                }
                if let error = problem ?? root.error { Text(error).font(.footnote).foregroundStyle(.red) }
                if let notice = root.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Устройства")
            .task { if root.connected { await root.loadDevices() } }
            .sheet(isPresented: $showPairOwner) { RootPairOwner() }
            .sheet(isPresented: $showPairJoin) { RootPairJoin() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } } }
            .confirmationDialog(approvalProof == nil ? "Отозвать доступ?" : "Разрешить доступ?", isPresented: $askApproval, titleVisibility: .visible) {
                Button("Подтвердить", role: approvalProof == nil ? .destructive : nil) {
                    let proof = approvalProof; let target = approvalKey
                    if proof != nil { incoming = "" }
                    Task { await root.updateDevice(proof: proof, revoke: proof == nil ? target : nil) }
                }
                Button("Отмена", role: .cancel) { }
            } message: {
                Text("Сверь полный публичный ключ с устройством: \(approvalKey ?? "—")")
            }
        }
    }
}

private struct RootSessionsSheet: View {
    @EnvironmentObject private var root: RootStore
    @Environment(\.dismiss) private var dismiss
    @State private var target: ManagedRootSession?
    @State private var confirmEnd = false

    var body: some View {
        NavigationStack {
            RootPage {
                RootPageHeading(title: "Активные сеансы", subtitle: "Входы и недавняя активность в Root")
                if !root.connected || !root.supportsManagedSessions {
                    RootPanel {
                        Label(root.connected ? "Сервер работает в режиме совместимости" : "Нет подключения", systemImage: "info.circle")
                        Text("Авторизация устройства не означает, что у него есть активный сеанс.").font(.footnote).foregroundStyle(.secondary)
                    }
                } else if let sessions = root.managedSessions {
                    if sessions.isEmpty { RootPanel { Text("Сервер не вернул активных сеансов.") } }
                    ForEach(sessions) { session in
                        RootPanel {
                            RootMenuRow(icon: icon(session.platform), title: session.label,
                                        subtitle: session.role == "owner" ? "Владелец" : "Администратор", chevron: false)
                            if session.current { Label("Текущий сеанс", systemImage: "person.crop.circle.badge.checkmark").font(.footnote.weight(.semibold)) }
                            Label(session.active ? "Недавно на связи" : "Нет недавней активности", systemImage: session.active ? "checkmark.circle" : "clock")
                                .font(.subheadline)
                            LabeledContent("Открыт") { stamp(session.created) }
                            LabeledContent("Последняя связь") { stamp(session.last_seen) }
                            if let enrolled = session.enrolled { LabeledContent("Подключён") { stamp(enrolled) } }
                            if let action = session.last_action, let at = session.last_action_at {
                                LabeledContent("Последнее действие") { stamp(at) }
                                Text(actionName(action)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Button("Завершить сеанс", role: .destructive) { target = session; confirmEnd = true }
                                .buttonStyle(RootActionStyle(kind: .destructive)).disabled(root.busy)
                        }
                    }
                } else {
                    RootPanel { Text("Сведения о сеансах пока недоступны.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Сеансы")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button { Task { await root.loadSessions() } } label: { Label("Обновить", systemImage: "arrow.clockwise") } }
            }
            .task {
                while !Task.isCancelled {
                    await root.loadSessions()
                    do { try await Task.sleep(for: .seconds(8)) } catch { break }
                }
            }
            .confirmationDialog("Завершить сеанс?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("Завершить", role: .destructive) { if let target { Task { await root.endSession(target) } } }
            } message: { Text("Авторизация устройства сохранится. Для нового входа понадобится разблокировать Root.") }
        }
    }
    private func stamp(_ value: Int) -> Text { Text(Date(timeIntervalSince1970: TimeInterval(value)), format: .dateTime.day().month().hour().minute()) }
    private func icon(_ platform: String) -> String {
        switch platform { case "iphone": "iphone"; case "ipad": "ipad"; case "mac": "desktopcomputer"; default: "laptopcomputer.and.iphone" }
    }
    private func actionName(_ path: String) -> String {
        switch path {
        case "/admin/network/start": "Запуск сети"
        case "/admin/network/stop": "Остановка сети"
        case "/admin/network/restart": "Перезапуск сети"
        case "/admin/network/autostart": "Настройка автозапуска"
        case "/admin/pair/approve", "/admin/devices/enroll": "Подключение устройства"
        case "/admin/devices/revoke": "Отзыв доступа"
        case "/admin/treasury/authority": "Проверка финансового доступа"
        case "/admin/treasury/transfer": "Запрос на выдачу SPD"
        default: "Действие в Root"
        }
    }
}

private struct RootConsole: View {
    var requestAdminAccess: (() -> Void)? = nil
    init(requestAdminAccess: (() -> Void)? = nil) { self.requestAdminAccess = requestAdminAccess }
    @EnvironmentObject private var root: RootStore
    @State private var selection: RootSection? = .overview
    @State private var mobileSection: RootSection = .overview
    @State private var recipient = ""
    @State private var amount = ""
    @State private var showTreasuryImport = false
    @State private var showIssuanceReview = false
    @State private var showRootDevices = false
    @State private var showRootSessions = false
    #if os(macOS)
    @State private var confirmCopyLegacyTreasury = false
    #endif
    @State private var treasuryPhrase = ""
    @State private var confirmRemoveTreasury = false
    @State private var confirmStop = false
    @State private var confirmRestart = false
    @State private var confirmSend = false
    @State private var showAccess = false
    @State private var connecting = false
    @State private var showDiagnostics = false
    @State private var showDashboardAudit = false
    @State private var showDashboardPolicy = false
    @State private var economySection: RootEconomySection = .economy
    @State private var selectedValidator: RootValidatorSelection?
    @State private var lastTechnicalError: String?
    @State private var showFinancialSettings = false
    @State private var showServerSettings = false
    @State private var reviewedRecipient = ""
    @State private var reviewedAmount = ""
    @State private var reviewedGenesis = ""
    private var blocked: Bool { root.busy || root.refreshing || connecting }
    private var health: RootOperations.Health {
        RootOperations.health(connected: root.connected, configured: root.status?.configured == true,
            running: root.status?.validators.filter(\.running).count ?? 0,
            gateway: root.status?.gateway_running == true, desired: root.status?.desired_running == true,
            consensus: root.status?.consensus?.state, agreed: root.status?.consensus?.agreed == true, lifecycle: root.status?.lifecycle)
    }
    private var canDistribute: Bool {
        RootOperations.canDistribute(health: health, busy: blocked, hasChain: root.status?.chain != nil,
            hasPending: root.status?.pending != nil, hasBalance: root.account != nil,
            treasuryVerified: root.treasuryAuthority.isVerified)
    }
    private var fee: UInt64 { SpiderDevnetSigner.baseGas * SpiderDevnetSigner.defaultGasPrice }
    private var units: UInt64? { try? SpiderProtocolV1.amountUnits(amount) }
    private var cleanRecipient: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var formError: String? {
        if !recipient.isEmpty && (!SpiderDevnetSigner.isValidAddress(cleanRecipient) || cleanRecipient == root.treasuryAddress) {
            return "Укажи корректный адрес другого кошелька Spider."
        }
        if !amount.isEmpty {
            guard let units, let total = RootOperations.total(amount: units, fee: fee) else { return "Укажи положительную сумму, до 9 знаков после запятой." }
            if let account = root.account, total > account.balances["SPD", default: 0] { return "Недостаточно SPD с учётом комиссии." }
        }
        return nil
    }
    private func navigate(_ section: RootSection) {
        #if os(iOS)
        mobileSection = section
        #else
        selection = section
        #endif
    }
    var body: some View {
        Group {
            #if os(iOS)
            TabView(selection: $mobileSection) {
                ForEach(RootSection.primary) { item in
                    NavigationStack {
                        detail(item)
                    }
                    .tabItem { Label(item.rawValue, systemImage: item.icon) }
                    .tag(item)
                }
            }
            #else
            NavigationSplitView {
                List(selection: $selection) {
                    ForEach(RootSection.desktop) { item in
                        NavigationLink(value: item) { Label(item.rawValue, systemImage: item.icon) }
                    }
                }.listStyle(.sidebar).navigationTitle("Spyder Root").navigationSplitViewColumnWidth(min: 185, ideal: 215)
            } detail: { detail(selection ?? .overview) }
            #endif
        }
        .task {
            while !Task.isCancelled {
                if !root.busy && !connecting && !confirmSend && !showTreasuryImport && !confirmStop && !confirmRestart { await root.refresh() }
                do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { break }
            }
        }
        .sheet(isPresented: $showIssuanceReview) { RootIssuanceReview() }
        .sheet(isPresented: $showDashboardAudit) {
            NavigationStack { audit.navigationTitle("Журнал").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showDashboardAudit = false } } } }
        }
        .sheet(isPresented: $showDashboardPolicy) {
            NavigationStack { RootPage { monetaryOverview(expanded: true); RootMonetaryDetails() }.navigationTitle("M-01").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showDashboardPolicy = false } } } }
        }
        .sheet(item: $selectedValidator) { item in RootNodeDetail(index: item.id).environmentObject(root) }
        .sheet(isPresented: $showRootDevices) { RootDevicesSheet().environmentObject(root) }
        .sheet(isPresented: $showRootSessions) { RootSessionsSheet().environmentObject(root) }
        .sheet(isPresented: $showTreasuryImport, onDismiss: { treasuryPhrase = "" }) { treasuryImportSheet }
        .confirmationDialog("Остановить все четыре валидатора?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Остановить сеть", role: .destructive) { Task { await root.command("/admin/network/stop") } }
        } message: { Text("Новые переводы будут закрыты. Ожидающие операции останутся в очереди. Root дождётся завершения процессов. Автозапуск будет выключен.") }
        .confirmationDialog("Перезапустить локальную сеть?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Перезапустить", role: .destructive) { Task { await root.command("/admin/network/restart") } }
        } message: { Text("Root сначала дождётся завершения процессов, затем запустит их снова. Genesis, ключи и журналы не удаляются.") }
        .confirmationDialog("Подписать перевод тестовых SPD?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Подписать и отправить") {
                let to = reviewedRecipient, value = reviewedAmount, genesis = reviewedGenesis
                Task {
                    guard root.status?.manifest?.genesis_hash == genesis, root.connected else {
                        root.error = "Сеть изменилась. Проверь перевод ещё раз."; return
                    }
                    await root.sendSPD(to: to, amount: value, expectedGenesis: genesis)
                }
            }
        } message: { Text("\(reviewedAmount) SPD → \(reviewedRecipient)\nКомиссия: \(formatSPD(fee)) SPD. Только Devnet.") }
        .sheet(isPresented: $showAccess, onDismiss: { root.access = nil }) { accessSheet }
        .onChange(of: root.unlocked) { _, unlocked in
            if !unlocked { showDashboardAudit = false }
        }
        .onChange(of: root.error) { _, message in
            if let message { lastTechnicalError = message }
        }
        .sheet(isPresented: $showDiagnostics) { diagnosticsSheet }
        .sheet(isPresented: $showFinancialSettings) { financialSettingsSheet }
    }
    private func detail(_ item: RootSection) -> some View {
        VStack(spacing: 0) {
            if !root.unlocked, let requestAdminAccess {
                Button(action: requestAdminAccess) {
                    Label("Подключить административный ключ", systemImage: "key")
                        .font(.footnote.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 11).background(RootDesign.surface)
                }.buttonStyle(.plain)
            } else if !root.connected && item.requiresServer {
                Button { openConnection() } label: {
                    Label(root.status == nil ? "Подключить Root" : "Нет связи · данные не актуальны", systemImage: "wifi.slash")
                        .font(.footnote.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 11).background(RootDesign.surface)
                }.buttonStyle(.plain)
            }
            #if os(iOS)
            if requestAdminAccess != nil && !root.unlocked && item == .connection {
                // Engineering workspaces are intentionally independent of administrative keys.
                RootPage { RootEngineeringWorkspaces(showLab: false) }
            } else {
                page(item).disabled(requestAdminAccess != nil && !root.unlocked && item != .overview)
            }
            #else
            page(item).disabled(requestAdminAccess != nil && !root.unlocked && item != .overview)
            #endif
        }
        .navigationTitle(item.rawValue)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await root.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(blocked).help("Обновить").accessibilityLabel("Обновить")
                Button { root.lock() } label: { Image(systemName: "lock.fill") }.disabled(!root.unlocked).help("Заблокировать").accessibilityLabel("Заблокировать")
            }
        }
    }
    private func openConnection() {
        #if os(iOS)
        mobileSection = .connection
        #else
        selection = .connection
        #endif
    }
    @ViewBuilder private func page(_ section: RootSection) -> some View {
        switch section {
        case .overview: overview
        case .network: network
        case .treasury: treasury
        case .validators: validators
        case .audit: audit
        case .connection: connection
        #if os(macOS)
        case .spiderConnect: SpiderConnectWorkspace()
        #endif
        }
    }
    private var networkReady: Bool { health == .ready }
    private var healthColor: Color {
        switch health {
        case .ready: return .green
        case .mismatch: return .red
        case .waiting, .degraded, .stopping: return .orange
        default: return .secondary
        }
    }
    private var healthExplanation: String {
        switch health {
        case .disconnected: return "Подключите Root, чтобы получить актуальные данные."
        case .unconfigured: return "Доверенная Devnet не найдена. Создание новой сети отключено."
        case .stopped: return "Валидаторы остановлены. Для продолжения запустите сеть."
        case .stopping: return "Новые операции закрыты. Root ожидает безопасного завершения валидаторов."
        case .degraded: return "Не все компоненты сети готовы. Проверьте раздел «Ноды»."
        case .waiting: return "Валидаторы согласуют состояние. Переводы пока недоступны."
        case .mismatch: return "Валидаторы не согласованы. Переводы заблокированы."
        case .ready: return "Четыре локальных валидатора согласованы."
        }
    }
    private var dashboardAuthorized: Bool { root.unlocked && root.connected && root.rootAuthority == .verified }
    private var dashboardHeight: String {
        guard dashboardAuthorized, networkReady, let height = root.status?.consensus?.common_height else { return "—" }
        return String(height)
    }
    private var dashboardRPC: String {
        guard dashboardAuthorized, let value = root.dashboardHistory.samples.last?.rpcMilliseconds else { return "—" }
        return String(format: "%.1f мс", value)
    }
    private var dashboardWarnings: [String] {
        guard dashboardAuthorized else { return [] }
        var items: [String] = []
        if health != .ready { items.append(healthExplanation) }
        if root.status?.lifecycle_error != nil { items.append("Служба Root сообщает об ошибке управления") }
        if root.status?.notifications?.last_error != nil { items.append("Служба уведомлений сообщает об ошибке") }
        if root.status?.pending != nil { items.append("Перевод Treasury ожидает подтверждения") }
        return items
    }
    private var overview: some View {
        RootPage {
            HStack(alignment: .center, spacing: 12) {
                RootBrandMark(size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Spyder Root").font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text("Network Control Center").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { showDashboardAudit = true } label: { Image(systemName: "bell").font(.title3).frame(width: 44, height: 44).background(RootDesign.surface, in: Circle()) }
                    .buttonStyle(.plain).disabled(!dashboardAuthorized).accessibilityLabel("Последние события")
            }.padding(.horizontal, 4)
            dashboardHero
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                dashboardMetric("Консенсус", dashboardAuthorized ? health.title : "Нет данных", "checkmark.shield", .network)
                dashboardMetric("RPC · средняя", dashboardRPC, "waveform.path", .network)
                dashboardMetric("Шлюз", dashboardAuthorized ? (root.status?.gateway_running == true ? "В сети" : "Остановлен") : "—", "network", .network)
                dashboardMetric("Инфраструктура", dashboardAuthorized ? "\(liveCount) / 4" : "—", "server.rack", .validators)
            }
            RootPanel("Активность сети") {
                Text("Локальная история ответов · до 120 измерений / 30 минут").font(.caption).foregroundStyle(.secondary)
                RootDashboardChart(samples: dashboardAuthorized ? root.dashboardHistory.samples : [], metric: .height)
                Divider()
                RootDashboardChart(samples: dashboardAuthorized ? root.dashboardHistory.samples : [], metric: .rpc)
                Text("RPC: среднее четырёх успешных status-запросов валидаторов. Пропуски не заменяются нулями.").font(.caption).foregroundStyle(.secondary)
            }
            RootPanel {
                Label("Казначейство", systemImage: "wallet.bifold").font(.headline).foregroundStyle(RootDesign.accent)
                Text(confirmedBalance).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit().minimumScaleFactor(0.55)
                Text("Тестовые SPD · Devnet").font(.caption).foregroundStyle(.secondary)
                if dashboardAuthorized, let account = root.account, root.balanceNotice == nil {
                    LabeledContent("Высота баланса", value: String(account.height)).font(.caption)
                }
                if let notice = root.balanceNotice, dashboardAuthorized { Text(notice).font(.caption).foregroundStyle(.secondary) }
                Button { navigate(.treasury) } label: { Label("Казначейство", systemImage: "arrow.right") }.buttonStyle(RootActionStyle(kind: .secondary))
            }
            monetaryOverview(expanded: false)
            RootPanel("Безопасность") {
                RootMenuRow(icon: "key", title: "Root Authority", subtitle: dashboardAuthorized ? root.rootAuthority.title : "Нет подтверждённого сеанса", chevron: false)
                Divider()
                RootMenuRow(icon: "lock.shield", title: "Treasury Authority", subtitle: dashboardAuthorized ? root.treasuryAuthority.title : "Нет подтверждённого сеанса", chevron: false)
                Button { navigate(.connection) } label: { RootMenuRow(icon: "laptopcomputer.and.iphone", title: "Устройства и доступ", subtitle: "Управление полномочиями") }.buttonStyle(.plain)
            }
            RootPanel("Последние события") {
                if !dashboardAuthorized {
                    Text("Подключите Root для получения журнала.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(dashboardWarnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                    }
                    if let notice = root.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    if let fetched = root.auditLastRefresh {
                        Text("Журнал обновлён · " + fetched.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                        if root.audit.isEmpty { Text("Журнал пуст.").font(.subheadline).foregroundStyle(.secondary) }
                    } else { Text("Журнал пока недоступен.").font(.subheadline).foregroundStyle(.secondary) }
                    if let notifications = root.status?.notifications {
                        LabeledContent("Уведомления", value: notifications.configured ? "Настроены" : "Не настроены").font(.caption)
                        if let queued = notifications.queued { LabeledContent("В очереди", value: String(queued)).font(.caption) }
                    }
                    ForEach(root.audit.prefix(3)) { entry in
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(auditTitle(entry)).font(.subheadline.weight(.semibold))
                            Text(auditResult(entry.result)).font(.caption).foregroundStyle(.secondary)
                            Text(Date(timeIntervalSince1970: TimeInterval(entry.at)), format: .dateTime).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Button { showDashboardAudit = true } label: { RootMenuRow(icon: "list.bullet.rectangle", title: "Открыть журнал", subtitle: "Последние операции Root") }.buttonStyle(.plain)
                }
            }
            networkPowerPanel
        }
    }
    private var dashboardHero: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpiderWaveView().frame(height: 130)
            VStack(alignment: .leading, spacing: 13) {
                Text("Spyder Network").font(.subheadline.weight(.semibold)).foregroundStyle(RootDesign.darkAccent)
                Text("Private Devnet").font(.system(.largeTitle, design: .default).weight(.bold)).foregroundStyle(.white)
                HStack(spacing: 8) {
                    Circle().fill(dashboardAuthorized ? healthColor : Color.gray).frame(width: 8, height: 8)
                    Text(dashboardAuthorized ? powerLabel : "Нет подтверждённого соединения").font(.subheadline.weight(.medium)).foregroundStyle(Color(white: 0.75))
                }
                Rectangle().fill(Color.white.opacity(0.13)).frame(height: 1)
                HStack(alignment: .top, spacing: 16) {
                    dashboardHeroMetric("Высота блока", dashboardHeight)
                    dashboardHeroMetric("Валидаторы", dashboardAuthorized ? "\(liveCount) / 4" : "— / 4")
                }
                if dashboardAuthorized, let date = root.lastRefresh {
                    Text("Последний проверенный ответ · " + date.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(Color(white: 0.65))
                }
                if !root.unlocked, let requestAdminAccess {
                    Button("Подключить административный ключ", action: requestAdminAccess).buttonStyle(RootActionStyle())
                } else if !root.connected {
                    Button("Подключиться к Root") { navigate(.connection) }.buttonStyle(RootActionStyle())
                } else if dashboardAuthorized {
                    Button { navigate(.network) } label: { Label("Управление сетью", systemImage: "slider.horizontal.3") }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(RootDesign.darkAccent)
                        .buttonStyle(.plain).frame(minHeight: 44)
                }
            }.padding(20)
        }.background(RootDesign.night).clipShape(RoundedRectangle(cornerRadius: RootDesign.radius, style: .continuous))
    }
    private func dashboardHeroMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(Color(white: 0.65))
            Text(value).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(.white).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    private func dashboardMetric(_ title: String, _ value: String, _ icon: String, _ destination: RootSection) -> some View {
        Button { navigate(destination) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(RootDesign.accent)
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.system(.headline, design: .rounded)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                .background(RootDesign.surface, in: RoundedRectangle(cornerRadius: RootDesign.radius, style: .continuous))
        }.buttonStyle(.plain).accessibilityElement(children: .combine)
    }
    private func monetaryOverview(expanded: Bool) -> some View {
        RootPanel {
            if expanded { SpiderWaveView().frame(height: 112).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
            Text("Monetary Protocol 1.0 · M-01").font(.subheadline.weight(.semibold)).foregroundStyle(RootDesign.accent)
            Text(RootDashboardPolicy.maxSupply).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit().minimumScaleFactor(0.55)
            Text("Максимальное предложение · SPD").font(.caption).foregroundStyle(.secondary)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    Rectangle().fill(RootDesign.accent).frame(width: proxy.size.width * 0.75)
                    Rectangle().fill(RootDesign.accent.opacity(0.24))
                }.clipShape(Capsule())
            }.frame(height: 9).accessibilityHidden(true)
            LabeledContent("Genesis · 75%", value: RootDashboardPolicy.genesis + " SPD").font(.footnote)
            LabeledContent("Награды · 25%", value: RootDashboardPolicy.reserve + " SPD").font(.footnote)
            if expanded {
                Divider()
                LabeledContent("Период наград", value: "15 лет")
                LabeledContent("Сокращение в год", value: "10%")
                LabeledContent("Комиссии", value: "90% / 10%")
                LabeledContent("Сжигание", value: "0%")
                LabeledContent("Точность", value: "9 знаков")
            }
            Divider()
            Label("Internal Mainnet не активирован", systemImage: "lock.shield").font(.subheadline.weight(.medium)).foregroundStyle(RootDesign.accent)
            Text("Утверждённая политика, не фактический баланс или обращающееся предложение. Управление сетью относится к Devnet.").font(.caption).foregroundStyle(.secondary)
            if !expanded { Button { showDashboardPolicy = true } label: { RootMenuRow(icon: "chart.pie", title: "Денежная политика", subtitle: "Утверждённые параметры") }.buttonStyle(.plain) }
        }
    }
    private var confirmedBalance: String {
        guard dashboardAuthorized, root.balanceNotice == nil, let account = root.account,
              let height = root.status?.consensus?.common_height, account.height >= height else { return "— SPD" }
        return formatSPD(account.balances["SPD", default: 0]) + " SPD"
    }
    // Same controls on Overview and Network; UI derives from signed server status,
    // never from an optimistic local switch or a mere process count.
    private var lifecycleSupported: Bool { root.status?.lifecycle_version == 1 }
    private var liveCount: Int { root.status?.validators.filter(\.running).count ?? 0 }
    private var anyRunning: Bool { liveCount > 0 || root.status?.gateway_running == true || root.status?.desired_running == true }
    private var powerBlocked: Bool { blocked || !root.unlocked || !root.connected || !lifecycleSupported || health == .stopping }
    private var powerColor: Color { health == .ready ? Color(red: 0.133, green: 0.773, blue: 0.369) : healthColor }
    private var powerLabel: String {
        switch health {
        case .ready: return "Работает"
        case .stopped: return "Остановлена"
        case .stopping: return "Останавливается"
        case .waiting: return "Синхронизация"
        case .disconnected: return "Нет связи"
        case .unconfigured: return "Не настроена"
        case .degraded: return root.status?.desired_running == true ? "Частично доступна" : "Неполная остановка"
        case .mismatch: return "Расхождение"
        }
    }
    private var networkPowerPanel: some View {
        RootPanel {
            HStack(alignment: .top) {
                Label("Private Devnet", systemImage: "network").font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                RootStatusPill(text: powerLabel, color: powerColor)
            }
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "power").foregroundStyle(powerColor)
                    Text("Управление сетью").font(.headline)
                    if health == .stopping || health == .waiting || root.busy { ProgressView().controlSize(.small) }
                }
                Text(health == .stopped ? "Сохранённое состояние · ручной запуск" : healthExplanation)
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if health == .stopping {
                    if let elapsed = root.status?.stop_seconds {
                        Text("Ожидание: \(elapsed) сек. Без принудительной остановки.").font(.caption).foregroundStyle(.secondary)
                    }
                    if root.status?.restart_pending == true { Text("Затем сеть запустится снова").font(.caption) }
                } else if health == .disconnected {
                    Button("Подключиться к Root") {
                        if !root.unlocked, let requestAdminAccess { requestAdminAccess() }
                        else { navigate(.connection) }
                    }.buttonStyle(RootActionStyle())
                } else if health == .unconfigured {
                    Button("Проверить сеть") { navigate(.network) }.buttonStyle(RootActionStyle(kind: .secondary))
                } else {
                    Button {
                        if anyRunning { confirmStop = true }
                        else { Task { await root.command("/admin/network/start") } }
                    } label: {
                        Label(anyRunning ? "Остановить сеть" : "Запустить сеть", systemImage: anyRunning ? "stop.fill" : "play.fill")
                    }.buttonStyle(RootActionStyle(kind: anyRunning ? .destructive : .primary)).disabled(powerBlocked)
                    if anyRunning {
                        Button("Перезапустить сеть") { confirmRestart = true }
                            .buttonStyle(RootActionStyle(kind: .secondary)).disabled(powerBlocked)
                    }
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 10)
            if root.connected && !lifecycleSupported {
                Label("Для управления необходимо обновить службу Root.", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
            }
            if root.status?.lifecycle_error != nil, root.connected {
                Button { showDiagnostics = true } label: {
                    Label("Сбой управления сетью · подробнее", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
                }.buttonStyle(.plain)
            }
            if let date = root.lastRefresh {
                Divider()
                Label((root.connected ? "Обновлено: " : "Последний ответ: ") + date.formatted(date: .omitted, time: .standard), systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var lifecycleSettings: some View {
        RootPanel("Управление запуском") {
            Toggle(isOn: Binding(get: { root.status?.auto_start == true }, set: { value in
                Task { await root.command("/admin/network/autostart", payload: ["enabled": value]) }
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Автозапуск сети").font(.subheadline.weight(.semibold))
                    Text("При входе в macOS. Остановка отключает автозапуск.").font(.caption).foregroundStyle(.secondary)
                }
            }.toggleStyle(.switch).disabled(powerBlocked || root.status?.configured != true)
        }
    }
    private func metric(_ label: String, _ value: String, _ icon: String) -> some View {
        RootPanel {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
    private var network: some View {
        RootPage {
            RootPageHeading(title: "Сеть", subtitle: "Состояние блокчейна и финализация")
            RootPanel {
                Button { showIssuanceReview = true } label: {
                    RootMenuRow(icon: "checkmark.shield", title: "Эмиссия SPD", subtitle: "Офлайн-кандидат · без выпуска монет")
                }.buttonStyle(.plain)
            }
            RootPanel("Internal Mainnet · M-01") {
                Label("Выпуск SPD заблокирован", systemImage: "lock.shield").foregroundStyle(.orange)
                if root.connected, let readiness = root.status?.mainnet_readiness, readiness.isRecognizedBlocked {
                    LabeledContent("Контроллер", value: "Devnet")
                    LabeledContent("Незакрытые группы проверок", value: String(readiness.blockers.count))
                } else {
                    Text("Нет подтверждённого статуса готовности от Root. Запуск Mainnet недоступен.").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Этот экран не активирует Mainnet. Балансы и управление ниже относятся только к Devnet.").font(.footnote).foregroundStyle(.secondary)
            }
            networkPowerPanel
            if root.connected, let manifest = root.status?.manifest {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 12)], spacing: 12) {
                    metric("Согласованный блок", networkReady ? root.status?.consensus?.common_height.map { String($0) } ?? "—" : "—", "cube")
                    metric("Валидаторы", "\(liveCount) / 4", "server.rack")
                }
                RootPanel("Финализация") {
                    Label(health.title, systemImage: "checkmark.shield").foregroundStyle(healthColor)
                    Text(healthExplanation).font(.subheadline).foregroundStyle(.secondary)
                    LabeledContent("Начальная эмиссия", value: manifest.supply_spd + " SPD")
                }
                lifecycleSettings
                RootPanel {
                    Button { showDiagnostics = true } label: { RootMenuRow(icon: "stethoscope", title: "Диагностика сети", subtitle: "Проверка доверенных параметров") }.buttonStyle(.plain)
                }
            }
        }
    }
    private var authorityPanel: some View {
        RootPanel("Финансовый доступ") {
            RootMenuRow(icon: treasuryIcon, title: root.treasuryAuthority.isVerified && root.connected ? "Доступ подтверждён" : "Защита казначейства", subtitle: financialSubtitle, chevron: false)
            if case .mismatch(let reason) = root.treasuryAuthority { Text(reason).font(.footnote).foregroundStyle(.red) }
            switch root.treasuryAuthority {
            case .notConnected, .mismatch:
                Button("Подключить финансовый ключ") { showTreasuryImport = true }
                    .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked || root.trusted == nil || TreasuryVault.exists)
            case .connected:
                Button("Подтвердить доступ") { Task { await root.verifyTreasury() } }
                    .buttonStyle(RootActionStyle()).disabled(blocked || !root.connected)
            case .verified:
                if !root.connected { Text("Для подтверждения нужна связь с Root.").font(.footnote).foregroundStyle(.secondary) }
            }
            #if os(macOS)
            if root.canCopyLegacyTreasury {
                Button("Восстановить финансовый доступ на Mac") { confirmCopyLegacyTreasury = true }
                    .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked)
                    .confirmationDialog("Проверить и скопировать ключ казны?", isPresented: $confirmCopyLegacyTreasury, titleVisibility: .visible) {
                        Button("Подтвердить копирование") { root.copyLegacyTreasury() }
                        Button("Отмена", role: .cancel) { }
                    } message: {
                        Text("macOS запросит подтверждение. Копия создаётся только при совпадении ключа Mac и доверенного адреса казны. Исходная запись останется без изменений.")
                    }
            }
            #endif
            Text("Управление сетью не даёт права на переводы. Финансовый ключ хранится только на устройстве.").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var financialSubtitle: String {
        switch root.treasuryAuthority {
        case .notConnected: return "Переводы на этом устройстве недоступны"
        case .connected: return "Ключ сохранён · подтвердите перед переводом"
        case .verified: return root.connected ? "Переводы требуют подтверждения владельца" : "Нет связи с Root"
        case .mismatch: return "Ключ не соответствует казначейству"
        }
    }
    private var financialSettingsSheet: some View {
        NavigationStack {
            RootPage {
                RootPageHeading(title: "Безопасность", subtitle: "Финансовый доступ на этом устройстве")
                RootPanel {
                    RootTechnicalText(label: "Доверенный адрес казначейства", value: root.treasuryAddress)
                    Text(financialSubtitle).font(.subheadline).foregroundStyle(.secondary)
                    if TreasuryVault.exists {
                        Button("Удалить локальный финансовый ключ", role: .destructive) {
                            confirmRemoveTreasury = true
                        }.buttonStyle(RootActionStyle(kind: .destructive)).disabled(blocked)
                    }
                }
            }.navigationTitle("Финансовый доступ")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { showFinancialSettings = false } } }
                .confirmationDialog("Удалить ключ казначейства с устройства?", isPresented: $confirmRemoveTreasury, titleVisibility: .visible) {
                    Button("Удалить с устройства", role: .destructive) { root.removeTreasury() }
                    Button("Отмена", role: .cancel) { }
                } message: { Text("Финансовые операции станут недоступны. Без резервной копии фразы восстановить ключ будет невозможно.") }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
    private var treasuryIcon: String {
        switch root.treasuryAuthority {
        case .verified: return "checkmark.seal.fill"
        case .connected: return "key"
        case .mismatch: return "xmark.octagon.fill"
        case .notConnected: return "lock.slash"
        }
    }
    private var treasuryImportSheet: some View {
        NavigationStack {
            RootPage {
                RootPanel("Ключ казначейства") {
                    Text("Введи исходную фразу казначейства доверенной Devnet. Адрес вычисляется на устройстве и должен совпасть с:").font(.subheadline).foregroundStyle(.secondary)
                    Text(root.treasuryAddress).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    SecureField("Фраза казначейства", text: $treasuryPhrase).modifier(RootFieldStyle())
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                        .privacySensitive()
                    Button("Сохранить на устройстве") {
                        let value = treasuryPhrase; treasuryPhrase = ""
                        Task { await root.importTreasury(value); if root.treasuryAuthority == .connected { showTreasuryImport = false; if root.connected { await root.verifyTreasury() } } }
                    }.buttonStyle(RootActionStyle()).disabled(treasuryPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || root.busy)
                    Text("Фраза хранится только в Keychain этого устройства (без синхронизации, с подтверждением Face ID / код-паролем), не передаётся на сервер и не записывается в журналы. Если адрес не совпадает — ключ не сохраняется.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Финансовый доступ")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { treasuryPhrase = ""; showTreasuryImport = false } } }
        }.frame(minWidth: 320, minHeight: 380)
    }
    private var treasury: some View {
        RootPage {
            RootPageHeading(title: "SpyderCoin", subtitle: "Экономика, эмиссия и казначейство")
            Picker("Раздел SPD", selection: $economySection) {
                ForEach(RootEconomySection.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if economySection == .economy {
                monetaryOverview(expanded: true)
                RootMonetaryDetails()
                RootPanel("Genesis Review") {
                    Label("Офлайн-проверка · выпуск заблокирован", systemImage: "lock.shield").foregroundStyle(RootDesign.accent)
                    Text("Проверка кандидата Genesis и подписей без изменения сети или выпуска монет.").font(.subheadline).foregroundStyle(.secondary)
                    Button("Проверить Genesis") { showIssuanceReview = true }.buttonStyle(RootActionStyle())
                }
            } else {
            RootPanel("Доступный баланс") {
                Text(confirmedBalance).font(.largeTitle.weight(.bold)).monospacedDigit().minimumScaleFactor(0.65)
                if let notice = root.balanceNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                LabeledContent("Начальная эмиссия", value: root.connected ? root.status?.manifest.map { $0.supply_spd + " SPD" } ?? "—" : "—")
                Text("Только тестовые монеты. Выдача не увеличивает эмиссию.").font(.footnote).foregroundStyle(.secondary)
            }
            authorityPanel
            if let pending = root.status?.pending {
                RootPanel("Ожидает финализации") {
                    DisclosureGroup("Детали транзакции") { RootTechnicalText(label: "ID", value: pending.id).padding(.top, 8) }
                    Text("Следующая отправка станет доступна после подтверждения или безопасного истечения срока.").foregroundStyle(.secondary)
                    Button("Повторить доставку той же транзакции") { Task { await root.command("/admin/treasury/retry") } }.buttonStyle(RootActionStyle(kind: .secondary))
                        .disabled(blocked || !networkReady || !root.treasuryAuthority.isVerified)
                }
            } else {
                RootPanel("Выдать тестовые SPD") {
                    Text("Получатель").font(.caption).foregroundStyle(.secondary)
                    TextField("Адрес spider1…", text: $recipient).modifier(RootFieldStyle())
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                    Text("Сумма SPD").font(.caption).foregroundStyle(.secondary)
                    TextField("0", text: $amount).modifier(RootFieldStyle())
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    LabeledContent("Комиссия (лимит)", value: formatSPD(fee) + " SPD")
                    if let units, let total = RootOperations.total(amount: units, fee: fee) {
                        LabeledContent("Всего (макс.)", value: formatSPD(total) + " SPD")
                    }
                    if let formError { Label(formError, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red) }
                    if !root.treasuryAuthority.isVerified {
                        Label("Подтвердите финансовый доступ для перевода.", systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                    } else if !canDistribute { Text(health == .ready ? (root.balanceNotice ?? "Дождись завершения обновления.") : healthExplanation).font(.footnote).foregroundStyle(.secondary) }
                    Button("Проверить выдачу") {
                        reviewedRecipient = cleanRecipient; reviewedAmount = amount
                        reviewedGenesis = root.status?.manifest?.genesis_hash ?? ""
                        confirmSend = true
                    }.buttonStyle(RootActionStyle()).disabled(!canDistribute || formError != nil || recipient.isEmpty || amount.isEmpty)
                }
            }
            RootPanel {
                Button { showFinancialSettings = true } label: { RootMenuRow(icon: "lock.shield", title: "Финансовая безопасность", subtitle: "Локальный ключ и настройки") }.buttonStyle(.plain)
            }
            RootPanel("Транзакции Treasury · Devnet") {
                if dashboardAuthorized, let entries = root.treasuryHistory {
                    if entries.isEmpty { Text("В полученном диапазоне нет транзакций, доступных на согласованной высоте.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(entries.prefix(20)) { entry in
                        let payload = entry.transaction.payload
                        let incoming = payload.recipient == root.treasuryAddress && payload.sender != root.treasuryAddress
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: incoming ? "arrow.down.left.circle" : "arrow.up.right.circle").foregroundStyle(RootDesign.accent)
                                Text(incoming ? "Входящий перевод" : "Исходящий перевод").font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            Text(payload.asset_id == "SPD" ? RootDashboardPolicy.format(payload.amount) + " SPD" : "\(payload.amount) атомарных единиц · \(payload.asset_id)").font(.headline).monospacedDigit()
                            LabeledContent("Блок", value: String(entry.height)).font(.caption)
                            DisclosureGroup("Детали") {
                                RootTechnicalText(label: "ID", value: entry.id)
                                RootTechnicalText(label: "Отправитель", value: payload.sender)
                                RootTechnicalText(label: "Получатель", value: payload.recipient)
                                RootTechnicalText(label: "Хеш блока", value: entry.block_hash)
                            }.font(.footnote)
                        }
                        if entry.id != entries.prefix(20).last?.id { Divider() }
                    }
                    if root.treasuryHistoryHasMore || entries.count > 20 { Text("Есть более ранние данные. Полная пагинация появится в Explorer.").font(.caption).foregroundStyle(.secondary) }
                    Text("Последняя страница истории от доверенного контроллера, не независимая проверка доказательств. Только Devnet.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Нет подтверждённой страницы истории от контроллера.").font(.footnote).foregroundStyle(.secondary) }
            }
            RootPanel("События Treasury") {
                if dashboardAuthorized, let refreshed = root.auditLastRefresh {
                    let entries = Array(root.audit.filter { $0.action.hasPrefix("treasury/") || $0.action.hasPrefix("/admin/treasury/") }.prefix(10))
                    if entries.isEmpty { Text("Нет событий в полученном журнале.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(auditResult(entry.result)).font(.subheadline.weight(.semibold))
                            Text(entry.action).font(.caption.monospaced()).textSelection(.enabled)
                            Text(Date(timeIntervalSince1970: TimeInterval(entry.at)), format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Получено: \(refreshed.formatted(.dateTime.hour().minute().second())). Административный журнал, не полный индекс транзакций.").font(.caption).foregroundStyle(.secondary)
                } else { Text("Нет свежих данных журнала.").font(.footnote).foregroundStyle(.secondary) }
            }
            }
        }
    }
    private var validators: some View {
        RootPage {
            RootPageHeading(title: "Ноды", subtitle: "Четыре валидатора Spyder Devnet")
            RootPanel("Консенсус") {
                RootStatusPill(text: health.title, color: healthColor)
                Text(healthExplanation).font(.subheadline).foregroundStyle(.secondary)
                LabeledContent("Общий блок", value: dashboardAuthorized && root.status?.consensus?.agreed == true ? root.status?.consensus?.common_height.map { String($0) } ?? "—" : "—")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                ForEach(0..<4) { index in
                    Button { selectedValidator = .init(id: index) } label: {
                        RootNodeSummary(index: index).environmentObject(root)
                    }.buttonStyle(.plain)
                }
            }
            RootPanel("Инфраструктура") {
                LabeledContent("Свободно на диске", value: dashboardAuthorized ? root.status.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0.free_bytes), countStyle: .file) } ?? "—" : "—")
                if dashboardAuthorized, let updated = root.lastRefresh { LabeledContent("Последний ответ", value: updated.formatted(.dateTime.hour().minute().second())) }
                Text("История локальная: до 120 ответов за 30 минут. CPU — показатель процесса ps, RAM — RSS, RPC — задержка запроса статуса. Серверные измерения ресурсов могут повторяться между ответами.").font(.caption).foregroundStyle(.secondary)
            }
            RootPanel {
                Label("Локальная инфраструктура", systemImage: "desktopcomputer").font(.headline)
                Text("Валидаторы работают на одном Mac. Это частная тестовая сеть.").font(.subheadline).foregroundStyle(.secondary)
                Button { showDiagnostics = true } label: { RootMenuRow(icon: "stethoscope", title: "Расширенная диагностика", subtitle: "RPC и показатели процессов") }.buttonStyle(.plain)
            }
        }
    }
    private var audit: some View {
        RootPage {
            RootPageHeading(title: "Журнал", subtitle: "Административные и финансовые операции")
            if !dashboardAuthorized || root.auditLastRefresh == nil || root.audit.isEmpty {
                ContentUnavailableView("Нет доступных событий", systemImage: "list.bullet.rectangle", description: Text("Обнови данные, чтобы получить журнал операций."))
            } else {
                RootPanel("Последние операции") {
                    ForEach(root.audit) { entry in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: entry.result == "finalized" ? "checkmark.circle" : "clock")
                                .foregroundStyle(entry.result == "finalized" ? Color.green : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(auditTitle(entry)).font(.subheadline.weight(.medium))
                                Text(auditResult(entry.result)).font(.caption).foregroundStyle(.secondary)
                                DisclosureGroup("Детали") {
                                    RootTechnicalText(label: "Операция", value: entry.action)
                                    RootTechnicalText(label: "Ответ", value: entry.result)
                                }.font(.caption)
                            }
                            Spacer(minLength: 4)
                            Text(Date(timeIntervalSince1970: TimeInterval(entry.at)), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                        }
                        if entry.id != root.audit.last?.id { Divider() }
                    }
                }
            }
        }
    }
    private func auditTitle(_ entry: RootAudit.Entry) -> String {
        if entry.action.hasPrefix("treasury/") {
            switch entry.result {
            case "finalized": return "Перевод подтверждён"
            case "expired": return "Срок транзакции истёк"
            default: return "Событие казначейства"
            }
        }
        switch entry.action {
        case "/admin/treasury/transfer": return "Запрос на выдачу SPD"
        case "/admin/treasury/retry": return "Повтор доставки"
        case "/admin/network/start": return "Запуск сети"
        case "/admin/network/stop": return "Остановка сети"
        case "/admin/network/restart": return "Перезапуск сети"
        case "/admin/network/create": return "Создание Devnet"
        case "/admin/network/autostart": return "Настройка автозапуска"
        default: return "Административное действие"
        }
    }
    private func auditResult(_ result: String) -> String {
        switch result {
        case "finalized": return "Подтверждено"
        case "expired": return "Срок истёк"
        case "ok", "success": return "Выполнено"
        default: return "Событие зарегистрировано"
        }
    }
    private var connection: some View {
        RootPage {
            RootPageHeading(title: "Система", subtitle: "Устройства, подключение и безопасность")
            RootPanel {
                RootMenuRow(icon: "lock.shield", title: root.connected ? "Root подключён" : "Подключение к Root", subtitle: root.connected ? "Административный доступ подтверждён" : "Подключитесь к существующей сети", chevron: false)
                if !root.connected || showServerSettings {
                    TextField("Адрес сервера", text: $root.endpoint).modifier(RootFieldStyle()).disabled(connecting)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        #endif
                    Button {
                        connecting = true
                        Task { defer { connecting = false }; await root.connect(); await root.refresh() }
                    } label: {
                        if connecting { ProgressView().tint(.secondary) }
                        else { Label("Подключиться", systemImage: "link") }
                    }.buttonStyle(RootActionStyle()).disabled(blocked || root.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("Настройки подключения") { showServerSettings = true }.buttonStyle(RootActionStyle(kind: .secondary))
                }
            }
            RootPanel("Доступ") {
                Button { showRootDevices = true } label: { RootMenuRow(icon: "laptopcomputer.and.iphone", title: "Устройства", subtitle: "Управление авторизацией") }.buttonStyle(.plain).disabled(blocked)
                Divider()
                Button { showRootSessions = true } label: { RootMenuRow(icon: "clock.badge.checkmark", title: "Активные сеансы", subtitle: "Последняя связь и завершение входа") }.buttonStyle(.plain).disabled(blocked)
                Divider()
                Button { navigate(.treasury) } label: { RootMenuRow(icon: "lock.shield", title: "Финансовая безопасность", subtitle: "Отдельные права на переводы") }.buttonStyle(.plain)
                Divider()
                Button { Task { await root.revealWalletAccess(); if root.access != nil { showAccess = true } } } label: { RootMenuRow(icon: "wallet.bifold", title: "Spyder Wallet", subtitle: "Доступ к тестовой сети") }.buttonStyle(.plain).disabled(!root.connected || blocked || root.status?.manifest == nil)
            }
            #if os(iOS)
            RootEngineeringWorkspaces(showLab: requestAdminAccess == nil)
            #else
            RootPanel("Рабочие среды") {
                Button { navigate(.spiderConnect) } label: { RootMenuRow(icon: "cable.connector", title: "Spider Connect", subtitle: "Независимая инженерная среда") }.buttonStyle(.plain)
            }
            #endif
            RootPanel("Система") {
                #if os(iOS)
                NavigationLink { audit.navigationTitle("Журнал") } label: { RootMenuRow(icon: "list.bullet.rectangle", title: "Журнал операций", subtitle: "История действий") }.buttonStyle(.plain)
                #else
                Button { navigate(.audit) } label: { RootMenuRow(icon: "list.bullet.rectangle", title: "Журнал операций", subtitle: "История действий") }.buttonStyle(.plain)
                #endif
                Divider()
                Button { showDiagnostics = true } label: { RootMenuRow(icon: "stethoscope", title: "Диагностика и версия", subtitle: "Технические сведения") }.buttonStyle(.plain)
                Divider()
                Button { root.lock() } label: { RootMenuRow(icon: "lock", title: "Заблокировать приложение", subtitle: "Завершить локальный доступ") }.buttonStyle(.plain)
            }
        }
    }
    private var diagnosticsSheet: some View {
        NavigationStack {
            RootPage {
                RootPageHeading(title: "Диагностика", subtitle: "Сведения для технической поддержки")
                RootPanel("Приложение") {
                    LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Сборка", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
                    if let commit = Bundle.main.object(forInfoDictionaryKey: "SpyderGitCommit") as? String { RootTechnicalText(label: "Git commit", value: commit) }
                }
                RootPanel("Идентичность") {
                    RootTechnicalText(label: "Ключ администратора", value: root.publicKey)
                    ShareLink(item: root.publicKey) { Label("Передать публичный ключ", systemImage: "square.and.arrow.up") }
                    LabeledContent("Административный доступ", value: root.rootAuthority.title)
                    RootTechnicalText(label: "Адрес казначейства", value: root.treasuryAddress)
                    LabeledContent("Финансовый доступ", value: root.treasuryAuthority.title)
                }
                if let error = lastTechnicalError {
                    RootPanel("Последняя ошибка") { RootTechnicalText(label: "Ответ", value: error) }
                }
                RootPanel("Сеть") {
                    RootTechnicalText(label: "Сервер", value: root.endpoint)
                    if !root.connected, let notice = root.notice { RootTechnicalText(label: "Последний ответ", value: notice) }
                    if let manifest = root.status?.manifest {
                        RootTechnicalText(label: "Genesis hash", value: manifest.genesis_hash)
                        RootTechnicalText(label: "Chain ID", value: manifest.chain_id)
                    }
                    if let snapshot = root.status {
                        RootTechnicalText(label: "Server ID", value: snapshot.server_id)
                        if let error = snapshot.lifecycle_error { RootTechnicalText(label: "Ошибка управления сетью", value: error) }
                    }
                    if let hash = root.status?.consensus?.block_hash { RootTechnicalText(label: "Хэш блока", value: hash) }
                    LabeledContent("Связь", value: root.connected ? "Подключено" : "Нет свежих данных")
                }
                if root.connected, let snapshot = root.status {
                    RootPanel("Валидаторы и RPC") {
                        ForEach(snapshot.validators) { validator in
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Валидатор \(validator.id + 1)").font(.subheadline.weight(.semibold))
                                if let node = snapshot.consensus?.nodes.first(where: { $0.id == validator.id }) {
                                    if let rpc = node.status_rpc { LabeledContent("Status", value: rpc.label) }
                                    if let rpc = node.block_rpc { LabeledContent("Block", value: rpc.label) }
                                }
                                if let exit = validator.exit_code { LabeledContent("Код завершения", value: String(exit)) }
                                if let keys = snapshot.manifest?.validator_keys, keys.indices.contains(validator.id) { RootTechnicalText(label: "Ключ валидатора", value: keys[validator.id]) }
                            }
                            if validator.id != snapshot.validators.last?.id { Divider() }
                        }
                    }
                    if let resources = snapshot.resources, !resources.isEmpty {
                        RootPanel("Ресурсы") {
                            ForEach(resources) { sample in
                                LabeledContent(sample.name, value: String(format: "%.1f%% CPU · %@", sample.cpu_pct, ByteCountFormatter.string(fromByteCount: Int64(clamping: sample.rss_bytes), countStyle: .memory)))
                            }
                            LabeledContent("Свободно на диске", value: ByteCountFormatter.string(fromByteCount: Int64(clamping: snapshot.free_bytes), countStyle: .file))
                        }
                    }
                    if let notifications = snapshot.notifications {
                        RootPanel("Уведомления") {
                            LabeledContent("APNs", value: notifications.configured ? "Настроено" : "Не настроено")
                            LabeledContent("Подписки", value: notifications.subscriptions.map { String($0) } ?? "—")
                            LabeledContent("Очередь", value: notifications.queued.map { String($0) } ?? "—")
                            LabeledContent("Принято APNs", value: String(notifications.accepted_this_run))
                            if let error = notifications.last_error { RootTechnicalText(label: "Последняя ошибка", value: error) }
                        }
                    }
                }
                #if os(macOS)
                RootPanel("Локальная служба") {
                    Text("Служба Root устанавливается на Mac из репозитория. Локальный адрес: http://127.0.0.1:29100. Для iPhone используется доверенный HTTPS-адрес.").font(.footnote).foregroundStyle(.secondary)
                }
                #endif
            }.navigationTitle("Диагностика")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Готово") { showDiagnostics = false } } }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 600, minHeight: 500)
        #endif
    }
    private var accessSheet: some View {
        NavigationStack {
            RootPage {
                if let access = root.access {
                    RootPanel("Сведения о сети") { RootTechnicalText(label: "Genesis hash", value: access.genesis_hash) }
                    RootPanel("Токен шлюза Devnet") { Text(access.token).textSelection(.enabled).privacySensitive() }
                    RootPanel { Text("Адрес шлюза — твой отдельный HTTPS hostname, направленный на порт 29080. Не передавай этот токен посторонним.") }
                }
            }
                .navigationTitle("Доступ Wallet")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Закрыть") { showAccess = false } } }
        }.frame(minWidth: 300, minHeight: 350)
    }
    private func formatSPD(_ units: UInt64) -> String {
        NSDecimalNumber(decimal: Decimal(units) / Decimal(1_000_000_000)).stringValue
    }
}
