import SwiftUI
import SpyderPayKit

@MainActor
struct SpyderPayServicesView: View {
    @ObservedObject var model: SpyderPayModel
    @Environment(\.spyderPayAccent) private var accent
    @AppStorage("spyder.pay.privacyHidden") private var hidden = false
    let operationOnly: Bool
    @State private var search = ""
    @State private var category: String?
    @State private var savedOnly = false
    @State private var selectedAccount: String?
    @State private var selectedCard = ""
    @State private var amount = ""
    @State private var otp = ""
    @State private var selectedOffer: String?
    @State private var firstDue = Date().addingTimeInterval(3600)
    @State private var endDate = Date().addingTimeInterval(30 * 86400)
    @State private var runs = 3
    @State private var confirmation: Confirmation?
    private enum Confirmation { case execute, cancel, change(String, SpyderPayModel.MandateAction) }
    private var cards: [SandboxBankCard] { model.bankDirectory?.cards ?? [] }
    private var cardID: String { cards.contains { $0.id == selectedCard } ? selectedCard : (cards.first(where: { $0.primary })?.id ?? cards.first?.id ?? "") }
    private var account: SandboxServiceAccount? { model.serviceAccounts.first { $0.id == selectedAccount } }
    private var offer: SandboxRecurringOffer? { model.serviceOffers.first { $0.id == selectedOffer && $0.service_account_id == selectedAccount } }
    private var filtered: [SandboxServiceAccount] {
        model.serviceAccounts.filter { account in
            if savedOnly && !account.saved { return false }
            if let category, category != account.service { return false }
            if search.isEmpty { return true }
            let terms: [String] = [account.name, account.id, account.merchant, name(account.service)]
            return terms.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }
    private func visibleServices(_ catalog: SandboxServiceCatalog) -> [SandboxServiceItem] {
        guard !search.isEmpty else { return catalog.services }
        let matchedCodes = Set(filtered.map(\.service))
        return catalog.services.filter { item in
            if name(item.code).localizedCaseInsensitiveContains(search) { return true }
            if item.name.localizedCaseInsensitiveContains(search) { return true }
            return matchedCodes.contains(item.code)
        }
    }
    private func money(_ amount: Int64) -> String { hidden ? "•••• UZS" : amount.formatted() + " UZS" }
    private func name(_ code: String) -> String {
        switch code { case "mobile": return "Мобильная связь"; case "internet": return "Интернет"; case "electricity": return "Электричество"; case "gas": return "Газ"; case "water": return "Водоснабжение"; case "government": return "Госуслуги"; case "education": return "Образование"; default: return code }
    }
    private func symbol(_ code: String) -> String {
        switch code { case "mobile": return "iphone"; case "internet": return "wifi"; case "electricity": return "bolt"; case "gas": return "flame"; case "water": return "drop"; case "government": return "building.columns"; case "education": return "graduationcap"; default: return "square.grid.2x2" }
    }
    private func cadence(_ value: String) -> String { switch value { case "daily": return "Ежедневно"; case "weekly": return "Еженедельно"; case "monthly": return "Ежемесячно"; default: return value } }
    private func date(_ seconds: Int64) -> String { Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .shortened) }
    private func cardName(_ card: SandboxBankCard) -> String { card.brand + " · " + card.last4 }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if operationOnly { operation } else {
                if model.incomingPayLink != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Получена платёжная ссылка Sandbox").font(.headline)
                        Button("Посмотреть счёт") { model.inspectIncomingPayLink() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy || model.bankBlocked)
                        Button("Закрыть", role: .cancel) { model.discardIncomingPayLink() }
                    }
                }
                catalog
                if let invoice = model.serviceInvoice { invoicePanel(invoice) }
                if let account { accountPanel(account) }
                mandates
            }
        }
        .confirmationDialog("Подтвердить действие в Sandbox?", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible, presenting: confirmation) { item in
            switch item {
            case .execute: Button("Подтвердить и пройти MFA") { model.executeService() }
            case .cancel: Button("Отменить исходный запрос", role: .destructive) { model.cancelService() }
            case .change(let id, let action): Button("Подтвердить изменение") { model.changeMandate(id, action: action) }
            }
            Button("Закрыть", role: .cancel) {}
        } message: { item in
            switch item {
            case .execute: Text("Проверьте сумму, карту, получателя и условия согласия. Только виртуальные средства.")
            case .cancel: Text("Отмена не является возвратом. Если согласие уже было активировано, оно будет отозвано.")
            case .change: Text("Изменение выполняет сервер. Возобновление не повторяет пропущенные списания.")
            }
        }
        .onChange(of: model.serviceOperation?.requestID) { _, _ in otp = "" }
    }
    private var catalog: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Услуги").font(.title2.bold()); Spacer(); Button { model.loadServices() } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }.disabled(model.busy).accessibilityLabel("Обновить услуги") }
            Text("Виртуальные поставщики · только тестовые UZS").font(.footnote).foregroundStyle(WalletTheme.secondary)
            if let catalog = model.serviceCatalog {
                TextField("Поиск услуг и лицевых счетов", text: $search).padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    ForEach(visibleServices(catalog), id: \.code) { (item: SandboxServiceItem) in
                        serviceCategoryTile(item)
                    }
                }
                Toggle("Только избранные / шаблоны", isOn: $savedOnly)
                if category != nil { Button("Все категории") { category = nil } }
                if filtered.isEmpty { Text("Нет доступных лицевых счетов. Их создаёт оператор или поставщик Sandbox.").font(.footnote).foregroundStyle(WalletTheme.secondary) }
                ForEach(filtered, id: \.id) { (account: SandboxServiceAccount) in
                    serviceAccountRow(account)
                }
            } else { Text("Каталог не загружен. Проверьте подключение и обновите.").foregroundStyle(WalletTheme.secondary) }
        }
    }
    private func serviceCategoryTile(_ item: SandboxServiceItem) -> some View {
        let outline: Color = category == item.code ? accent.tint : .clear
        return Button {
            category = category == item.code ? nil : item.code
            selectedAccount = nil
            selectedOffer = nil
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol(item.code)).font(.title2)
                Text(name(item.code)).font(.caption.weight(.medium)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .padding(6)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(outline, lineWidth: 2))
        }.buttonStyle(.plain)
    }
    private func serviceAccountRow(_ account: SandboxServiceAccount) -> some View {
        Button {
            selectedAccount = account.id
            selectedOffer = nil
            amount = ""
            model.inspectService(account.id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(account.name).font(.headline)
                    Text(name(account.service)).font(.caption)
                    Text(account.id).font(.caption2.monospaced()).lineLimit(1)
                }
                Spacer()
                if account.saved { Image(systemName: "star.fill") }
                Image(systemName: "chevron.right")
            }
            .padding(12)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain).disabled(model.busy)
    }
    @ViewBuilder private var cardPicker: some View {
        if cards.isEmpty { Text("Сначала привяжите виртуальную карту.").font(.footnote); Button("Мои карты") { model.open(.card) }.disabled(model.busy) }
        else {
            Picker("Карта списания", selection: Binding(get: { cardID }, set: { selectedCard = $0 })) { ForEach(cards) { card in Text(cardName(card)).tag(card.id) } }.disabled(model.busy || model.bankBlocked)
            Text(model.accountsFresh ? model.bankBalances[cardID].map { "Баланс: " + money($0) } ?? "Баланс недоступен" : "Баланс не обновлён").font(.caption).foregroundStyle(WalletTheme.secondary)
        }
    }
    private func invoicePanel(_ invoice: SandboxInvoice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Платёжный счёт").font(.headline); Text(money(invoice.amount)).font(.title.bold()); Text("Получатель: " + invoice.merchant).font(.caption).textSelection(.enabled); Text("До: " + date(invoice.expires)).font(.caption)
            cardPicker
            Button("Подготовить оплату картой") { model.beginServicePayment(accountID: nil, card: cardID, amount: invoice.amount) }.buttonStyle(SpyderPayActionStyle()).disabled(!model.canStartService || (model.bankBalances[cardID] ?? 0) < invoice.amount)
            Button("Закрыть счёт") { model.clearServiceInvoice() }.disabled(model.busy)
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
    }
    private func accountPanel(_ account: SandboxServiceAccount) -> some View {
        let value: Int64 = Int64(amount) ?? 0
        let paymentDisabled: Bool = !model.canStartService || value < 1 || value > min(1_000_000, account.debt) || (model.bankBalances[cardID] ?? 0) < value
        return VStack(alignment: .leading, spacing: 12) {
            Text(account.name).font(.title3.bold()); Text("Лицевой счёт: " + account.id).font(.caption.monospaced()).textSelection(.enabled); Text("Поставщик: " + account.merchant).font(.caption).textSelection(.enabled)
            Text("Задолженность по последнему ответу сервера").font(.caption); Text(money(account.debt)).font(.title.bold())
            HStack { Button("Обновить задолженность") { model.inspectService(account.id) }; Spacer(); Button { model.toggleServiceTemplate(account.id) } label: { Label(account.saved ? "Сохранён" : "Сохранить", systemImage: account.saved ? "star.fill" : "star") } }.font(.footnote).disabled(model.busy)
            cardPicker
            TextField("Сумма, UZS", text: $amount).keyboardType(.numberPad).padding(12).background(WalletTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
            Button("Подготовить оплату") { model.beginServicePayment(accountID: account.id, card: cardID, amount: value) }.buttonStyle(SpyderPayActionStyle()).disabled(paymentDisabled)
            Divider()
            offersPanel(account)
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
    }
    private func offersPanel(_ account: SandboxServiceAccount) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Предложения автоплатежей").font(.headline)
            if model.serviceOfferAccount == account.id {
                if model.serviceOffers.isEmpty { Text("Нет предложений от поставщика").font(.caption) }
                ForEach(model.serviceOffers, id: \.id) { (item: SandboxRecurringOffer) in
                    offerRow(item)
                }
                if let offer { offerForm(offer) }
            } else {
                Button("Загрузить предложения") { model.inspectService(account.id) }.disabled(model.busy)
            }
        }
    }
    private func offerRow(_ item: SandboxRecurringOffer) -> some View {
        Button { selectedOffer = item.id } label: {
            HStack {
                Text(cadence(item.cadence))
                Spacer()
                Text(money(item.amount))
                Image(systemName: selectedOffer == item.id ? "checkmark.circle.fill" : "circle")
            }
        }.buttonStyle(.plain).disabled(model.busy)
    }
    private func offerForm(_ offer: SandboxRecurringOffer) -> some View {
        let firstDelay: TimeInterval = firstDue.timeIntervalSinceNow
        let lastDelay: TimeInterval = endDate.timeIntervalSinceNow
        let invalidDates: Bool = firstDelay < 120 || firstDelay > 30 * 86400 || endDate < firstDue || lastDelay > 365 * 86400
        let total: Int64 = offer.amount * Int64(runs)
        return VStack(alignment: .leading, spacing: 12) {
            DatePicker("Первое списание", selection: $firstDue)
            DatePicker("Окончание согласия", selection: $endDate)
            Stepper("Максимум списаний: \(runs)", value: $runs, in: 1...24)
            Text("Лимит согласия: " + money(total)).font(.headline)
            Text("Первое списание через 2 минуты — 30 дней; окончание не позднее 365 дней. Сумма и частота задаются поставщиком. Исполнение только сервером.").font(.caption)
            Button("Подготовить согласие") {
                model.beginServiceMandate(offer: offer, card: cardID, firstDue: firstDue, ends: endDate, maxRuns: Int64(runs))
            }.buttonStyle(SpyderPayActionStyle()).disabled(!model.canStartService || invalidDates)
        }
    }
    @ViewBuilder private var operation: some View {
        if model.serviceStorageBlocked {
            VStack(alignment: .leading, spacing: 8) { Text("Хранилище платежей недоступно").font(.headline); Button("Проверить хранилище") { model.restoreBankStorage() }.disabled(model.busy) }
        } else if let record = model.serviceOperation {
            VStack(alignment: .leading, spacing: 12) {
                Text(record.offer == nil ? "Оплата картой" : "Согласие на автоплатёж").font(.headline)
                Text(money(record.amount)).font(.title2.bold())
                Text("Получатель: " + operationMerchant(record)).font(.caption).textSelection(.enabled)
                Text("Карта: " + record.card).font(.caption.monospaced()).textSelection(.enabled)
                Text("ID запроса: " + record.request).font(.caption.monospaced()).textSelection(.enabled)
                if let id = record.operationID { Text("ID операции: " + id).font(.caption.monospaced()).textSelection(.enabled) }
                if let q = record.checkout { Text("Комиссия: " + money(q.fee)); Text("Итого: " + money(q.total)).font(.headline) }
                if let m = record.mandate { Text(cadence(m.cadence) + " · максимум \(m.max_runs) списаний"); Text("Лимит: " + money(m.max_total)); Text("Начало: " + date(m.first_due) + " · до " + date(m.ends)).font(.caption) }
                Text(operationStatus(record)).font(.subheadline.weight(.semibold))
                if record.terminal {
                    if let receipt = model.serviceReceipt, receipt.checkout.id == record.checkout?.id {
                        Text("Нефискальный чек Sandbox · " + receipt.receipt_id).font(.caption).textSelection(.enabled)
                        Text("Статус счёта: " + receipt.invoice_state + " · возвраты: " + money(receipt.refunded_total)).font(.caption)
                        if !hidden { ShareLink(item: "Spyder Pay Sandbox · нефискальный чек \(receipt.receipt_id) · \(receipt.checkout.amount) UZS · получатель \(receipt.checkout.merchant) · статус \(receipt.invoice_state) · возврат \(receipt.refunded_total) UZS") { Label("Поделиться чеком", systemImage: "square.and.arrow.up") } }
                    }
                    Button("Готово") { model.dismissService() }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy || (record.paid && model.serviceReceipt?.checkout.id != record.checkout?.id))
                } else if !record.submitted {
                    if let challenge = record.challenge, challenge.state == "pending" {
                        Text("OTP выдаёт оператор Sandbox. Попыток: \(challenge.attempts_remaining)").font(.caption)
                        Text(challenge.challenge_id).font(.caption.monospaced()).textSelection(.enabled)
                        SecureField("OTP · 6 цифр", text: $otp).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button("Подтвердить OTP") { let code = otp; otp = ""; model.confirmServiceOTP(code) }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy || otp.range(of: "^[0-9]{6}$", options: .regularExpression) == nil)
                    } else if record.canExecute {
                        Button(record.offer == nil ? "Оплатить" : "Активировать согласие") { confirmation = .execute }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                    } else if record.challenge == nil, record.operationID != nil {
                        Button("Принять условия и запросить OTP") { model.requestServiceOTP() }.buttonStyle(SpyderPayActionStyle()).disabled(model.busy)
                    }
                }
                Button("Проверить исходную операцию") { model.recoverService() }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                if !record.terminal, record.operationID != nil { Button("Запросить отмену", role: .destructive) { confirmation = .cancel }.disabled(model.busy) }
                if record.operationID == nil { Text("Если восстановление подготовки невозможно после смены сессии, требуется сверка оператором. Новые операции заблокированы.").font(.caption) }
            }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
        }
    }
    private func operationMerchant(_ record: SpyderPayServiceOperation) -> String {
        if let merchant = record.invoice?.merchant { return merchant }
        if let merchant = record.offer?.merchant { return merchant }
        return record.account?.merchant ?? "—"
    }
    private func operationStatus(_ record: SpyderPayServiceOperation) -> String {
        if record.paid { return "Оплата подтверждена сервером" }
        if !record.terminal && record.submitted { return "Результат уточняется. Не повторяйте." }
        return "Серверный статус: " + record.state
    }
    private var mandates: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Автоплатежи и подписки").font(.title3.bold())
            if model.serviceMandates.isEmpty {
                Text("Нет загруженных согласий").font(.caption).foregroundStyle(WalletTheme.secondary)
            }
            ForEach(model.serviceMandates, id: \.id) { (mandate: SandboxMandate) in
                mandateRow(mandate)
            }
        }
    }
    private func mandateRow(_ mandate: SandboxMandate) -> some View {
        let schedule: String = "\(money(mandate.amount)) · \(cadence(mandate.cadence))"
        let limit: String = "\(mandate.state) · \(mandate.paid_runs)/\(mandate.max_runs) списаний · лимит \(money(mandate.max_total))"
        return VStack(alignment: .leading, spacing: 8) {
            Text(mandate.merchant).font(.headline).textSelection(.enabled)
            Text(schedule)
            Text(limit).font(.caption)
            if ["active", "paused"].contains(mandate.state) {
                Text("Следующая дата: " + date(mandate.next_due)).font(.caption)
            }
            mandateActions(mandate)
            Button("История списаний") { model.loadMandateHistory(mandate.id) }.disabled(model.busy)
            if model.serviceHistoryID == mandate.id, let history = model.serviceHistory {
                mandateHistory(history)
            }
        }.padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
    private func mandateActions(_ mandate: SandboxMandate) -> some View {
        HStack {
            if mandate.state == "active" { Button("Пауза") { confirmation = .change(mandate.id, .pause) } }
            if mandate.state == "paused" { Button("Возобновить") { confirmation = .change(mandate.id, .resume) } }
            if ["active", "paused", "pending"].contains(mandate.state) {
                Button("Отменить", role: .destructive) { confirmation = .change(mandate.id, .cancel) }
            }
        }.font(.footnote).disabled(model.busy || model.bankBlocked)
    }
    private func mandateHistory(_ history: SandboxRecurringHistory) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if history.runs.isEmpty { Text("Списаний пока нет").font(.caption) }
            ForEach(history.runs, id: \.id) { (run: SandboxRecurringRun) in
                mandateRunRow(run)
            }
        }
    }
    private func mandateRunRow(_ run: SandboxRecurringRun) -> some View {
        let summary: String = SpyderPayRecurringRunDisplay.summary(run, hidden: hidden)
        return Text(verbatim: summary).font(.caption)
    }
}
