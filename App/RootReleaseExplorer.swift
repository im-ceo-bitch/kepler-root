import SwiftUI

/// Read-only Explorer. No signing, submission or network switching controls.
struct RootExplorerView: View {
    @EnvironmentObject private var root: RootStore
    private enum Mode: String, CaseIterable, Identifiable {
        case blocks = "Блоки", transactions = "Транзакции", accounts = "Адреса"
        var id: Self { self }
    }
    init(treasuryAddress: String? = nil) {
        if let address = treasuryAddress {
            _mode = State(initialValue: .accounts); _input = State(initialValue: address)
            _query = State(initialValue: "accounts/" + address + "/history/latest")
        }
    }
    @State private var mode: Mode = .blocks
    @State private var input = ""
    @State private var query = "blocks/latest"
    @State private var requestID = UUID()
    @State private var response: RootExplorerResponse?
    @State private var failure: String?
    @State private var loading = false
    private var authorized: Bool { root.unlocked && root.connected && root.rootAuthority == .verified && root.status?.consensus?.agreed == true }
    private func load(_ value: String) {
        query = value; response = nil; failure = nil; requestID = UUID()
    }
    private func search() {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch mode {
        case .blocks: load("blocks/" + (value.isEmpty ? "latest" : value))
        case .transactions: load("transactions/" + value)
        case .accounts: load("accounts/" + value)
        }
    }
    var body: some View {
        RootPage {
            RootPageHeading(title: "Blockchain Explorer", subtitle: "Devnet · Только чтение")
            RootPanel {
                Label(authorized ? "Согласование 4/4" : "Нет согласованного соединения", systemImage: "checkmark.shield")
                    .foregroundStyle(authorized ? Color.green : Color.secondary).font(.subheadline.weight(.medium))
                Text("Ответы четырёх сертифицированных RPC сравниваются контроллером. Это не независимый light client и не Mainnet.").font(.caption).foregroundStyle(.secondary)
                Picker("Поиск", selection: Binding(get: { mode }, set: { value in
                    mode = value; input = ""; load(value == .blocks ? "blocks/latest" : "")
                })) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                TextField(mode == .blocks ? "Высота блока (пусто = последний)" : mode == .transactions ? "ID транзакции" : "Адрес spider1…", text: $input)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { if authorized && !loading { search() } }
                Button { search() } label: { Label("Найти", systemImage: "magnifyingglass") }.buttonStyle(RootActionStyle()).disabled(!authorized || loading || (mode != .blocks && input.isEmpty))
            }
            if !authorized {
                ContentUnavailableView("Explorer недоступен", systemImage: "lock.shield", description: Text("Подключитесь к доверенной Devnet и дождитесь согласования."))
            } else if loading {
                RootPanel { ProgressView("Проверяем данные сети…") }
            } else if let failure {
                RootPanel { Label("Не удалось получить данные", systemImage: "exclamationmark.circle").foregroundStyle(.orange); Text(failure).font(.footnote); Button("Повторить") { load(query) }.buttonStyle(RootActionStyle(kind: .secondary)) }
            } else if let response {
                RootPanel {
                    LabeledContent("Контрольная высота", value: String(response.checkpoint))
                    Text("Снимок на момент запроса").font(.caption).foregroundStyle(.secondary)
                }
                if response.not_found == true { RootPanel { Text("Транзакция не найдена в подтверждённой истории. Это не доказывает её отсутствие в очереди.") } }
                if let block = response.block { blockPanel(block, checkpoint: response.checkpoint) }
                if let account = response.account { accountPanel(account) }
                if let history = response.history { historyPanel(history) }
            }
        }
        .task(id: requestID) {
            guard authorized, !query.isEmpty else { loading = false; return }
            let id = requestID; let path = query
            loading = true; failure = nil; response = nil
            do {
                let value = try await root.explorer(path)
                guard id == requestID, !Task.isCancelled, authorized else { return }
                response = value
            } catch {
                if id == requestID && !Task.isCancelled && authorized { failure = error.localizedDescription }
            }
            if id == requestID { loading = false }
        }
        .onChange(of: authorized) { _, allowed in response = nil; failure = nil; loading = false; requestID = UUID(); if !allowed { input = ""; query = mode == .blocks ? "blocks/latest" : "" } }
        .navigationTitle("Explorer")
    }
    private func blockPanel(_ block: RootExplorerResponse.Block, checkpoint: UInt64) -> some View {
        RootPanel {
            Text("Блок #\(block.height)").font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(RootDesign.accent)
            LabeledContent("Транзакции", value: String(block.transactions.count))
            Text(Date(timeIntervalSince1970: Double(block.timestamp_ms) / 1000), format: .dateTime).font(.caption).foregroundStyle(.secondary)
            RootTechnicalText(label: "Block hash", value: block.hash)
            RootTechnicalText(label: "Previous hash", value: block.prev_hash)
            RootTechnicalText(label: "State root", value: block.state_root)
            RootTechnicalText(label: "Transactions root", value: block.transactions_root)
            HStack {
                Button("Предыдущий") { mode = .blocks; load("blocks/\(block.height - 1)") }.disabled(block.height <= 1)
                Spacer()
                Button("Следующий") { mode = .blocks; load("blocks/\(block.height + 1)") }.disabled(block.height >= checkpoint)
            }.buttonStyle(.bordered)
            Divider()
            ForEach(block.transactions.filter { mode != .transactions || query == "transactions/" + $0.id }) { tx in
                DisclosureGroup {
                    RootTechnicalText(label: "Transaction ID", value: tx.id)
                    RootTechnicalText(label: "Отправитель", value: tx.payload.sender)
                    RootTechnicalText(label: "Получатель", value: tx.payload.recipient)
                    Button("История отправителя") { mode = .accounts; load("accounts/\(tx.payload.sender)/history/latest") }.buttonStyle(.bordered)
                } label: { Text(amount(tx.payload.amount, asset: tx.payload.asset_id)).font(.subheadline.weight(.semibold)) }
            }
            if block.transactions.isEmpty { Text("В блоке нет транзакций").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func accountPanel(_ account: RootAccount) -> some View {
        RootPanel("Адрес") {
            RootTechnicalText(label: "Публичный адрес", value: account.address)
            LabeledContent("Nonce", value: String(account.nonce))
            Text(amount(account.balances["SPD", default: 0], asset: "SPD")).font(.system(.title2, design: .rounded).weight(.bold)).foregroundStyle(RootDesign.accent)
            Text("Тестовые SPD · состояние на высоте \(account.height)").font(.caption).foregroundStyle(.secondary)
            ForEach(account.balances.keys.sorted().filter { $0 != "SPD" }, id: \.self) { asset in LabeledContent(asset, value: amount(account.balances[asset, default: 0], asset: asset)) }
            Button("История транзакций") { load("accounts/\(account.address)/history/latest") }.buttonStyle(RootActionStyle(kind: .secondary))
        }
    }
    private func historyPanel(_ history: RootTreasuryHistory) -> some View {
        RootPanel("История · до 20 блоков за страницу") {
            RootTechnicalText(label: "Адрес", value: history.account)
            if history.transactions.isEmpty { Text("На этой странице нет транзакций").font(.caption).foregroundStyle(.secondary) }
            ForEach(history.transactions) { item in
                Button { mode = .transactions; input = item.id; load("transactions/\(item.id)") } label: {
                    RootMenuRow(icon: "arrow.left.arrow.right", title: amount(item.transaction.payload.amount, asset: item.transaction.payload.asset_id), subtitle: "Блок #\(item.height) · \(item.id.prefix(12))…")
                }.buttonStyle(.plain)
            }
            if let next = history.next_before_height { Button("Более ранние блоки") { load("accounts/\(history.account)/history/\(next)") }.buttonStyle(RootActionStyle(kind: .secondary)) }
            Button("К адресу") { load("accounts/\(history.account)") }.buttonStyle(.bordered)
        }
    }
    private func amount(_ units: UInt64, asset: String) -> String {
        asset == "SPD" ? RootDashboardPolicy.format(units) + " SPD" : String(units) + " atomic · " + asset
    }
}

struct RootReleaseCenter: View {
    @EnvironmentObject private var root: RootStore
    @State private var review = false
    private let checks: [(String, String)] = [
        ("consensus_monetary_integration", "Денежная политика в консенсусе"),
        ("validator_rewards_execution", "Исполнение наград валидаторов"),
        ("security_policy_and_consensus_integration", "Политика безопасности и консенсус"),
        ("mainnet_wallet_and_runtime", "Mainnet Wallet и Runtime"),
        ("native_multinode_release_verification", "Нативная многонодовая проверка"),
        ("independent_security_review", "Независимый аудит безопасности")
    ]
    private var authorized: Bool { root.unlocked && root.connected && root.rootAuthority == .verified }
    private var readiness: RootMainnetReadiness? { authorized ? root.status?.mainnet_readiness : nil }
    var body: some View {
        RootPage {
            RootPageHeading(title: "Security & Release", subtitle: "Полномочия · готовность · аудит")
            RootPanel {
                SpiderWaveView().frame(height: 104).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text("Internal Mainnet").font(.system(.title, design: .rounded).weight(.bold))
                Label("Активация недоступна", systemImage: "lock.shield").foregroundStyle(RootDesign.accent).font(.headline)
                Text(readiness?.isRecognizedBlocked == true ? "Служба Root подтверждает блокировку выпуска SPD." : "Нет подтверждённого статуса готовности. Выпуск не разрешён.").font(.footnote).foregroundStyle(.secondary)
                if authorized, let date = root.lastRefresh { LabeledContent("Последний ответ", value: date.formatted(date: .abbreviated, time: .shortened)) }
            }
            RootPanel("Release Readiness") {
                ForEach(checks.indices, id: \.self) { index in
                    let item = checks[index]
                    let blocked = readiness?.isRecognizedBlocked == true && readiness?.blockers.contains(item.0) == true
                    RootMenuRow(icon: blocked ? "lock.circle" : "questionmark.circle", title: item.1, subtitle: blocked ? "Блокирующее требование" : "Нет подтверждения выполнения", chevron: false)
                }
                if let readiness, readiness.isRecognizedBlocked {
                    ForEach(readiness.blockers.filter { id in !checks.contains { $0.0 == id } }, id: \.self) { id in RootTechnicalText(label: "Дополнительный блокер", value: id) }
                }
                Button { review = true } label: { RootMenuRow(icon: "checkmark.shield", title: "Genesis Review", subtitle: "Офлайн-кандидат · без выпуска монет") }.buttonStyle(.plain)
            }
            RootPanel("Безопасность") {
                RootMenuRow(icon: "key", title: "Root Authority", subtitle: authorized ? root.rootAuthority.title : "Нет подтверждённого сеанса", chevron: false)
                Divider()
                RootMenuRow(icon: "lock.shield", title: "Treasury Authority", subtitle: authorized ? root.treasuryAuthority.title : "Нет подтверждённого сеанса", chevron: false)
                Text("Административный ключ не заменяет финансовую подпись. Управление Mainnet недоступно.").font(.caption).foregroundStyle(.secondary)
            }
            RootPanel("Уведомления") {
                if authorized, let notifications = root.status?.notifications {
                    LabeledContent("Сервис", value: notifications.configured ? "Настроен" : "Не настроен")
                    LabeledContent("Подписки", value: notifications.subscriptions.map(String.init) ?? "—")
                    LabeledContent("Очередь", value: notifications.queued.map(String.init) ?? "—")
                    if let error = notifications.last_error { RootTechnicalText(label: "Последняя ошибка", value: error) }
                } else { Text("Нет подтверждённых данных").font(.caption).foregroundStyle(.secondary) }
            }
            RootPanel("Резервное копирование") {
                Label("Нет подтверждённой информации о последней копии", systemImage: "externaldrive.badge.questionmark").font(.subheadline)
                Text("Штатная утилита Node/backup_local.py выполняет проверяемую офлайн-копию только на Mac при остановленной сети и службе. Root не запускает копирование и не восстанавливает состояние подписантов удалённо. Копия содержит приватные ключи; не публикуйте её.").font(.footnote).foregroundStyle(.secondary)
                if authorized, let bytes = root.status?.free_bytes { LabeledContent("Свободно на сервере", value: ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)) }
            }
            RootPanel("Документация") {
                Text("M-01 · утверждённая политика").font(.headline).foregroundStyle(RootDesign.accent)
                Text("Максимум: \(RootDashboardPolicy.maxSupply) SPD. Devnet и Mainnet имеют разные genesis и ключи.").font(.subheadline)
                if let url = URL(string: "https://spyder.ac/whitepaper.html") { Link("Публичная библиотека Whitepaper", destination: url) }
                if let url = URL(string: "https://spyder.ac/economy.html") { Link("Денежная политика", destination: url) }
                Text("Открывается внешний официальный сайт; доступность зависит от публикации.").font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("Release Center").sheet(isPresented: $review) { RootIssuanceReview() }
    }
}

struct RootAuditBrowser: View {
    @EnvironmentObject private var root: RootStore
    @State private var entries: [RootAudit.Entry] = []
    @State private var cursor: Int?
    @State private var filter = "Все"
    @State private var search = ""
    @State private var loading = false
    @State private var failure: String?
    @State private var requestID = UUID()
    @State private var requestedCursor: Int?
    private var authorized: Bool { root.unlocked && root.connected && root.rootAuthority == .verified }
    private var visible: [RootAudit.Entry] {
        entries.filter { item in
            let category = item.action.contains("treasury") ? "SPD" : item.action.contains("network") ? "Сеть" : "Система"
            return (filter == "Все" || filter == category) && (search.isEmpty || (item.action + " " + item.result).localizedCaseInsensitiveContains(search))
        }
    }
    private func request(_ before: Int?) { requestedCursor = before; if before == nil { entries = []; cursor = nil }; requestID = UUID() }
    var body: some View {
        RootPage {
            RootPageHeading(title: "Журнал", subtitle: "Административный аудит · события контроллера")
            RootPanel {
                Picker("Категория", selection: $filter) { ForEach(["Все", "SPD", "Сеть", "Система"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                TextField("Поиск в загруженных событиях", text: $search).textFieldStyle(.roundedBorder)
                Button("Обновить") { request(nil) }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(!authorized || loading)
                Text("Журнал не является неизменяемым on-chain аудитом.").font(.caption).foregroundStyle(.secondary)
            }
            if authorized {
                if let failure { RootPanel { Text(failure).font(.footnote).foregroundStyle(.orange); Button("Повторить") { request(requestedCursor) } } }
                RootPanel("События · \(visible.count)") {
                    if visible.isEmpty && !loading { Text("Нет событий по выбранному фильтру").font(.caption).foregroundStyle(.secondary) }
                    ForEach(visible) { item in
                        DisclosureGroup {
                            RootTechnicalText(label: "Операция", value: item.action)
                            RootTechnicalText(label: "Результат", value: item.result)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.action).font(.subheadline.weight(.medium)).lineLimit(2)
                                Text(Date(timeIntervalSince1970: TimeInterval(item.at)), format: .dateTime).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if loading { ProgressView() }
                    if let cursor, entries.count < 1000 { Button("Загрузить более ранние") { request(cursor) }.buttonStyle(RootActionStyle(kind: .secondary)).disabled(loading) }
                    if entries.count >= 1000 { Text("Достигнут локальный лимит 1000 событий.").font(.caption).foregroundStyle(.secondary) }
                }
            } else { ContentUnavailableView("Нет доступа к журналу", systemImage: "lock") }
        }
        .task(id: requestID) {
            guard authorized else { return }
            let id = requestID; let before = requestedCursor; loading = true; failure = nil
            do {
                let page = try await root.auditPage(before: before)
                guard id == requestID, authorized, !Task.isCancelled else { return }
                let existing = Set(entries.map(\.id)); entries.append(contentsOf: page.entries.filter { !existing.contains($0.id) }); cursor = page.next_before_id
            } catch { if id == requestID && authorized && !Task.isCancelled { failure = error.localizedDescription } }
            if id == requestID { loading = false }
        }
        .onChange(of: authorized) { _, _ in entries = []; cursor = nil; search = ""; failure = nil; loading = false; request(nil) }
        .navigationTitle("Журнал")
    }
}
