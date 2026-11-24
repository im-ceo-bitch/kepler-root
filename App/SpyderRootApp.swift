import SwiftUI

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
            .tint(.primary)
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
    static let radius: CGFloat = 20
    static let spacing: CGFloat = 16
    static let canvas = Color.primary.opacity(0.035)
    static let line = Color.primary.opacity(0.09)
}

private struct RootActionStyle: ButtonStyle {
    enum Kind: Equatable { case primary, secondary, destructive }
    var kind: Kind = .primary
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .padding(.horizontal, 12)
            .foregroundStyle(kind == .primary ? (scheme == .dark ? Color.black : Color.white) : kind == .destructive ? Color.red : Color.primary)
            .background(kind == .primary ? Color.primary : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(kind == .primary ? Color.clear : RootDesign.line, lineWidth: 1) }
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .contentShape(RoundedRectangle(cornerRadius: 16))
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
        .padding(18)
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
                .padding(16).frame(maxWidth: 840).frame(maxWidth: .infinity)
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
            .padding(14).frame(minHeight: 52)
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
                }
            } else if !generated.isEmpty {
                RootPanel("Резервная копия ключа") {
                    Label("Не передавай эту фразу никому", systemImage: "exclamationmark.shield")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    Text(generated).font(.system(.body, design: .monospaced))
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RootDesign.canvas, in: RoundedRectangle(cornerRadius: 14)).privacySensitive()
                    Text("Сохрани фразу офлайн. Она восстанавливает доступ к управлению и казначейству. Сервер её не получает.")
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
        .onChange(of: phase) { _, next in
            if next == .background { phrase = ""; phraseFocused = false }
        }
    }
}

enum RootSection: String, CaseIterable, Identifiable, Hashable {
    case overview = "Обзор", network = "Сеть", treasury = "Казначейство", validators = "Валидаторы", audit = "Журнал", connection = "Подключение"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .network: "network"
        case .treasury: "creditcard"
        case .validators: "server.rack"
        case .audit: "list.bullet.rectangle"
        case .connection: "link"
        }
    }
}

private struct RootConsole: View {
    @EnvironmentObject private var root: RootStore
    @State private var selection: RootSection? = .overview
    @State private var mobileSection: RootSection = .overview
    @State private var supply = "1000000"
    @State private var recipient = ""
    @State private var amount = ""
    @State private var confirmCreate = false
    @State private var confirmStop = false
    @State private var confirmRestart = false
    @State private var confirmSend = false
    @State private var showAccess = false
    @State private var connecting = false
    var body: some View {
        Group {
            #if os(iOS)
            TabView(selection: $mobileSection) {
                ForEach([RootSection.overview, .network, .treasury, .validators, .connection]) { item in
                    NavigationStack {
                        detail(item)
                    }
                    .tabItem { Label(item == .connection ? "Ещё" : item == .treasury ? "SPD" : item == .validators ? "Ноды" : item.rawValue, systemImage: item == .connection ? "ellipsis.circle" : item.icon) }
                    .tag(item)
                }
            }
            #else
            NavigationSplitView {
                List(RootSection.allCases, selection: $selection) { item in
                    NavigationLink(value: item) { Label(item.rawValue, systemImage: item.icon).padding(.vertical, 6) }
                }.navigationTitle("Spyder Root").navigationSplitViewColumnWidth(min: 180, ideal: 220)
            } detail: { detail(selection ?? .overview) }
            #endif
        }
        .task {
            while !Task.isCancelled {
                await root.refresh()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
            }
        }
        .confirmationDialog("Создать новую тестовую сеть?", isPresented: $confirmCreate, titleVisibility: .visible) {
            Button("Создать Devnet") { Task { await root.command("/admin/network/create", payload: ["treasury":root.treasuryAddress,"supply_spd":supply]) } }
        } message: { Text("Будет создано \(supply) тестовых SPD на твой адрес казначейства. Начальное распределение этой сети впоследствии не изменяется.") }
        .confirmationDialog("Остановить все четыре валидатора?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Остановить сеть", role: .destructive) { Task { await root.command("/admin/network/stop") } }
        } message: { Text("Кошелёк перестанет получать свежие данные до следующего запуска сети.") }
        .confirmationDialog("Перезапустить локальную сеть?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Перезапустить", role: .destructive) { Task { await root.command("/admin/network/restart") } }
        } message: { Text("Genesis, ключи и журналы сохраняются. Сеть временно недоступна.") }
        .confirmationDialog("Подписать перевод тестовых SPD?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button("Подписать и отправить") { Task { await root.sendSPD(to: recipient, amount: amount) } }
        } message: { Text("\(amount) SPD → \(recipient)") }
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
                Button { Task { await root.refresh() } } label: { Image(systemName: "arrow.clockwise") }.help("Обновить").accessibilityLabel("Обновить")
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
    private var networkReady: Bool { root.connected && root.status?.consensus?.agreed == true }
    private var statusTitle: String {
        if !root.connected { return "Нет подключения" }
        if root.status?.configured != true { return "Сеть не создана" }
        if networkReady { return "Валидаторы согласованы" }
        return "Ожидание подтверждения"
    }
    private var overview: some View {
        RootPage {
            RootPanel {
                HStack {
                    Label("PRIVATE DEVNET", systemImage: "shield.lefthalf.filled").font(.caption.weight(.semibold))
                    Spacer()
                    Circle().fill(networkReady ? Color.green : Color.orange).frame(width: 9, height: 9).accessibilityHidden(true)
                }.foregroundStyle(.secondary)
                Text(statusTitle).font(.system(.title2, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(root.connected ? (root.status?.consensus?.label ?? "Локальная сеть · четыре валидатора на Mac") : (root.status == nil ? "Подключи службу Root на своём Mac." : "Показаны последние полученные данные."))
                    .font(.subheadline).foregroundStyle(.secondary)
                if !root.connected {
                    Button("Настроить подключение") { openConnection() }.buttonStyle(RootActionStyle())
                }
                if let date = root.lastRefresh, root.status != nil {
                    Text("Обновлено: " + date.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                metric("Общий блок", root.status?.consensus?.common_height.map { String($0) } ?? "—", "cube")
                metric("Процессы", root.status.map { "\($0.validators.filter(\.running).count) / 4" } ?? "—", "server.rack")
                metric("RPC-шлюз", root.status.map { $0.gateway_running ? "Запущен" : "Остановлен" } ?? "—", "network")
                metric("Свободно", root.status.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0.free_bytes), countStyle: .file) } ?? "—", "internaldrive")
            }
            RootPanel("Валидаторы") {
                ForEach(0..<4) { id in
                    let validator = root.status?.validators.first(where: { $0.id == id })
                    let node = root.status?.consensus?.nodes.first(where: { $0.id == id })
                    HStack {
                        Image(systemName: "server.rack").foregroundStyle(.secondary)
                        Text("Node \(id + 1)").font(.subheadline.weight(.medium))
                        Spacer()
                        Text(root.connected ? (node?.state == "responding" ? "RPC отвечает" : validator?.running == true ? "Процесс запущен" : "Не подтверждён") : "Нет свежих данных")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                    if id != 3 { Divider() }
                }
            }
            if let notice = root.notice { RootPanel("События") { Text(notice).font(.subheadline).foregroundStyle(.secondary) } }
            Text("Локальная сверка четырёх RPC не доказывает безопасность публичной сети.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }
    private func metric(_ label: String, _ value: String, _ icon: String) -> some View {
        RootPanel {
            Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
    private var network: some View {
        RootPage {
            if let manifest = root.status?.manifest {
                RootPanel("Spider Devnet") {
                    LabeledContent("Chain ID", value: manifest.chain_id)
                    LabeledContent("Начальная эмиссия", value: manifest.supply_spd + " SPD")
                    Text("Genesis hash").font(.caption).foregroundStyle(.secondary)
                    Text(manifest.genesis_hash).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                RootPanel("Управление") {
                    Button("Запустить / восстановить процессы") { Task { await root.command("/admin/network/start") } }.buttonStyle(RootActionStyle())
                    Button("Перезапустить сеть") { confirmRestart = true }.buttonStyle(RootActionStyle(kind: .secondary))
                    Button("Остановить сеть", role: .destructive) { confirmStop = true }.buttonStyle(RootActionStyle(kind: .destructive))
                }.disabled(!root.connected || root.busy)
                RootPanel { Text("Дополнительная эмиссия и изменение состава валидаторов текущим протоколом не поддерживаются.").foregroundStyle(.secondary) }
            } else {
                RootPanel("Создать Devnet") {
                    Text("Начальное количество SPD").font(.caption).foregroundStyle(.secondary)
                    TextField("1000000", text: $supply).modifier(RootFieldStyle())
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    Text("Казначейство").font(.caption).foregroundStyle(.secondary)
                    Text(root.treasuryAddress).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Button("Создать сеть") { confirmCreate = true }.buttonStyle(RootActionStyle()).disabled(!root.connected || root.busy || supply.isEmpty)
                }
                RootPanel { Text("Создание доступно после установки службы Spyder Node и привязки публичного ключа владельца на Mac.").foregroundStyle(.secondary) }
            }
        }
    }
    private var treasury: some View {
        RootPage {
            RootPanel("Казначейство сети") {
                Text(root.account.map { formatSPD($0.balances["SPD",default:0]) + " SPD" } ?? "— SPD")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                Text(root.status?.manifest?.treasury ?? root.treasuryAddress)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(root.connected ? "Тестовый актив. Рыночная цена отсутствует." : "Нет свежего подтверждения баланса. Тестовый актив.").font(.footnote).foregroundStyle(.secondary)
            }
            if let pending = root.status?.pending {
                RootPanel("Ожидает финализации") {
                    Text(pending.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Text("Следующая отправка станет доступна после подтверждения или безопасного истечения срока.").foregroundStyle(.secondary)
                    Button("Повторить доставку той же транзакции") { Task { await root.command("/admin/treasury/retry") } }.buttonStyle(RootActionStyle(kind: .secondary))
                        .disabled(!root.connected || root.busy || root.status?.consensus?.agreed != true)
                }
            } else {
                RootPanel("Перевод тестовых SPD") {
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
                    Button("Проверить и подписать") { confirmSend = true }.buttonStyle(RootActionStyle())
                        .disabled(!root.connected || root.status?.chain == nil || root.status?.consensus?.agreed != true || root.busy || recipient.isEmpty || amount.isEmpty)
                }
            }
        }
    }
    private var validators: some View {
        RootPage {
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
            if root.audit.isEmpty { ContentUnavailableView("Нет операций", systemImage: "list.bullet.rectangle", description: Text("Здесь появятся административные действия и подтверждения переводов.")) }
            ForEach(root.audit) { entry in
                RootPanel {
                    Text(entry.action).font(.system(.callout, design: .monospaced))
                    Text(entry.result).font(.caption.weight(.semibold))
                    Text(Date(timeIntervalSince1970: TimeInterval(entry.at)), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 5)
            }
        }
    }
    private var connection: some View {
        RootPage {
            #if os(iOS)
            RootPanel {
                NavigationLink { audit.navigationTitle("Журнал") } label: {
                    HStack { Label("Журнал операций", systemImage: "list.bullet.rectangle"); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                }.buttonStyle(.plain)
            }
            #endif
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
                }.buttonStyle(RootActionStyle()).disabled(connecting || root.busy || root.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Label(root.connected ? "Сервер подключён" : "Нет активного подключения", systemImage: root.connected ? "checkmark.circle.fill" : "wifi.exclamationmark")
                    .font(.subheadline).foregroundStyle(root.connected ? Color.green : Color.secondary)
            }
            RootPanel("Публичный ключ владельца") {
                Text(root.publicKey).font(.system(.caption, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ShareLink(item: root.publicKey) { Label("Передать публичный ключ на Mac", systemImage: "square.and.arrow.up") }
                Text("Этот публичный ключ укажи при установке службы. Сид-фразу вводи только в приложение.").font(.footnote).foregroundStyle(.secondary)
            }
            RootPanel("Подключение Spyder Wallet") {
                Button("Показать настройки доступа Devnet") {
                    Task { await root.revealWalletAccess(); if root.access != nil { showAccess = true } }
                }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(!root.connected || root.status?.manifest == nil)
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
