import SwiftUI
import CoreImage.CIFilterBuiltins
import Vision
import UniformTypeIdentifiers
#if os(iOS)
import VisionKit
import AVFoundation
#endif

@main struct SpyderRootApp: App {
    @StateObject private var root = RootStore()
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

struct RootScene: View {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var root: RootStore
    var body: some View {
        Group { if root.unlocked { RootConsole() } else { RootWelcome() } }
            .tint(RootDesign.accent)
            .overlay {
                if phase != .active {
                    Rectangle().fill(.background).ignoresSafeArea()
                        .overlay { Label("Spyder Root", systemImage: "lock.fill").font(.title2) }
                }
            }
            .alert("Spyder Root", isPresented: Binding(get: { root.error != nil }, set: { if !$0 { root.error = nil } })) {
                Button("Понятно", role: .cancel) { root.error = nil }
            } message: { Text(root.error ?? "") }
    }
}

// Shared visual system for iPhone, iPad and macOS. Semantic colors follow appearance.
private enum RootDesign {
    static let accent = Color(red: 215.0 / 255, green: 25.0 / 255, blue: 32.0 / 255)
    static let radius: CGFloat = 20
    static let spacing: CGFloat = 16
    static let canvas = Color.primary.opacity(0.025)
    static let line = Color.primary.opacity(0.09)
}

private struct RootActionStyle: ButtonStyle {
    enum Kind: Equatable { case primary, secondary, destructive }
    var kind: Kind = .primary
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            #if os(macOS)
            .frame(minHeight: 36)
            #else
            .frame(maxWidth: .infinity, minHeight: 46)
            #endif
            .padding(.horizontal, 12)
            .foregroundStyle(kind == .primary ? Color.white : kind == .destructive ? Color.red : Color.primary)
            .background(kind == .primary ? RootDesign.accent : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(kind == .primary ? Color.clear : RootDesign.line, lineWidth: 1) }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

private extension View {
    @ViewBuilder func rootPrimaryAction() -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large)
        } else { buttonStyle(RootActionStyle()) }
    }
}

private struct RootPowerButtonStyle: ButtonStyle {
    var primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .foregroundStyle(primary ? (scheme == .dark ? Color.black : Color.white) : Color.primary)
            .background(primary ? Color.primary : Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 13))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
    }
}

private struct RootPanel<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: RootDesign.radius))
        .overlay { RoundedRectangle(cornerRadius: RootDesign.radius).strokeBorder(RootDesign.line, lineWidth: 1) }
    }
}

private struct RootPage<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RootDesign.spacing) { content }
                .padding(20).frame(maxWidth: 1040, alignment: .leading).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(RootDesign.canvas)
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }
}

private struct RootFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain)
            .padding(10).frame(minHeight: 36)
            .background(RootDesign.canvas, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(RootDesign.line, lineWidth: 1) }
    }
}

private struct RootWelcome: View {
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
                Image(systemName: "network")
                    .font(.system(size: 35, weight: .medium))
                    .frame(width: 72, height: 72)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 22))
                    .accessibilityHidden(true)
                Text("Spyder Root").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Центр управления Spider Chain")
                    .font(.subheadline).foregroundStyle(.secondary)
                Label("Private Devnet", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RootDesign.canvas, in: Capsule())
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
            if root.hasIdentity {
                RootPanel("Защищённый доступ") {
                    Text("Подтверди доступ к сохранённому ключу на этом устройстве.").font(.subheadline).foregroundStyle(.secondary)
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
                    Text("Сохрани фразу офлайн. Она восстанавливает административный доступ (Root Authority). Ключ казначейства хранится отдельно. Сервер фразу не получает.")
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
                    Text("Используй исходную сид-фразу своей сети.").font(.subheadline).foregroundStyle(.secondary)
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
                    Text("Новый ключ получает права только после привязки на Mac. Для существующей сети используй прежнюю фразу.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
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
    case overview = "Обзор", network = "Сеть", treasury = "SPD", validators = "Ноды", audit = "Журнал", connection = "Ещё"
    static let primary: [Self] = [.overview, .network, .treasury, .validators, .connection]
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .network: "network"
        case .treasury: "wallet.bifold"
        case .validators: "server.rack"
        case .audit: "list.bullet.rectangle"
        case .connection: "ellipsis.circle"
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
                RootPanel {
                    if root.devices?.owner == root.publicKey {
                        Button { showPairOwner = true } label: { Label("Подключить устройство", systemImage: "qrcode") }
                            .buttonStyle(RootActionStyle()).disabled(root.busy)
                    } else if !root.connected {
                        Button { showPairJoin = true } label: { Label("Подключить по QR", systemImage: "qrcode.viewfinder") }
                            .buttonStyle(RootActionStyle()).disabled(root.busy)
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
                                Text(device.public_key).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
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

private struct RootConsole: View {
    @EnvironmentObject private var root: RootStore
    @State private var selection: RootSection? = .overview
    @State private var mobileSection: RootSection = .overview
    @State private var recipient = ""
    @State private var amount = ""
    @State private var showTreasuryImport = false
    @State private var showRootDevices = false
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
    @State private var showDetails = false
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
                    ForEach(RootSection.primary) { item in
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
        .confirmationDialog("Удалить ключ казначейства с устройства?", isPresented: $confirmRemoveTreasury, titleVisibility: .visible) {
            Button("Удалить с устройства", role: .destructive) { root.removeTreasury() }
        } message: { Text("Финансовые операции станут недоступны. Без резервной копии фразы восстановить ключ будет невозможно.") }
        .sheet(isPresented: $showRootDevices) { RootDevicesSheet().environmentObject(root) }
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
    }
    private func detail(_ item: RootSection) -> some View {
        VStack(spacing: 0) {
            if !root.connected && item != .overview && item != .connection {
                Button { openConnection() } label: {
                    Label(root.status == nil ? "Подключить сервер Root" : "Нет связи · данные не актуальны", systemImage: "wifi.exclamationmark")
                        .font(.footnote.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(Color.orange.opacity(0.10))
                }.buttonStyle(.plain)
            }
            page(item)
        }
        .navigationTitle(item.rawValue)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await root.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(blocked).help("Обновить").accessibilityLabel("Обновить")
                Button { root.lock() } label: { Image(systemName: "lock.fill") }.help("Заблокировать").accessibilityLabel("Заблокировать")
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
        case .disconnected: return "Подключи сервер или обнови данные."
        case .unconfigured: return "На сервере нет доверенной Devnet. Создание новой сети из приложения отключено."
        case .stopped: return "Genesis и казначейство сохранены. Запусти процессы, чтобы продолжить."
        case .stopping: return "Шлюз закрывается для новых операций. Валидаторы завершат текущую работу и сохранят журналы."
        case .degraded: return "Не все локальные процессы работают. Проверь валидаторы и RPC."
        case .waiting: return "Ответ RPC не равен согласованию блоков. Выдача SPD заблокирована до сверки."
        case .mismatch: return "Не отправляй SPD. Проверь genesis и состояние валидаторов."
        case .ready: return "Четыре локальных RPC согласованы. Это частная тестовая сеть."
        }
    }
    private var overview: some View {
        RootPage {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spyder Root").font(.largeTitle.weight(.semibold))
                    Text("Управление частной сетью").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Label("DEVNET", systemImage: "shield").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            networkPowerPanel
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                metric("Согласованный блок", networkReady ? root.status?.consensus?.common_height.map { String($0) } ?? "—" : "—", "cube")
                metric("Процессы", root.connected ? root.status.map { "\($0.validators.filter(\.running).count) / 4" } ?? "—" : "—", "server.rack")
                metric("RPC-шлюз", root.connected ? root.status.map { $0.gateway_running ? "Запущен" : "Остановлен" } ?? "—" : "—", "network")
                metric("Диск", root.connected ? root.status.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0.free_bytes), countStyle: .file) } ?? "—" : "—", "internaldrive")
            }
            authorityPanel
            if let notifications = root.status?.notifications {
                RootPanel("Уведомления") {
                    LabeledContent("APNs", value: notifications.configured ? "Конфигурация обнаружена" : "Не настроен")
                    LabeledContent("Подписки", value: notifications.subscriptions.map { String($0) } ?? "—")
                    LabeledContent("Очередь", value: notifications.queued.map { String($0) } ?? "—")
                    LabeledContent("Принято APNs", value: String(notifications.accepted_this_run))
                    if let error = notifications.last_error {
                        Text(error).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            if let resources = root.status?.resources, !resources.isEmpty {
                RootPanel("Ресурсы узлов") {
                    ForEach(resources) { sample in
                        LabeledContent(sample.name, value: String(format: "%.1f%% CPU · %@", sample.cpu_pct, ByteCountFormatter.string(fromByteCount: Int64(clamping: sample.rss_bytes), countStyle: .memory)))
                    }
                    Text("Последнее измерение сервиса").font(.caption).foregroundStyle(.secondary)
                }
            }
            RootPanel("Тестовые SPD") {
                Text(root.account.map { formatSPD($0.balances["SPD", default: 0]) + " SPD" } ?? "— SPD").font(.title.weight(.semibold)).monospacedDigit()
                Text("Доступно в казначействе").font(.caption).foregroundStyle(.secondary)
                LabeledContent("Начальная эмиссия", value: root.status?.manifest.map { $0.supply_spd + " SPD" } ?? "—")
                if let pending = root.status?.pending {
                    Label("Перевод ожидает подтверждения", systemImage: "clock").font(.subheadline)
                    Text(String(pending.id.prefix(16)) + "…").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Button("Открыть казначейство") { navigate(.treasury) }.buttonStyle(.borderless)
            }
            if let notice = root.notice { RootPanel("Последнее действие") { Text(notice).font(.subheadline) } }
        }
    }
    // Same controls on Overview and Network; UI derives from signed server status,
    // never from an optimistic local switch or a mere process count.
    private var lifecycleSupported: Bool { root.status?.lifecycle_version == 1 }
    private var liveCount: Int { root.status?.validators.filter(\.running).count ?? 0 }
    private var anyRunning: Bool { liveCount > 0 || root.status?.gateway_running == true || root.status?.desired_running == true }
    private var powerBlocked: Bool { blocked || !root.connected || !lifecycleSupported || health == .stopping }
    private var powerColor: Color { health == .ready ? Color(red: 0.133, green: 0.773, blue: 0.369) : healthColor }
    private var powerLabel: String {
        switch health {
        case .ready: return "Online"
        case .stopped: return "Offline"
        case .stopping: return "Stopping"
        case .waiting: return "Recovering"
        case .disconnected: return "Unknown"
        case .unconfigured: return "Not configured"
        default: return "Attention"
        }
    }
    private var networkPowerPanel: some View {
        RootPanel {
            HStack {
                Label("Private Devnet", systemImage: "network").font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(powerColor).frame(width: 7, height: 7)
                    Text(powerLabel).font(.caption.weight(.semibold))
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .foregroundStyle(powerColor).background(powerColor.opacity(0.10), in: Capsule())
            }
            VStack(spacing: 14) {
                ZStack {
                    Circle().fill(powerColor.opacity(0.08)).frame(width: 112, height: 112)
                    Circle().fill(powerColor.opacity(0.12)).frame(width: 89, height: 89)
                    Image(systemName: "power").font(.system(size: 43, weight: .medium)).foregroundStyle(powerColor)
                    if health == .stopping || health == .waiting || root.busy {
                        ProgressView().controlSize(.small).offset(x: 42, y: 42)
                    }
                }.accessibilityHidden(true)
                Text(health == .ready ? "Сеть запущена" : health.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                Text(health == .stopped ? "Режим экономии ресурсов" : healthExplanation)
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if health == .stopping {
                    if let elapsed = root.status?.stop_seconds {
                        Text("Ожидание: \(elapsed) сек. Принудительного завершения нет.").font(.caption).foregroundStyle(.secondary)
                    }
                    if root.status?.restart_pending == true { Text("Затем сеть запустится снова").font(.caption) }
                } else if health == .disconnected {
                    Button("Подключение") { navigate(.connection) }.buttonStyle(RootActionStyle(kind: .secondary))
                } else if health == .unconfigured {
                    Button("Настроить Devnet") { navigate(.network) }.buttonStyle(RootActionStyle())
                } else {
                    Button {
                        if anyRunning { confirmStop = true }
                        else { Task { await root.command("/admin/network/start") } }
                    } label: {
                        Label(anyRunning ? "Остановить сеть" : "Запустить сеть", systemImage: anyRunning ? "stop.fill" : "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(RootPowerButtonStyle(primary: !anyRunning)).disabled(powerBlocked)
                    if anyRunning {
                        HStack {
                            Button("Перезапустить") { confirmRestart = true }.disabled(powerBlocked)
                            Spacer()
                            if health == .ready { Button("Выдать SPD") { navigate(.treasury) } }
                            else { Button("Проверить валидаторы") { navigate(.validators) } }
                        }.buttonStyle(.borderless)
                    }
                }
            }.frame(maxWidth: .infinity).padding(20)
                .background(RootDesign.canvas, in: RoundedRectangle(cornerRadius: 22))
            HStack(spacing: 12) {
                powerMetric("Валидаторы", root.connected ? "\(liveCount) / 4" : "—", "server.rack")
                powerMetric("Финализация", health == .ready ? "Активна" : health == .stopped || health == .stopping ? "Приостановлена" : "Не подтверждена", "checkmark.shield")
            }
            ForEach(0..<4) { index in
                let node = root.status?.validators.first { $0.id == index }
                let rpc = root.status?.consensus?.nodes.first { $0.id == index }
                HStack(spacing: 10) {
                    Image(systemName: "server.rack").foregroundStyle(.secondary)
                    Text("Валидатор \(index + 1)")
                    Spacer()
                    let running = root.connected && node?.running == true
                    Circle().fill(running ? (rpc?.state == "responding" ? Color.green : Color.orange) : Color.secondary).frame(width: 7, height: 7)
                    Text(!root.connected || node == nil ? "—" : running ? (rpc?.state == "responding" ? "RPC доступен" : "Процесс активен") : "Остановлен")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if index < 3 { Divider() }
            }
            Divider()
            Toggle(isOn: Binding(get: { root.status?.auto_start == true }, set: { value in
                Task { await root.command("/admin/network/autostart", payload: ["enabled": value]) }
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Автозапуск сети").font(.subheadline.weight(.semibold))
                    Text("При входе в macOS · Stop выключает автозапуск").font(.caption).foregroundStyle(.secondary)
                }
            }.toggleStyle(.switch).disabled(powerBlocked || root.status?.configured != true)
            if root.connected && !lifecycleSupported {
                Label("Обнови службу Root на Mac для безопасного запуска и остановки.", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let error = root.status?.lifecycle_error, root.connected {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
            if let date = root.lastRefresh {
                Text("Последний ответ: " + date.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func powerMetric(_ label: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.headline, design: .rounded)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(RootDesign.canvas, in: RoundedRectangle(cornerRadius: 14))
    }
    private func metric(_ label: String, _ value: String, _ icon: String) -> some View {
        RootPanel {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
    private var network: some View {
        RootPage {
            if let manifest = root.status?.manifest {
                RootPanel("Spider Devnet") {
                    LabeledContent("Chain ID", value: manifest.chain_id)
                    LabeledContent("Начальная эмиссия", value: manifest.supply_spd + " SPD")
                    DisclosureGroup("Технические параметры", isExpanded: $showDetails) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Genesis hash").font(.caption).foregroundStyle(.secondary)
                            Text(manifest.genesis_hash).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.padding(.top, 8)
                    }
                }
                networkPowerPanel
                RootPanel { Text("Дополнительная эмиссия и изменение состава валидаторов текущим протоколом не поддерживаются.").foregroundStyle(.secondary) }
            } else {
                ContentUnavailableView("Состояние сети неизвестно", systemImage: "network.slash", description: Text("Подключи Root, чтобы проверить существующую сеть. Новая сеть не будет создана без проверки."))
            }
        }
    }
    private var authorityPanel: some View {
        RootPanel("Полномочия") {
            VStack(alignment: .leading, spacing: 6) {
                Label("Root Authority · администрирование", systemImage: "person.badge.key").font(.subheadline.weight(.semibold))
                LabeledContent("Ключ администратора", value: root.publicKey.isEmpty ? "—" : String(root.publicKey.prefix(4)) + "…" + String(root.publicKey.suffix(4)))
                Button("Устройства Root") { showRootDevices = true }.disabled(blocked)
                Label(root.rootAuthority.title, systemImage: root.rootAuthority == .verified ? "checkmark.seal.fill" : "questionmark.circle")
                    .font(.caption).foregroundStyle(root.rootAuthority == .verified ? Color.green : Color.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Label("Treasury Authority · финансы", systemImage: "banknote").font(.subheadline.weight(.semibold))
                Text(root.treasuryAddress.isEmpty ? "—" : root.treasuryAddress).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Label(root.treasuryAuthority.title, systemImage: treasuryIcon).font(.caption).foregroundStyle(treasuryColor)
                if case .mismatch(let reason) = root.treasuryAuthority { Text(reason).font(.caption).foregroundStyle(.red) }
                switch root.treasuryAuthority {
                case .notConnected, .mismatch:
                    Button("Подключить ключ казначейства") { showTreasuryImport = true }
                        .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked || root.trusted == nil || TreasuryVault.exists)
                case .connected:
                    Button("Проверить на сервере") { Task { await root.verifyTreasury() } }
                        .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked || !root.connected)
                case .verified:
                    EmptyView()
                }
                #if os(macOS)
                if root.canCopyLegacyTreasury {
                    Button("Проверить и скопировать исходный ключ Mac") { confirmCopyLegacyTreasury = true }
                        .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked)
                        .confirmationDialog("Проверить и скопировать ключ казны?", isPresented: $confirmCopyLegacyTreasury, titleVisibility: .visible) {
                            Button("Подтвердить копирование") { root.copyLegacyTreasury() }
                            Button("Отмена", role: .cancel) { }
                        } message: {
                            Text("macOS запросит подтверждение. Копия создаётся только при совпадении ключа Mac и доверенного адреса казны. Исходная запись останется без изменений.")
                        }
                }
                #endif
                if TreasuryVault.exists {
                    Button("Удалить ключ казначейства с устройства", role: .destructive) { confirmRemoveTreasury = true }
                        .buttonStyle(.borderless).font(.caption).disabled(blocked)
                }
                Text("Административный ключ не может переводить средства. Перевод подписывается только ключом казначейства, который хранится на этом устройстве и никогда не отправляется на сервер.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private var treasuryIcon: String {
        switch root.treasuryAuthority {
        case .verified: return "checkmark.seal.fill"
        case .connected: return "key"
        case .mismatch: return "xmark.octagon.fill"
        case .notConnected: return "lock.slash"
        }
    }
    private var treasuryColor: Color {
        switch root.treasuryAuthority {
        case .verified: return .green
        case .connected: return .orange
        case .mismatch: return .red
        case .notConnected: return .secondary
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
            .navigationTitle("Treasury Authority")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { treasuryPhrase = ""; showTreasuryImport = false } } }
        }.frame(minWidth: 320, minHeight: 380)
    }
    private var treasury: some View {
        RootPage {
            authorityPanel
            RootPanel("Доступно для выдачи") {
                Text(root.account.map { formatSPD($0.balances["SPD",default:0]) + " SPD" } ?? "— SPD")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                Text(root.status?.manifest?.treasury ?? root.treasuryAddress)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let notice = root.balanceNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                LabeledContent("Начальная эмиссия", value: root.status?.manifest.map { $0.supply_spd + " SPD" } ?? "—")
                Text("Только тестовые монеты. Выдача не увеличивает эмиссию.").font(.footnote).foregroundStyle(.secondary)
            }
            if let pending = root.status?.pending {
                RootPanel("Ожидает финализации") {
                    Text(pending.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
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
                        Label("Финансовые операции заблокированы: Treasury Authority не подтверждена.", systemImage: "lock.fill").font(.footnote).foregroundStyle(.orange)
                    } else if !canDistribute { Text(health == .ready ? (root.balanceNotice ?? "Дождись завершения обновления.") : healthExplanation).font(.footnote).foregroundStyle(.secondary) }
                    Button("Проверить выдачу") {
                        reviewedRecipient = cleanRecipient; reviewedAmount = amount
                        reviewedGenesis = root.status?.manifest?.genesis_hash ?? ""
                        confirmSend = true
                    }.buttonStyle(RootActionStyle()).disabled(!canDistribute || formError != nil || recipient.isEmpty || amount.isEmpty)
                }
            }
        }
    }
    private var validators: some View {
        RootPage {
            RootPanel("Согласование блоков") {
                Label(health.title, systemImage: "checkmark.shield").foregroundStyle(healthColor)
                Text(healthExplanation).font(.subheadline).foregroundStyle(.secondary)
                LabeledContent("Общий блок", value: root.connected ? root.status?.consensus?.common_height.map { String($0) } ?? "—" : "—")
                if root.connected, let hash = root.status?.consensus?.block_hash, networkReady {
                    Text(hash).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            RootPanel("Локальные процессы") {
                if root.status?.validators.isEmpty != false {
                    Text("Нет данных о валидаторах").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(root.status?.validators ?? []) { validator in
                    HStack {
                        Image(systemName: "server.rack")
                        VStack(alignment: .leading) {
                            Text("Валидатор \(validator.id + 1)").font(.headline)
                            if let node = root.status?.consensus?.nodes.first(where: { $0.id == validator.id }) {
                                Text("RPC: \(node.state == "responding" ? "отвечает" : node.state == "mismatch" ? "расхождение" : "недоступен") · блок \(node.height.map { String($0) } ?? "—")").font(.caption).foregroundStyle(.secondary)
                            }
                            if root.connected, let node = root.status?.consensus?.nodes.first(where: { $0.id == validator.id }) {
                                if let rpc = node.status_rpc { Text("Status: \(rpc.label)").font(.caption).foregroundStyle(.secondary) }
                                if let rpc = node.block_rpc { Text("Block: \(rpc.label)").font(.caption).foregroundStyle(.secondary) }
                            }
                            if root.connected, let code = validator.exit_code { Text("Код завершения: \(code)").font(.caption).foregroundStyle(.secondary) }
                            if let keys = root.status?.manifest?.validator_keys, keys.indices.contains(validator.id) {
                                Text(String(keys[validator.id].prefix(16)) + "…").font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Label(!root.connected ? "Не актуально" : validator.running ? "Запущен" : "Остановлен", systemImage: !root.connected ? "clock" : validator.running ? "checkmark.circle" : "pause.circle")
                            .font(.caption)
                    }.padding(.vertical, 5)
                }
            }
            RootPanel { Text("Все четыре процесса работают на одном Mac. Для независимой сети потребуется разнести валидаторы по отдельным серверам.").foregroundStyle(.secondary) }
        }
    }
    private var audit: some View {
        RootPage {
            if root.audit.isEmpty {
                ContentUnavailableView("Нет доступных событий", systemImage: "list.bullet.rectangle", description: Text("Обнови данные, чтобы получить журнал операций."))
            } else {
                RootPanel("Последние операции") {
                    ForEach(root.audit) { entry in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: entry.result == "finalized" ? "checkmark.circle" : "clock")
                                .foregroundStyle(entry.result == "finalized" ? Color.green : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(auditTitle(entry)).font(.subheadline.weight(.medium))
                                Text(entry.action).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                                Text(entry.result).font(.caption).foregroundStyle(.secondary)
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
    private var connection: some View {
        RootPage {
            RootPanel("Управление") {
                Button { showRootDevices = true } label: { Label("Устройства", systemImage: "laptopcomputer.and.iphone") }
                    .buttonStyle(RootActionStyle(kind: .secondary)).disabled(blocked)
                #if os(iOS)
                NavigationLink { audit.navigationTitle("Журнал операций") } label: {
                    Label("Журнал операций", systemImage: "list.bullet.rectangle")
                }
                #else
                Button { navigate(.audit) } label: { Label("Журнал операций", systemImage: "list.bullet.rectangle") }
                    .buttonStyle(RootActionStyle(kind: .secondary))
                #endif
            }
            RootPanel("Сервер управления") {
                TextField("https://root.example.com", text: $root.endpoint).modifier(RootFieldStyle()).disabled(connecting)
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
                Label(root.connected ? "Сервер подключён" : "Нет активного подключения", systemImage: root.connected ? "checkmark.circle.fill" : "wifi.exclamationmark")
                    .font(.subheadline).foregroundStyle(root.connected ? Color.green : Color.secondary)
            }
            RootPanel {
                DisclosureGroup("Расширенная диагностика") {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Ключ устройства", value: root.publicKey.isEmpty ? "—" : root.publicKey)
                        if let commit = Bundle.main.object(forInfoDictionaryKey: "SpyderGitCommit") as? String {
                            LabeledContent("Git commit", value: commit)
                        }
                        if let genesis = root.status?.manifest?.genesis_hash {
                            LabeledContent("Genesis", value: genesis)
                        }
                    }.font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            RootPanel("Подключение Spyder Wallet") {
                Button("Показать настройки доступа Devnet") {
                    Task { await root.revealWalletAccess(); if root.access != nil { showAccess = true } }
                }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(!root.connected || blocked || root.status?.manifest == nil)
                Text("Для Wallet используется отдельный HTTPS-адрес шлюза. Доступ к нему не предоставляет права администратора.").font(.footnote).foregroundStyle(.secondary)
            }
            RootPanel("Первый запуск на Mac") {
                Text("Установи службу скриптом Node/install-mac.sh из репозитория. На Mac можно подключиться к http://127.0.0.1:29100. Для iPhone настрой постоянный Cloudflare Tunnel к этому адресу.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private var accessSheet: some View {
        NavigationStack {
            RootPage {
                if let access = root.access {
                    RootPanel("Genesis hash") { Text(access.genesis_hash).textSelection(.enabled) }
                    RootPanel("Токен шлюза Devnet") { Text(access.token).textSelection(.enabled).privacySensitive() }
                    RootPanel { Text("Адрес шлюза — твой отдельный HTTPS hostname, направленный на порт 29080. Не передавай этот токен посторонним.") }
                }
            }.font(.system(.callout, design: .monospaced))
                .navigationTitle("Доступ Wallet")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Закрыть") { showAccess = false } } }
        }.frame(minWidth: 300, minHeight: 350)
    }
    private func formatSPD(_ units: UInt64) -> String {
        NSDecimalNumber(decimal: Decimal(units) / Decimal(1_000_000_000)).stringValue
    }
}
