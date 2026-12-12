import SwiftUI
import UIKit
import SpyderPayKit

@MainActor
struct SpyderPayBankingView: View {
    @ObservedObject var model: SpyderPayModel
    @AppStorage("spyder.pay.privacyHidden") private var hidden = false
    @State private var code = ""
    @State private var selectedCard = ""
    @State private var target = ""
    @State private var amount = ""
    @State private var direction: SpyderPayBankOperation.Kind = .p2p
    private enum Confirmation {
        case revoke(String), execute, cancel
        var title: String {
            switch self { case .revoke: return "Отозвать тестовую карту?"; case .execute: return "Отправить операцию в Sandbox?"; case .cancel: return "Отменить исходную операцию?" }
        }
    }
    @State private var confirmation: Confirmation?
    enum Section { case cards, transfer, operation, history }
    let section: Section
    private var cards: [SandboxBankCard] { model.bankDirectory?.cards ?? [] }
    private var cardID: String { cards.contains { $0.id == selectedCard } ? selectedCard : (cards.first(where: \.primary)?.id ?? cards.first?.id ?? "") }
    private func money(_ value: Int64) -> String { hidden ? "•••• UZS" : "\(value.formatted()) UZS" }
    private func cardName(_ card: SandboxBankCard) -> String { card.brand + " •••• " + card.last4 }
    private func operationName(_ kind: SpyderPayBankOperation.Kind) -> String {
        switch kind { case .link: return "Привязка карты"; case .p2p: return "Перевод с карты на карту"; case .deposit: return "Пополнение кошелька"; case .withdrawal: return "Вывод на карту" }
    }
    var body: some View {
        Group {
            switch section { case .cards: cardManagement; case .transfer: transfer; case .operation: operation; case .history: history }
        }
        .onChange(of: model.bankOperation?.requestID) { _, _ in code = "" }
        .onChange(of: model.bankOperation?.challenge?.challenge_id) { _, _ in code = "" }
        .confirmationDialog(LocalizedStringKey(confirmation?.title ?? "Подтверждение"), isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible, presenting: confirmation) { item in
            switch item {
            case .revoke(let id): Button("Отозвать", role: .destructive) { model.manageBankCard(id, revoke: true) }
            case .execute: Button("Подтвердить и пройти MFA") { model.executeBankMovement() }
            case .cancel: Button("Запросить отмену", role: .destructive) { model.cancelBank() }
            }
            Button("Закрыть", role: .cancel) {}
        } message: { item in
            switch item {
            case .revoke: Text("Отзыв прекращает привязку. Это не удаление банковского счёта и не возврат средств.")
            case .execute: Text("Условия указаны в исходном запросе. После отправки при неизвестном результате повторное списание запрещено.")
            case .cancel: Text("Итог определяет сервер. Отмена не является возвратом уже списанных средств.")
            }
        }
    }
    private var cardManagement: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button { model.open(.home) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44).background(WalletTheme.surface, in: Circle()) }.buttonStyle(.plain).disabled(model.busy).accessibilityLabel("На главную")
                Text("Банковские карты").font(.title3.bold())
            }
            if let directory = model.bankDirectory {
                if cards.isEmpty { Text("Нет привязанных карт").foregroundStyle(WalletTheme.secondary) }
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Text(cardName(card)).font(.headline); Spacer(); if card.primary { Label("Основная", systemImage: "star.fill").font(.caption) } }
                        Text(model.accountsFresh ? model.bankBalances[card.id].map { money($0) } ?? "Баланс недоступен" : "Баланс не обновлён").font(.title2.bold()).monospacedDigit()
                        Text("ID для получения перевода").font(.caption).foregroundStyle(WalletTheme.secondary)
                        Text(card.id).font(.footnote.monospaced()).textSelection(.enabled)
                        Button { UIPasteboard.general.string = card.id } label: { Label("Скопировать ID карты", systemImage: "doc.on.doc") }.buttonStyle(SpyderPayActionStyle(false))
                        if !card.primary { Button("Сделать основной") { model.manageBankCard(card.id, revoke: false) }.buttonStyle(SpyderPayActionStyle(false)).disabled(!model.canStartBank) }
                        Button("Отозвать привязку", role: .destructive) { confirmation = .revoke(card.id) }.frame(minHeight: 44).disabled(!model.canStartBank)
                    }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
                }
                if !directory.available.isEmpty {
                    Text("Доступные тестовые карты").font(.headline)
                    ForEach(directory.available) { fixture in
                        Button { model.beginBankLink(fixture.fixture) } label: { Label("Привязать \(fixture.brand) •••• \(fixture.last4)", systemImage: "plus.circle") }.buttonStyle(SpyderPayActionStyle()).disabled(!model.canStartBank)
                    }
                    Text("Только назначенные оператором виртуальные карты. PAN, CVV и PIN не требуются.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
            } else { Text("Карточный Sandbox недоступен").foregroundStyle(WalletTheme.secondary) }
            Button("Обновить карты и балансы") { model.refresh() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
        }
    }
    private var candidate: Int64? {
        guard model.canStartBank, let value = Int64(amount), (1...1_000_000).contains(value), let balance = model.bankBalances[cardID] else { return nil }
        if direction == .p2p {
            guard let id = UUID(uuidString: target.trimmingCharacters(in: .whitespacesAndNewlines)), id.uuidString.lowercased() != cardID, balance >= value + (value * 50 + 9999) / 10000 else { return nil }
        } else {
            guard let account = model.selected, account.status == "active", direction == .deposit ? balance >= value : account.balance >= value else { return nil }
        }
        return value
    }
    private var transfer: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Виртуальный банк").font(.title3.bold())
            Picker("Тип операции", selection: $direction) {
                Text("Карта → карта").tag(SpyderPayBankOperation.Kind.p2p)
                Text("Пополнить").tag(SpyderPayBankOperation.Kind.deposit)
                Text("Вывести").tag(SpyderPayBankOperation.Kind.withdrawal)
            }.pickerStyle(.segmented).disabled(model.busy || model.bankBlocked)
            if cards.isEmpty {
                Text("Сначала привяжите тестовую карту.").foregroundStyle(WalletTheme.secondary)
                Button("Управление картами") { model.open(.card) }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            } else {
                Picker("Банковская карта", selection: Binding(get: { cardID }, set: { selectedCard = $0 })) {
                    ForEach(cards) { card in Text(cardName(card)).tag(card.id) }
                }.disabled(model.busy || model.bankBlocked)
                Text(model.accountsFresh ? model.bankBalances[cardID].map { "Баланс карты: " + money($0) } ?? "Баланс карты недоступен" : "Баланс не обновлён").font(.footnote).foregroundStyle(WalletTheme.secondary)
                if direction == .p2p {
                    TextField("ID карты получателя (UUID)", text: $target, axis: .vertical).font(.footnote.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                    if cards.count > 1 {
                        Menu("Выбрать свою карту") { ForEach(cards.filter { $0.id != cardID }) { card in Button(cardName(card)) { target = card.id } } }
                    }
                } else {
                    Text("Сумовый счёт кошелька").font(.subheadline.weight(.medium))
                    Picker("Счёт", selection: Binding(get: { model.selectedID ?? "" }, set: { model.select($0) })) {
                        ForEach(model.accounts, id: \.id) { account in Text(String(account.id.prefix(8)) + "…" + String(account.id.suffix(4))).tag(account.id) }
                    }.disabled(model.busy || model.bankBlocked)
                    Text("Только bank_state = settled подтверждает зачисление. После OTP необходима независимая обработка оператором.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                TextField("Сумма, UZS", text: $amount).keyboardType(.numberPad).font(.title2.monospacedDigit()).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                Text("От 1 до 1 000 000 UZS. Точные условия и комиссия будут получены от сервера.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                Button("Получить условия операции") {
                    guard let value = candidate else { return }
                    model.beginBankMovement(kind: direction, card: cardID, target: direction == .p2p ? target.trimmingCharacters(in: .whitespacesAndNewlines) : (model.selectedID ?? ""), amount: value)
                    amount = ""
                }.buttonStyle(SpyderPayActionStyle()).disabled(candidate == nil)
            }
        }
    }
    private func bankState(_ record: SpyderPayBankOperation) -> String {
        if record.kind == .link {
            switch record.challenge?.state { case "verified": return "Привязка подтверждена сервером"; case "pending": return "Ожидает OTP"; case "locked": return "Попытки исчерпаны"; case "expired": return "Срок истёк"; case "cancelled": return "Отменено"; default: return "Результат подготовки неизвестен" }
        }
        if record.settled { return "Проведено в Sandbox" }
        if record.terminal { return "Завершено без подтверждённого списания: " + (record.p2p?.state ?? record.funding?.bank_state ?? record.funding?.state ?? "") }
        if record.funding?.state == "confirmed" { return "Согласие подтверждено · ожидается банковская обработка" }
        if record.submitted { return "Результат отправки уточняется" }
        if record.challenge?.state == "verified" { return "OTP подтверждён · средства ещё не списаны" }
        return "Ожидает подтверждения"
    }
    @ViewBuilder private var operation: some View {
        if model.bankStorageBlocked {
            VStack(alignment: .leading, spacing: 12) {
                Label("Хранилище операций недоступно", systemImage: "exclamationmark.shield").font(.headline)
                Text("Новые денежные операции заблокированы до восстановления.").font(.footnote)
                Button("Проверить хранилище") { model.restoreBankStorage() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
        } else if let record = model.bankOperation {
            VStack(alignment: .leading, spacing: 12) {
                Label(operationName(record.kind), systemImage: record.settled ? "checkmark.circle" : "clock").font(.headline)
                Text(bankState(record)).font(.subheadline.weight(.semibold))
                if let value = record.amount { Text("Сумма: " + money(value)).font(.title2.bold()) }
                if let p = record.p2p {
                    Text("Комиссия: " + money(p.fee)); Text("Итого: " + money(p.total)).font(.headline)
                }
                if let f = record.funding {
                    Text("Комиссия: 0 UZS (контракт Sandbox)").font(.subheadline)
                    Text("Банковский статус: " + (f.bank_state ?? "поручение ещё не создано")).font(.footnote)
                }
                if let card = record.card { Text("Карта: " + card).font(.caption.monospaced()).textSelection(.enabled) }
                if let target = record.target { Text("Получатель / счёт: " + target).font(.caption.monospaced()).textSelection(.enabled) }
                Text("ID запроса: " + record.request).font(.caption.monospaced()).textSelection(.enabled)
                if let id = record.p2p?.id ?? record.funding?.id { Text("ID операции: " + id).font(.caption.monospaced()).textSelection(.enabled) }
                if record.terminal {
                    if record.settled {
                        if !hidden { ShareLink(item: "Spyder Pay Sandbox · \(operationName(record.kind)) · \(record.amount ?? 0) UZS · ID \(record.p2p?.id ?? record.funding?.id ?? record.request) · тестовое подтверждение, не фискальный чек") { Label("Поделиться подтверждением", systemImage: "square.and.arrow.up") } }
                    }
                    Button("Готово") { model.dismissBankResult() }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                } else {
                    if let challenge = record.challenge, challenge.state == "pending", !record.submitted {
                        Text("Код выдаёт оператор Sandbox, не SMS. Осталось попыток: \(challenge.attempts_remaining)").font(.footnote)
                        Text("Challenge: " + challenge.challenge_id).font(.caption.monospaced()).textSelection(.enabled)
                        Text("Действует до: " + Date(timeIntervalSince1970: TimeInterval(challenge.expires_at)).formatted(date: .omitted, time: .standard)).font(.caption)
                        SecureField("Шесть цифр OTP", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).padding(12).background(WalletTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                        Button("Подтвердить OTP") { let value = code; code = ""; model.confirmBankOTP(value) }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy || code.range(of: "^[0-9]{6}$", options: .regularExpression) == nil)
                    } else if record.canExecute {
                        Button(record.kind == .p2p ? "Отправить перевод" : "Подтвердить согласие") { confirmation = .execute }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                    } else if record.challenge == nil && !record.submitted && (record.p2p?.state == "pending" || record.funding?.state == "pending") {
                        Button("Подтвердить условия и запросить OTP") { model.requestBankOTP() }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                    } else if let challenge = record.challenge, !record.submitted, ["expired", "locked", "cancelled"].contains(challenge.state) {
                        Text("Подтверждение недействительно. Отмените исходную операцию перед новой.").font(.footnote)
                    }
                    Button("Проверить исходный запрос") { model.recoverBank() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                    if record.canCancel { Button("Запросить отмену", role: .destructive) { confirmation = .cancel }.frame(minHeight: 44).disabled(model.busy) }
                }
            }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
        }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Переводы виртуального банка").font(.title3.bold())
            if let movement = model.movement {
                if movement.operations.isEmpty { Text("Переводов нет").foregroundStyle(WalletTheme.secondary) }
                ForEach(movement.operations, id: \.operation.id) { entry in
                    let p = entry.operation
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(entry.direction == "incoming" ? "Входящий перевод" : "Исходящий перевод", systemImage: entry.direction == "incoming" ? "arrow.down.left" : "arrow.up.right").font(.subheadline.weight(.medium))
                            Spacer(); Text(money(p.amount)).font(.subheadline.bold())
                        }
                        Text("\(p.state) · \(Date(timeIntervalSince1970: TimeInterval(p.created)).formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(WalletTheme.secondary)
                        Text(p.id).font(.caption.monospaced()).textSelection(.enabled)
                    }.padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            } else { Text("История карт недоступна").foregroundStyle(WalletTheme.secondary) }
            Text("История виртуальных карт и проводки кошелька — разные реестры. Показаны до 50 операций P2P.").font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
}
