import SwiftUI

/// Uses native List, Toggle, NavigationLink and the system permission dialog.
struct SpyderWalletPushSettingsSection: View {
    @EnvironmentObject private var push: SpyderWalletPushStore
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @State private var mainnet = true
    @State private var devnet = true
    @State private var consent = false
    private var candidates: [SpyderPushWatch] {
        var watches: [SpyderPushWatch] = []
        if (mainnet || devnet), chains.verifiedWalletID == access.activeWalletID, chains.verifiedForReceiving {
            for address in chains.addresses {
                switch address.chain {
                case .bitcoin: if mainnet { watches.append(.init(network: "btc", address: address.value)) }
                case .ethereum:
                    if mainnet {
                        watches.append(.init(network: "eth", address: address.value.lowercased()))
                        watches.append(.init(network: "erc20", address: address.value.lowercased()))
                    }
                    if devnet { watches.append(.init(network: "sepolia", address: address.value.lowercased())) }
                case .solana: if mainnet { watches.append(.init(network: "sol", address: address.value)) }
                }
            }
        }
        if devnet, spider.walletID == access.activeWalletID, let address = spider.address, let config = spider.configuration {
            watches.append(.init(network: "spd", address: address, genesis: config.genesisHash))
        }
        return watches
    }
    var body: some View {
        Group {
            Section {
                Toggle("Криптовалютные транзакции", isOn: $mainnet)
                Toggle("Тестовые SPD и Sepolia", isOn: $devnet)
                if (mainnet || devnet) && chains.verifiedWalletID != access.activeWalletID {
                    Button("Подтвердить публичные адреса") {
                        chains.selectAccount(access.activeWalletID); chains.activate()
                    }.disabled(chains.isLoading)
                }
                if devnet && spider.address == nil {
                    Button("Подтвердить SPD-адрес") {
                        spider.selectAccount(access.activeWalletID); spider.deriveAddress()
                    }.disabled(spider.busy)
                }
                if devnet && !spider.hasConfiguration {
                    Text("Для SPD нужен настроенный Devnet-шлюз.").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Подписать текущий кошелёк") { consent = true }
                    .disabled(push.busy || push.revokePending || candidates.isEmpty)
                if let message = push.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if let status = push.status {
                    LabeledContent("Сервер", value: status.enabled ? "Доступен" : "Не активирован")
                    LabeledContent("SPD-шлюз", value: status.spd_ready ? "Настроен" : "Не настроен")
                    if let code = status.last_apns_status { LabeledContent("Ответ APNs", value: code == 200 ? "200 · принят" : "HTTP \(code)") }
                }
                Button("Тестовое финансовое уведомление") { Task { await push.test() } }.disabled(push.busy || push.status?.registered != true || push.status?.enabled != true)
                Button("Проверить подписки") { Task { await push.refresh() } }.disabled(push.busy)
                if !push.watches.isEmpty || push.revokePending {
                    Button("Повторить синхронизацию") { Task { await push.sync() } }.disabled(push.busy)
                }
            } header: { Text("Транзакции") } footer: {
                Text("Добровольное отслеживание. На сервер передаются публичные адреса и APNs-токен. Провайдеры блокчейнов видят запрашиваемые адреса. Seed-фраза и приватные ключи остаются на устройстве. Старые операции при подписке не отправляются.")
            }
            if !push.watches.isEmpty {
                Section("Подписки устройства") {
                    ForEach(push.watches) { watch in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(watch.title).font(.headline)
                            Text(watch.shortAddress).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text(watchStatus(watch)).font(.caption).foregroundStyle(.secondary)
                            Button("Отключить", role: .destructive) { Task { await push.remove(watch) } }.disabled(push.busy)
                        }
                    }
                    Button("Отключить все", role: .destructive) { Task { await push.disable() } }.disabled(push.busy)
                }
            }
            if push.revokePending { Section { Text("Отзыв подписки ожидает подтверждения сервера.").foregroundStyle(.secondary) } }
            Section("Центр уведомлений") {
                NavigationLink("История финансовых уведомлений") { SpyderWalletPushInboxView() }
                Text("Подробности операций доступны только в открытом кошельке. Push не содержит сумму, адрес или хеш.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("Разрешить отслеживание публичных адресов?", isPresented: $consent, titleVisibility: .visible) {
            Button("Подключить уведомления") { let selected = candidates; Task { await push.add(selected) } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Cloudflare свяжет адреса с токеном этого устройства. Можно отключить подписку в любой момент.") }
    }
    private func watchStatus(_ watch: SpyderPushWatch) -> String {
        guard let value = push.status?.watches.first(where: { $0.watch == watch })?.status else { return "Ожидает регистрации" }
        switch value {
        case "watching": return "Мониторинг активен"
        case "baseline_pending": return "Первичная проверка истории"
        case "history_gap": return "Пропуск истории — требуется проверка"
        case "spd_not_configured": return "SPD-шлюз недоступен"
        default: return "Источник недоступен — повторим проверку"
        }
    }
}
struct SpyderWalletPushInboxView: View {
    @EnvironmentObject private var push: SpyderWalletPushStore
    var body: some View {
        List {
            if push.events.isEmpty { Text(push.busy ? "Загрузка…" : "Нет загруженных уведомлений").foregroundStyle(.secondary) }
            ForEach(push.events) { event in
                NavigationLink { SpyderWalletPushEventView(eventID: event.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.title + " · " + event.symbol).font(.headline)
                        Text(event.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let message = push.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Уведомления")
        .task { await push.refresh() }
        .refreshable { await push.refresh() }
    }
}
struct SpyderWalletPushEventView: View {
    @EnvironmentObject private var push: SpyderWalletPushStore
    let eventID: String
    @AppStorage("spyder.wallet.privacyHidden") private var privacyHidden = false
    var body: some View {
        List {
            if let event = push.events.first(where: { $0.id == eventID }) {
                Section {
                    Label(event.title + " · " + event.symbol, systemImage: event.state == "failed" ? "exclamationmark.circle" : event.direction == "incoming" ? "arrow.down.left" : "arrow.up.right").font(.headline)
                    LabeledContent("Сеть", value: event.network == "spd" ? "Spyder Devnet · тестовая" : event.symbol == "USDT" || event.symbol == "USDC" ? "Ethereum · ERC-20" : event.symbol)
                    if let amount = event.amount, event.state != "failed" {
                        LabeledContent(event.network == "btc" ? "Изменение по адресу" : "Сумма", value: privacyHidden ? "••••" : amount + " " + event.symbol).privacySensitive()
                    }
                    if let address = event.address {
                        LabeledContent("Кошелёк", value: privacyHidden ? "••••" : String(address.prefix(10)) + "…" + String(address.suffix(6))).privacySensitive()
                    }
                    LabeledContent("Статус", value: event.state == "failed" ? "Ошибка сети" : "Подтверждено источником")
                    LabeledContent("Обнаружено", value: event.date.formatted(date: .abbreviated, time: .shortened))
                }
                Section("Идентификатор транзакции") {
                    Text(event.hash).font(.footnote.monospaced()).textSelection(.enabled)
                    if let url = event.explorer { Link("Открыть в обозревателе", destination: url) }
                }
                Section { Text("Уведомление — информационное событие. Проверь актуальный статус в сети и баланс в кошельке.").font(.footnote).foregroundStyle(.secondary) }
            } else {
                Text(push.busy ? "Загрузка…" : "Событие недоступно или подписка отключена.").foregroundStyle(.secondary)
                Button("Обновить") { Task { await push.refresh() } }.disabled(push.busy)
            }
        }
        .navigationTitle("Транзакция")
        .task { await push.refresh() }
        .refreshable { await push.refresh() }
    }
}
