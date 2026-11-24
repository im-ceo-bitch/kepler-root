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

private struct RootWelcome: View {
    @EnvironmentObject private var root: RootStore
    @State private var phrase = ""
    @State private var generated = ""
    @State private var backedUp = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                Image(systemName: "network").font(.system(size: 60, weight: .light)).padding(.top, 35)
                Text("Spyder Root").font(.system(size: 42, weight: .bold, design: .rounded))
                Text("Твоя сеть. Твой контроль.").font(.title2).foregroundStyle(.secondary)
                Text("Управление Spider Chain на Mac и iPhone. Доступ подтверждается твоим административным ключом.")
                    .foregroundStyle(.secondary)
                if root.hasIdentity {
                    Button { Task { await root.enter() } } label: {
                        Label(root.busy ? "Открываем…" : "Открыть Root", systemImage: "lock.open.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(root.busy)
                } else if !generated.isEmpty {
                    Text("Сохрани административную фразу").font(.headline)
                    Text(generated).font(.system(.title3, design: .monospaced))
                        .padding(20).background(.quaternary, in: RoundedRectangle(cornerRadius: 20)).privacySensitive()
                    Text("Она восстанавливает доступ к управлению и казначейству. Сохрани её офлайн; сервер её не получает.").font(.callout).foregroundStyle(.secondary)
                    Toggle("Я сохранил фразу", isOn: $backedUp)
                    Button("Сохранить ключ на устройстве") {
                        Task { await root.enter(generated); if root.unlocked { generated = "" } }
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!backedUp || root.busy)
                    Button("Назад") { generated = ""; backedUp = false }
                } else {
                    SecureField("Административная сид-фраза", text: $phrase)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                    Button("Войти по сид-фразе") {
                        Task { await root.enter(phrase); if root.unlocked { phrase = "" } }
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(phrase.isEmpty || root.busy)
                    Divider()
                    Button("Создать новый административный ключ") {
                        do { generated = try RootIdentity.generate() } catch { root.error = error.localizedDescription }
                    }.buttonStyle(.bordered).controlSize(.large)
                    Text("Новый ключ получает права только после привязки на твоём Mac. Существующую сеть открывай её исходной фразой.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Label("PRIVATE DEVNET", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.padding(28).frame(maxWidth: 550, alignment: .leading).frame(maxWidth: .infinity)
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
    @State private var supply = "1000000"
    @State private var recipient = ""
    @State private var amount = ""
    @State private var confirmCreate = false
    @State private var confirmStop = false
    @State private var confirmRestart = false
    @State private var confirmSend = false
    @State private var showAccess = false
    var body: some View {
        NavigationSplitView {
            List(RootSection.allCases, selection: $selection) { item in
                NavigationLink(value: item) { Label(item.rawValue, systemImage: item.icon) }
            }.navigationTitle("Spyder Root")
        } detail: {
            VStack(spacing: 0) {
                if !root.connected {
                    Label(root.lastRefresh == nil ? "Подключи свой сервер в разделе «Подключение»" : "Нет соединения. Показаны последние полученные данные.", systemImage: "wifi.exclamationmark")
                        .font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.quaternary)
                }
                page.navigationTitle((selection ?? .overview).rawValue)
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { Task { await root.refresh() } } label: { Image(systemName: "arrow.clockwise") }.help("Обновить")
                    Button { root.lock() } label: { Image(systemName: "lock.fill") }.help("Заблокировать")
                }
            }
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
    @ViewBuilder private var page: some View {
        switch selection ?? .overview {
        case .overview: overview
        case .network: network
        case .treasury: treasury
        case .validators: validators
        case .audit: audit
        case .connection: connection
        }
    }
    private var overview: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("SPYDER NETWORK").font(.caption.weight(.semibold)).tracking(2)
                    Text(root.connected && root.status?.consensus?.agreed == true ? "Валидаторы согласованы" : "Сеть не подтверждена")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text("Четыре валидатора · один Mac · тестовые SPD").foregroundStyle(.secondary)
                }.padding(.vertical, 16)
            }
            Section("Состояние") {
                LabeledContent("Последний общий блок", value: root.status?.consensus?.common_height.map { String($0) } ?? "—")
                LabeledContent("Сверка 4 нод", value: root.status?.consensus?.label ?? "Обнови службу Root")
                LabeledContent("Процессы валидаторов", value: "\(root.status?.validators.filter(\.running).count ?? 0) / 4")
                LabeledContent("Шлюз", value: root.status?.gateway_running == true ? "Запущен" : "Остановлен")
                LabeledContent("Свободно на сервере", value: root.status.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0.free_bytes), countStyle: .file) } ?? "—")
                if let date = root.lastRefresh { LabeledContent("Обновлено", value: date.formatted(date: .omitted, time: .standard)) }
            }
            if let notice = root.notice { Section { Text(notice).foregroundStyle(.secondary) } }
            Section { Text("Запущенный процесс ещё не означает, что валидатор участвует в консенсусе. Сверка показывает общий блок четырёх локальных RPC, но не доказывает безопасность публичной сети.").font(.footnote).foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }
    private var network: some View {
        Form {
            if let manifest = root.status?.manifest {
                Section("Spider Devnet") {
                    LabeledContent("Chain ID", value: manifest.chain_id)
                    LabeledContent("Начальная эмиссия", value: manifest.supply_spd + " SPD")
                    Text("Genesis hash").font(.caption).foregroundStyle(.secondary)
                    Text(manifest.genesis_hash).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
                Section("Управление") {
                    Button("Запустить / восстановить процессы") { Task { await root.command("/admin/network/start") } }
                    Button("Перезапустить сеть") { confirmRestart = true }
                    Button("Остановить сеть", role: .destructive) { confirmStop = true }
                }.disabled(!root.connected || root.busy)
                Section { Text("Дополнительная эмиссия и изменение состава валидаторов текущим протоколом не поддерживаются.").foregroundStyle(.secondary) }
            } else {
                Section("Создать Devnet") {
                    TextField("Начальное количество SPD", text: $supply)
                    Text("Казначейство").font(.caption).foregroundStyle(.secondary)
                    Text(root.treasuryAddress).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Button("Создать сеть") { confirmCreate = true }.disabled(!root.connected || root.busy || supply.isEmpty)
                }
                Section { Text("Создание доступно после установки службы Spyder Node и привязки публичного ключа владельца на Mac.").foregroundStyle(.secondary) }
            }
        }.formStyle(.grouped)
    }
    private var treasury: some View {
        Form {
            Section("Казначейство сети") {
                Text(root.account.map { formatSPD($0.balances["SPD",default:0]) + " SPD" } ?? "— SPD")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                Text(root.status?.manifest?.treasury ?? root.treasuryAddress)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                Text("Тестовый актив. Рыночная цена отсутствует.").font(.footnote).foregroundStyle(.secondary)
            }
            if let pending = root.status?.pending {
                Section("Ожидает финализации") {
                    Text(pending.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Text("Следующая отправка станет доступна после подтверждения или безопасного истечения срока.").foregroundStyle(.secondary)
                    Button("Повторить доставку той же транзакции") { Task { await root.command("/admin/treasury/retry") } }
                        .disabled(!root.connected || root.busy || root.status?.consensus?.agreed != true)
                }
            } else {
                Section("Перевод тестовых SPD") {
                    TextField("Адрес spider1…", text: $recipient)
                    TextField("Сумма SPD", text: $amount)
                    Button("Проверить и подписать") { confirmSend = true }
                        .disabled(!root.connected || root.status?.chain == nil || root.status?.consensus?.agreed != true || root.busy || recipient.isEmpty || amount.isEmpty)
                }
            }
        }.formStyle(.grouped)
    }
    private var validators: some View {
        Form {
            Section("Локальные процессы") {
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
                        Label(validator.running ? "Запущен" : "Остановлен", systemImage: validator.running ? "checkmark.circle" : "pause.circle")
                            .font(.caption)
                    }.padding(.vertical, 5)
                }
            }
            Section { Text("Все четыре процесса работают на одном Mac. Для независимой сети потребуется разнести валидаторы по отдельным серверам.").foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }
    private var audit: some View {
        List {
            if root.audit.isEmpty { ContentUnavailableView("Нет операций", systemImage: "list.bullet.rectangle", description: Text("Здесь появятся административные действия и подтверждения переводов.")) }
            ForEach(root.audit) { entry in
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.action).font(.system(.callout, design: .monospaced))
                    Text(entry.result).font(.caption.weight(.semibold))
                    Text(Date(timeIntervalSince1970: TimeInterval(entry.at)), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 5)
            }
        }
    }
    private var connection: some View {
        Form {
            Section("Сервер управления") {
                TextField("https://root.example.com", text: $root.endpoint)
                    #if os(iOS)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    #endif
                Button("Подключиться") { Task { await root.connect(); await root.refresh() } }
            }
            Section("Публичный ключ владельца") {
                Text(root.publicKey).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                ShareLink(item: root.publicKey) { Label("Передать публичный ключ на Mac", systemImage: "square.and.arrow.up") }
                Text("Этот публичный ключ укажи при установке службы. Сид-фразу вводи только в приложение.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Подключение Spyder Wallet") {
                Button("Показать настройки доступа Devnet") {
                    Task { await root.revealWalletAccess(); if root.access != nil { showAccess = true } }
                }.disabled(!root.connected || root.status?.manifest == nil)
                Text("Для Wallet используется отдельный HTTPS-адрес шлюза. Доступ к нему не предоставляет права администратора.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Первый запуск на Mac") {
                Text("Установи службу скриптом Node/install-mac.sh из репозитория. На Mac можно подключиться к http://127.0.0.1:29100. Для iPhone настрой постоянный Cloudflare Tunnel к этому адресу.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    private var accessSheet: some View {
        NavigationStack {
            Form {
                if let access = root.access {
                    Section("Genesis hash") { Text(access.genesis_hash).textSelection(.enabled) }
                    Section("Токен шлюза Devnet") { Text(access.token).textSelection(.enabled).privacySensitive() }
                    Section { Text("Адрес шлюза — твой отдельный HTTPS hostname, направленный на порт 29080. Не передавай этот токен посторонним.") }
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
