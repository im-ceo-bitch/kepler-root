import SwiftUI
import SpyderPayKit

@MainActor
struct SpyderPayFinancialView: View {
    @ObservedObject var model: SpyderPayModel
    @Environment(\.spyderPayLanguage) private var language
    @Environment(\.spyderPayAccent) private var accent
    @AppStorage("spyder.pay.privacyHidden") private var hidden = false
    @State private var source = "all"
    @State private var category = "all"
    @State private var period = "month"
    @State private var status = "all"
    @State private var query = ""
    @State private var selected: SpyderPayFinancialEntry?
    @State private var limit = 30
    private typealias Entry = SpyderPayFinancialEntry
    private func t(_ ru: String, _ uz: String, _ en: String) -> String { language.text(ru, uz, en) }
    private func money(_ value: Int64) -> String { hidden ? "•••• UZS" : value.formatted(.number.locale(language.locale)) + " UZS" }
    private func money(_ value: Decimal) -> String {
        if hidden { return "•••• UZS" }; let f = NumberFormatter(); f.locale = language.locale; f.numberStyle = .decimal; f.maximumFractionDigits = 0
        return (f.string(from: NSDecimalNumber(decimal: value)) ?? NSDecimalNumber(decimal: value).stringValue) + " UZS"
    }
    private func name(_ s: Entry.Source) -> String {
        switch s { case .wallet: return t("Кошелёк", "Hamyon", "Wallet"); case .p2p: return t("P2P", "P2P", "P2P"); case .checkout: return t("Карточные платежи", "Karta to‘lovlari", "Card payments"); case .autopay: return t("Автоплатежи", "Avtoto‘lovlar", "Autopay") }
    }
    private func name(_ c: Entry.Category) -> String {
        switch c {
        case .payment: return t("Платежи", "To‘lovlar", "Payments")
        case .transfer: return t("Переводы", "O‘tkazmalar", "Transfers")
        case .funding: return t("Пополнение", "To‘ldirish", "Funding")
        case .refund: return t("Возвраты", "Qaytarish", "Refunds")
        case .reserve: return t("Резерв", "Zaxira", "Reserve")
        case .mobile: return t("Мобильная связь", "Mobil aloqa", "Mobile")
        case .internet: return t("Интернет", "Internet", "Internet")
        case .electricity: return t("Электричество", "Elektr energiyasi", "Electricity")
        case .gas: return t("Газ", "Gaz", "Gas")
        case .water: return t("Вода", "Suv", "Water")
        case .government: return t("Госуслуги", "Davlat xizmatlari", "Public services")
        case .education: return t("Образование", "Ta’lim", "Education")
        case .other: return t("Прочее", "Boshqa", "Other")
        }
    }
    private func stateName(_ state: String) -> String {
        switch state {
        case "posted", "settled", "paid": return t("Подтверждено", "Tasdiqlangan", "Confirmed")
        case "pending": return t("Ожидается", "Kutilmoqda", "Pending")
        case "declined": return t("Отклонено", "Rad etilgan", "Declined")
        case "cancelled": return t("Отменено", "Bekor qilingan", "Cancelled")
        case "expired": return t("Истекло", "Muddati tugagan", "Expired")
        case "refunded": return t("Возвращено", "Qaytarilgan", "Refunded")
        default: return state
        }
    }
    private var filtered: [Entry] {
        let now = Date(), calendar = Calendar.current
        return model.financialHistory.entries.filter { e in
            if source != "all" && e.source.rawValue != source { return false }
            if category != "all" && e.category.rawValue != category { return false }
            if status == "confirmed" && !["posted", "settled", "paid"].contains(e.state) { return false }
            if status == "other" && ["posted", "settled", "paid"].contains(e.state) { return false }
            if period != "all" {
                guard let date = e.date, date <= now else { return false }
                if period == "month", !calendar.isDate(date, equalTo: now, toGranularity: .month) { return false }
                if period == "week", date < (calendar.date(byAdding: .day, value: -7, to: now) ?? now) { return false }
            }
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            let searchable = [name(e.category), name(e.source), stateName(e.state), e.reference, e.counterparty ?? "", e.account ?? "", e.invoice ?? "", hidden ? "" : String(e.amount)]
            return searchable.contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(t("Финансовые операции", "Moliyaviy amallar", "Financial activity")).font(.title3.bold())
                Spacer()
                Button { hidden.toggle() } label: { Image(systemName: hidden ? "eye.slash" : "eye").frame(width: 44, height: 44) }.accessibilityLabel(t("Скрыть или показать суммы", "Summalarni yashirish yoki ko‘rsatish", "Hide or show amounts"))
            }
            Text(t("Доступная история Sandbox, не полный банковский реестр. Чеки карт — только обнаруженные на этом устройстве. Пополнения и вывод могут быть представлены отдельными проводками.", "Sandbox tarixi to‘liq bank reyestri emas. Karta cheklari faqat shu qurilmada aniqlangan. To‘ldirish va yechish alohida yozuvlarda bo‘lishi mumkin.", "Available Sandbox history, not a complete bank ledger. Card receipts are limited to those discovered on this device. Funding may appear as separate postings.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
            Button { model.loadFinancialHistory() } label: { Label(t("Обновить историю", "Tarixni yangilash", "Refresh history"), systemImage: "arrow.clockwise") }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
            if let date = model.financialHistory.loadedAt {
                Text(t("Получено: ", "Yangilandi: ", "Fetched: ") + date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(WalletTheme.secondary)
                if !model.financialHistory.unavailable.isEmpty {
                    let unavailable: String = model.financialHistory.unavailable.map { name($0) }.sorted().joined(separator: ", ")
                    let warning: String = t("Недоступны или загружены частично: ", "Mavjud emas yoki qisman: ", "Unavailable or partial: ") + unavailable
                    Label(warning, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                if !model.financialHistory.truncated.isEmpty {
                    let truncated: String = model.financialHistory.truncated.map { name($0) }.sorted().joined(separator: ", ")
                    let warning: String = t("Ограничена глубина: ", "Tarix cheklangan: ", "History limited: ") + truncated
                    Text(verbatim: warning).font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                filters
                analytics
                if filtered.isEmpty { Text(t("Нет записей по выбранным условиям", "Tanlangan shartlarda yozuv yo‘q", "No matching records")).foregroundStyle(WalletTheme.secondary) }
                LazyVStack(spacing: 4) {
                    ForEach(filtered.prefix(limit)) { entry in
                        Button { model.clearHistoryReceipt(); selected = entry } label: { row(entry) }.buttonStyle(.plain)
                    }
                }
                if filtered.count > limit { Button(t("Показать ещё", "Yana ko‘rsatish", "Show more")) { limit += 30 }.buttonStyle(SpyderPayActionStyle(false)) }
            } else if !model.busy { Text(t("История ещё не получена", "Tarix hali olinmagan", "History has not been fetched")).foregroundStyle(WalletTheme.secondary) }
        }
        .sheet(item: $selected, onDismiss: { model.clearHistoryReceipt() }) { entry in detail(entry).spyderNativeSheetChrome() }
        .onChange(of: model.financialHistory.loadedAt) { _, _ in selected = nil; limit = 30 }
        .onChange(of: source) { _, _ in limit = 30 }
        .onChange(of: category) { _, _ in limit = 30 }
        .onChange(of: period) { _, _ in limit = 30 }
        .onChange(of: status) { _, _ in limit = 30 }
        .onChange(of: query) { _, _ in limit = 30 }
    }
    private var filters: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(t("Поиск операции", "Amalni qidirish", "Search transactions"), text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Picker(t("Период", "Davr", "Period"), selection: $period) {
                Text(t("7 дней", "7 kun", "7 days")).tag("week")
                Text(t("Месяц", "Oy", "Month")).tag("month")
                Text(t("Всё", "Hammasi", "All")).tag("all")
            }.pickerStyle(.segmented)
            Picker(t("Источник", "Manba", "Source"), selection: $source) {
                Text(t("Все источники", "Barcha manbalar", "All sources")).tag("all")
                ForEach(Entry.Source.allCases, id: \.rawValue) { Text(name($0)).tag($0.rawValue) }
            }
            Picker(t("Категория", "Toifa", "Category"), selection: $category) {
                Text(t("Все категории", "Barcha toifalar", "All categories")).tag("all")
                ForEach(Entry.Category.allCases, id: \.rawValue) { Text(name($0)).tag($0.rawValue) }
            }
            Picker(t("Статус", "Holat", "Status"), selection: $status) {
                Text(t("Все статусы", "Barcha holatlar", "All statuses")).tag("all")
                Text(t("Подтверждённые", "Tasdiqlangan", "Confirmed")).tag("confirmed")
                Text(t("Остальные", "Boshqalar", "Other")).tag("other")
            }
        }.padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 24))
    }
    private var analytics: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Расходы по выборке", "Tanlangan xarajatlar", "Expenses in selection")).font(.headline)
            Text(t("Кошелёк — валовые оплаты, без вычета возвратов. Карточные чеки — за вычетом подтверждённых возвратов. Автоплатежи — успешные списания. Переводы и резервы исключены. Итоги не суммируются между реестрами.", "Hamyon: yalpi to‘lovlar. Karta: tasdiqlangan qaytarishlar chegiriladi. Avtoto‘lov: muvaffaqiyatli yechimlar. O‘tkazma va zaxiralar kiritilmaydi. Reyestrlar qo‘shilmaydi.", "Wallet: gross payments before refunds. Card receipts: net of confirmed refunds. Autopay: successful debits. Transfers and reserves excluded. Ledgers are not combined.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            ForEach([Entry.Source.wallet, .checkout, .autopay], id: \.rawValue) { (source: Entry.Source) in
                analyticsSource(source)
            }
            if filtered.allSatisfy({ ($0.expense ?? 0) <= 0 }) { Text(t("Нет подтверждённых расходов в выборке", "Tasdiqlangan xarajat yo‘q", "No confirmed expenses in selection")).font(.caption).foregroundStyle(WalletTheme.secondary) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 28))
    }
    @ViewBuilder private func analyticsSource(_ source: Entry.Source) -> some View {
        let records: [Entry] = filtered.filter { $0.source == source }
        let totals: [Entry.Category: Decimal] = Entry.totals(records)
        let total: Decimal = totals.values.reduce(Decimal.zero, +)
        let categories: [Entry.Category] = totals.keys.sorted { $0.rawValue < $1.rawValue }
        if !totals.isEmpty {
            Text(name(source)).font(.subheadline.weight(.semibold))
            Text(money(total)).font(.title2.bold()).monospacedDigit()
            ForEach(categories, id: \.rawValue) { (category: Entry.Category) in
                analyticsCategory(category, value: totals[category] ?? .zero, total: total)
            }
        }
    }
    private func analyticsCategory(_ category: Entry.Category, value: Decimal, total: Decimal) -> some View {
        let ratio: Double = total > .zero ? NSDecimalNumber(decimal: value / total).doubleValue : 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name(category)).font(.caption)
                Spacer()
                Text(money(value)).font(.caption.monospacedDigit())
            }
            if !hidden { ProgressView(value: ratio).tint(accent.tint) }
        }
    }
    private func row(_ e: Entry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.amount < 0 ? "arrow.up.right" : "arrow.down.left").frame(width: 42, height: 42).background(WalletTheme.surface, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(name(e.category)).font(.subheadline.weight(.semibold))
                Text(name(e.source) + " · " + stateName(e.state)).font(.caption).foregroundStyle(WalletTheme.secondary)
                Text(e.date?.formatted(date: .abbreviated, time: .shortened) ?? t("Дата неизвестна", "Sana noma’lum", "Unknown date")).font(.caption2).foregroundStyle(WalletTheme.secondary)
            }
            Spacer(minLength: 4)
            Text(money(e.amount)).font(.subheadline.weight(.medium)).monospacedDigit().multilineTextAlignment(.trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary)
        }.frame(minHeight: 60).contentShape(Rectangle())
    }
    private func detail(_ e: Entry) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(money(e.amount)).font(.largeTitle.bold()).monospacedDigit()
                    Text(stateName(e.state)).font(.headline)
                    Text(name(e.source) + " · " + name(e.category)).foregroundStyle(WalletTheme.secondary)
                    Text(e.date?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                    Text(t("Операция: ", "Amal: ", "Operation: ") + e.reference).font(.footnote).textSelection(.enabled)
                    if let id = e.account { Text(t("Счёт/карта: ", "Hisob/karta: ", "Account/card: ") + id).font(.footnote).textSelection(.enabled) }
                    if let counterparty = e.counterparty { Text(t("Контрагент: ", "Kontragent: ", "Counterparty: ") + counterparty).font(.footnote).textSelection(.enabled) }
                    if let fee = e.fee { Text(t("Комиссия: ", "Komissiya: ", "Fee: ") + money(fee)) }
                    if let refunded = e.refunded { Text(t("Возвращено: ", "Qaytarilgan: ", "Refunded: ") + money(refunded)) }
                    if let r = model.financialHistory.receipts[e.id] {
                        Text(t("Нефискальный чек Sandbox", "Sandbox nofiskal cheki", "Sandbox non-fiscal receipt")).font(.headline)
                        Text(r.receipt_id).font(.footnote).textSelection(.enabled)
                        Text(stateName(r.invoice_state))
                        if !hidden { ShareLink(item: "Spyder Pay Sandbox · non-fiscal receipt \(r.receipt_id) · \(r.checkout.amount) UZS · \(r.checkout.merchant) · \(r.invoice_state) · refunded \(r.refunded_total) UZS") { Label(t("Поделиться чеком", "Chekni ulashish", "Share receipt"), systemImage: "square.and.arrow.up") } }
                    } else if e.source == .wallet, e.invoice != nil {
                        Button(t("Получить чек с сервера", "Serverdan chek olish", "Fetch receipt")) { model.loadHistoryReceipt(e) }.buttonStyle(SpyderPayActionStyle(false)).disabled(model.busy)
                        if let r = model.historyReceipt, r.payment_journal == e.reference {
                            Text(t("Тестовый чек", "Sinov cheki", "Test receipt")).font(.headline)
                            Text(r.id).font(.footnote).textSelection(.enabled)
                            Text(t("Получатель: ", "Qabul qiluvchi: ", "Recipient: ") + r.merchant_account).font(.footnote)
                            Text(stateName(r.state)); Text(t("Возвращено: ", "Qaytarilgan: ", "Refunded: ") + money(r.refunded_total ?? 0))
                            if !hidden { ShareLink(item: "Spyder Pay Sandbox · receipt \(r.id) · \(r.amount) UZS · \(r.merchant_account) · \(r.state) · refunded \(r.refunded_total ?? 0) UZS · journal \(r.payment_journal)") { Label(t("Поделиться чеком", "Chekni ulashish", "Share receipt"), systemImage: "square.and.arrow.up") } }
                        }
                    } else if !hidden, e.source == .p2p, e.state == "settled" {
                        ShareLink(item: "Spyder Pay Sandbox · P2P confirmation \(e.reference) · signed \(e.amount) UZS · \(e.state)") { Label(t("Поделиться подтверждением", "Tasdiqni ulashish", "Share confirmation"), systemImage: "square.and.arrow.up") }
                    }
                    if model.busy { ProgressView() }
                    if let notice = model.notice { Text(notice).font(.caption).foregroundStyle(WalletTheme.secondary) }
                    Text(t("Только виртуальные средства. Не банковский фискальный документ.", "Faqat virtual mablag‘lar. Fiskal hujjat emas.", "Virtual funds only. Not a fiscal bank document.")).font(.caption).foregroundStyle(WalletTheme.secondary)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.navigationTitle(t("Операция", "Amal", "Transaction")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("Закрыть", "Yopish", "Close")) { selected = nil } } }
        }
    }
}
