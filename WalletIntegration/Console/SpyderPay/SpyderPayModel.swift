import Foundation
import SwiftUI
import CryptoKit
import AuthenticationServices
import Security
import LocalAuthentication
import SpyderPayKit

/// Only a non-secret, immutable payment reference is persisted. No access/refresh
/// tokens, card keys, seed phrases, or crypto account secrets are stored here.
enum SpyderPayPendingOperation: Codable, Sendable {
    case invoice(PaymentIntent)
    case transfer(TransferIntent)
    var payer:String {switch self {case .invoice(let p):return p.payer;case .transfer(let p):return p.source}}
    var idempotency:String {switch self {case .invoice(let p):return p.idempotency;case .transfer(let p):return p.idempotency}}
    var amount:Int64 {switch self {case .invoice(let p):return p.amount;case .transfer(let p):return p.amount}}
    func validate() throws {switch self {case .invoice(let p):try p.validate();case .transfer(let p):try p.validate()}}
}

struct SpyderPayPendingStore {
    let origin: URL
    private let service="com.spyder.wallet.pay.pending.v1"
    private func query(_ account:String) throws -> [String:Any] {
        guard UUID(uuidString:account) != nil else {throw WalletError.invalidInput}
        let key=Data(SHA256.hash(data:Data((origin.absoluteString+"|"+account.lowercased()).utf8))).lowerHex
        return [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,
                kSecAttrAccount as String:key,kSecAttrSynchronizable as String:false]
    }
    func load(_ account:String) throws -> SpyderPayPendingOperation? {
        var q=try query(account);q[kSecReturnData as String]=true;q[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?
        let status=SecItemCopyMatching(q as CFDictionary,&result)
        if status==errSecItemNotFound {return nil}
        guard status==errSecSuccess,let data=result as? Data,!data.isEmpty,data.count<=4096 else {throw WalletError.invalidResponse}
        let intent=try JSONDecoder().decode(SpyderPayPendingOperation.self,from:data)
        try intent.validate()
        guard intent.payer==account.lowercased() else {throw WalletError.mismatch}
        return intent
    }
    func save(_ intent:SpyderPayPendingOperation) throws {
        try intent.validate()
        var q=try query(intent.payer)
        q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        q[kSecAttrGeneric as String]=Data(intent.idempotency.utf8)
        q[kSecValueData as String]=try JSONEncoder().encode(intent)
        // SecItemAdd enforces uniqueness across concurrent windows/processes. No
        // replace/upsert: an existing unresolved intent must not be overwritten.
        guard SecItemAdd(q as CFDictionary,nil)==errSecSuccess else {throw WalletError.mismatch}
        guard let stored=try load(intent.payer),stored.idempotency==intent.idempotency else {throw WalletError.invalidResponse}
    }
    func remove(_ intent:SpyderPayPendingOperation) throws {
        guard let current=try load(intent.payer),current.idempotency==intent.idempotency else {throw WalletError.mismatch}
        var q=try query(intent.payer);q[kSecAttrGeneric as String]=Data(intent.idempotency.utf8)
        // Match the exact immutable operation, not a new entry on the same account.
        guard SecItemDelete(q as CFDictionary)==errSecSuccess else {throw WalletError.invalidResponse}
    }
}

@MainActor
final class SpyderPayModel: ObservableObject {
    enum Page: String, CaseIterable {case home, payment, transfer, history, card, profile}
    let configuration=SpyderPayConfiguration.load()
    private var vault=SpyderPayTokenVault()
    private let browser=SpyderPayBrowser()
    private let reader=SpyderPayCardReader()
    private var api:WalletAPI?
    private var job:Task<Void,Never>?
    @Published private(set) var incomingPayLink: String?
    @Published private(set) var merchantMode = false
    @Published private(set) var businessDirectory: SandboxBusinessDirectory?
    @Published private(set) var businessOrder: SandboxBusinessOrder?
    @Published private(set) var businessReport: SandboxBusinessReport?
    @Published private(set) var businessEvents: [SandboxBusinessEvents.Event] = []
    @Published private(set) var businessDesk: String?
    @Published private(set) var businessPending: SpyderPayBusinessOperation?
    @Published private(set) var businessStorageBlocked = true
    @Published private(set) var businessRefund: SandboxBusinessRefund?
    private var businessCursor: Int64 = 0
    private var businessStore: SpyderPayBusinessStore? {
        guard let configuration, let bankIdentity else { return nil }
        return SpyderPayBusinessStore(origin: configuration.origin, identity: bankIdentity)
    }
    var businessCanMutate: Bool { merchantMode && connected && health == .compatible && !busy && !businessStorageBlocked && businessPending == nil }
    @Published private(set) var busy=false
    @Published private(set) var connected=false
    @Published private(set) var health: SpyderPayHealthState = .unchecked
    @Published private(set) var lastHealthCheck: Date?
    @Published private(set) var testSlot: SpyderPayTestSlot = .a
    @Published private(set) var slots = SpyderPayTestSlots()
    @Published private(set) var sessionGeneration = UUID()
    private var forceLogin = false
    @Published private(set) var notice:String?
    @Published private(set) var accounts:[Account]=[]
    @Published private(set) var accountsFresh=false
    @Published private(set) var selectedID:String?
    @Published private(set) var financialHistory = SpyderPayFinancialSnapshot()
    @Published private(set) var historyReceipt: Receipt?
    private var receiptIndex: SpyderPayReceiptIndex? {
        guard let configuration, let bankIdentity else { return nil }
        return SpyderPayReceiptIndex(origin: configuration.origin, identity: bankIdentity)
    }
    @Published private(set) var activity:ActivityPage?
    @Published private(set) var cards:[RegisteredCard]=[]
    @Published private(set) var cardsLoaded=false
    @Published private(set) var bankDirectory: SandboxBankCardDirectory?
    @Published private(set) var bankDirectoryUnavailable = false
    @Published private(set) var bankBalances: [String: Int64] = [:]
    @Published private(set) var movement: SandboxMovementActivity?
    @Published private(set) var bankOperation: SpyderPayBankOperation?
    @Published private(set) var bankStorageBlocked = true
    private var bankIdentity: String?
    private var bankStore: SpyderPayBankStore? {
        guard let configuration, let bankIdentity else { return nil }
        return SpyderPayBankStore(origin: configuration.origin, identity: bankIdentity)
    }
    @Published private(set) var serviceCatalog: SandboxServiceCatalog?
    @Published private(set) var serviceAccounts: [SandboxServiceAccount] = []
    @Published private(set) var serviceOffers: [SandboxRecurringOffer] = []
    @Published private(set) var serviceOfferAccount: String?
    @Published private(set) var serviceMandates: [SandboxMandate] = []
    @Published private(set) var serviceHistory: SandboxRecurringHistory?
    @Published private(set) var serviceHistoryID: String?
    @Published private(set) var serviceInvoice: SandboxInvoice?
    @Published private(set) var serviceReceipt: SandboxPaymentReceipt?
    @Published private(set) var serviceOperation: SpyderPayServiceOperation?
    @Published private(set) var serviceStorageBlocked = true
    private var serviceStore: SpyderPayServiceStore? {
        guard let configuration, let bankIdentity else { return nil }
        return SpyderPayServiceStore(origin: configuration.origin, identity: bankIdentity)
    }
    var bankBlocked: Bool { bankStorageBlocked || bankOperation != nil || serviceStorageBlocked || serviceOperation != nil }
    var canStartService: Bool { canStartBank && bankDirectory?.cards.isEmpty == false }

    var canStartBank: Bool { connected && health == .compatible && accountsFresh && !busy && !bankBlocked && !storageBlocked && !pendingElsewhere && pendingOperation == nil && bankDirectory != nil }

    @Published private(set) var preview:InvoicePreview?
    @Published private(set) var receipt:Receipt?
    @Published private(set) var pendingOperation:SpyderPayPendingOperation?
    @Published private(set) var transferReceipt:TransferResolution?
    var pending:PaymentIntent? {if case .invoice(let p)?=pendingOperation {return p};return nil}
    var pendingTransfer:TransferIntent? {if case .transfer(let p)?=pendingOperation {return p};return nil}
    @Published private(set) var pendingElsewhere=false
    @Published private(set) var storageBlocked=false
    @Published var page:Page = .home
    var selected:Account? {accounts.first(where:{$0.id==selectedID})}
    var paymentReady:Bool {
        guard connected,health == .compatible,accountsFresh,!busy,!storageBlocked,!pendingElsewhere,pendingOperation==nil,
              !bankBlocked,let a=selected,a.status=="active",let preview,a.balance>=preview.amount else {return false}
        return (try? preview.validate()) != nil
    }
    var configured:Bool {configuration != nil}
    var cardAvailable:Bool {SpyderPayCardReader.available(aid:configuration?.cardAID)}
    private var store:SpyderPayPendingStore? {configuration.map {SpyderPayPendingStore(origin:$0.origin)}}

    private func start(checkConnectedHealth: Bool = true, _ operation:@escaping @MainActor () async throws -> Void) {
        guard !busy else {return}
        busy=true;notice=nil
        job=Task { [weak self] in
            guard let self else {return}
            defer {if !Task.isCancelled {self.busy=false;self.job=nil}}
            do {
                if checkConnectedHealth && self.connected { try await self.verifyHealth() }
                try await operation()
            }
            catch is CancellationError {return}
            catch {
                guard !Task.isCancelled else {return}
                if (error as? WalletError) == .http(401) {
                    await self.clearSession()
                    guard !Task.isCancelled else {return}
                    self.notice="Сессия завершена. Войдите снова; неопределённые платежи сохраняются для проверки."
                } else if self.businessPending != nil {
                    self.notice="Исходный бизнес-запрос сохранён. Не создавайте новый возврат; проверьте исходную операцию."
                } else if self.serviceOperation != nil {
                    self.notice="Платёж или согласие сохранены. Проверьте исходный запрос, не повторяйте списание."
                } else if self.bankOperation != nil {
                    self.notice="Банковская операция сохранена. Проверьте исходное состояние; не повторяйте списание."
                } else if self.pendingOperation != nil {
                    self.notice="Результат платежа не подтверждён. Не повторяйте оплату: проверьте состояние исходного счёта."
                } else {self.notice=self.message(error)}
                self.accountsFresh = false; self.bankBalances = [:]
            }
        }
    }
    private func message(_ error:Error)->String {
        if let web=error as? ASWebAuthenticationSessionError,web.code == .canceledLogin {return "Вход отменён. Операция не отправлена."}
        if let w=error as? WalletError {
            switch w {
            case .http(403):return "Доступ отклонён. Проверьте статус счёта, идентификацию и подтверждение MFA."
            case .http(404):return "Счёт или операция не найдены либо недоступны."
            case .http(409):return "Операция недоступна: проверьте срок счёта, баланс и ограничения."
            case .http(422):return "Данные операции не прошли проверку."
            case .http(429):return "Слишком много запросов. Попробуйте позже."
            case .mismatch,.invalidResponse:return "Ответ не соответствует ожидаемым данным. Операция остановлена."
            case .unsupportedCard:return "Карта не поддерживает проверенный протокол SpyderPay."
            default:return "Запрос не выполнен. Проверьте подключение и повторите проверку."
            }
        }
        return "Не удалось выполнить запрос. Проверьте подключение или войдите снова."
    }
    private func verifyHealth() async throws {
        guard let configuration else { throw WalletError.invalidInput }
        health = .checking
        do {
            _ = try await SandboxHealth.check(origin: configuration.origin)
            try Task.checkCancellation()
            health = .compatible; lastHealthCheck = Date()
        } catch {
            try Task.checkCancellation()
            accountsFresh = false; bankDirectory = nil; bankBalances = [:]; movement = nil; bankDirectoryUnavailable = true; clearServiceLists(); businessDirectory=nil; businessOrder=nil; businessReport=nil; businessEvents=[]; businessDesk=nil; businessCursor=0
            if error is DecodingError || (error as? WalletError) == .invalidResponse || (error as? WalletError) == .invalidInput || (error as? WalletError) == .http(404) {
                health = .incompatible
            } else { health = .unavailable }
            lastHealthCheck = Date()
            throw error
        }
    }
    func checkServer() { start(checkConnectedHealth: false) { [self] in try await verifyHealth() } }
    func switchTestSlot(_ slot: SpyderPayTestSlot) {
        guard !busy, slot != testSlot else { return }
        lock(); testSlot = slot; forceLogin = true; page = .profile
    }
    private func requireAPI() throws -> WalletAPI {
        guard let api,connected,health == .compatible else {throw WalletError.http(401)}
        try Task.checkCancellation();return api
    }
    private func clearSession() async {
        resetBankSession();financialHistory = .init();historyReceipt = nil;let old=vault;vault=SpyderPayTokenVault();sessionGeneration=UUID();forceLogin=true;api=nil;connected=false;accounts=[];accountsFresh=false;selectedID=nil;activity=nil;preview=nil;receipt=nil;cards=[];cardsLoaded=false;bankDirectory=nil;bankDirectoryUnavailable=false;pendingOperation=nil;transferReceipt=nil;pendingElsewhere=false;storageBlocked=false;page = .home;await old.set(nil)
    }
    /// Called when Wallet locks or leaves its foreground. Existing on-device
    /// crypto authentication is never bypassed for payment or web login.
    func lock() {
        job?.cancel();job=nil;browser.cancel();reader.cancel();busy=false;resetBankSession();financialHistory = .init();historyReceipt = nil
        sessionGeneration=UUID();forceLogin=true;health = .unchecked;lastHealthCheck=nil
        api=nil;connected=false;accounts=[];accountsFresh=false;selectedID=nil;activity=nil;preview=nil;receipt=nil;cards=[];cardsLoaded=false;bankDirectory=nil;bankDirectoryUnavailable=false;pendingOperation=nil;transferReceipt=nil;pendingElsewhere=false;storageBlocked=false;notice=nil;page = .home
        // No long-lived credentials survive a lock. A new model gets its own vault.
        let old=vault;vault=SpyderPayTokenVault()
        Task {await old.set(nil)}
    }
    func login() {
        guard !connected else { return }
        start { [self] in
            guard let configuration else {throw WalletError.invalidInput}
            if UserDefaults.standard.bool(forKey: "spyder.pay.deviceAuth.v1") {
                let context = LAContext()
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Spider Pay / Открыть Spider Pay") else { return }
                try Task.checkCancellation()
            }
            try await verifyHealth()
            let v=vault
            let t=try await browser.authorize(configuration,fresh:false,previous:nil,chooseUser:forceLogin || slots.bindings[testSlot] != nil)
            try Task.checkCancellation()
            let claims=try PayAccessClaims.inspect(t,config:configuration)
            let fingerprint=Data(SHA256.hash(data:Data((claims.iss+"|"+claims.sub).utf8))).lowerHex
            guard slots.accepts(fingerprint,for:testSlot) else { notice="Этот пользователь уже связан с другим тестовым профилем или не соответствует выбранному профилю."; forceLogin=true; return }
            await v.set(t,expires:claims.exp)
            try Task.checkCancellation()
            let client=try WalletAPI(origin:configuration.origin,token:{try await v.read()})
            let result:[Account]
            let role: String
            let directory: SandboxBusinessDirectory?
            do {
                role=try await client.sandboxSessionRole()
                guard testSlot.accepts(role:role) else { throw WalletError.http(403) }
                if role == "merchant" { directory=try await client.sandboxBusinessDirectory(); result=[] }
                else { directory=nil; result=try await client.accounts() }
                try Task.checkCancellation()
            }
            catch {if !Task.isCancelled {await clearSession()};throw error}
            guard slots.bind(fingerprint,to:testSlot) else { await clearSession(); throw WalletError.mismatch }
            forceLogin=false;sessionGeneration=UUID();if incomingPayLink != nil && role == "customer" { page = .payment } else if page == .profile { page = .home }
            api=client;connected=true;accounts=result;accountsFresh=true;bankIdentity=fingerprint
            if role == "merchant" {
                merchantMode=true; businessDirectory=directory; page = .profile; accountsFresh=false
                guard let businessStore else { throw WalletError.invalidResponse }
                businessPending=try businessStore.load(); businessStorageBlocked=false
                return
            }
            try restoreBankOperation(); try restoreServiceOperation()
            selectedID=result.first(where:{$0.status=="active"})?.id ?? result.first?.id
            try loadPending()
            try await refreshActivity(client)
            try await refreshBankDirectory(client)
        }
    }
    private func stepUp() async throws {
        guard let configuration else {throw WalletError.invalidInput}
        let v=vault
        let previous=try await v.read()
        let t=try await browser.authorize(configuration,fresh:true,previous:previous)
        try Task.checkCancellation();let claims=try PayAccessClaims.inspect(t,config:configuration);await v.set(t,expires:claims.exp);try Task.checkCancellation()
    }
    private func loadPending() throws {
        pendingOperation=nil;pendingElsewhere=false;storageBlocked=false
        guard let store else {storageBlocked=true;return}
        do {
            for account in accounts {
                if let saved=try store.load(account.id) {
                    if account.id==selectedID {pendingOperation=saved} else {pendingElsewhere=true}
                }
            }
        } catch {storageBlocked=true;throw error}
    }
    private func refreshActivity(_ client:WalletAPI) async throws {
        activity=nil
        guard let selectedID else {return}
        let result=try await client.activity(account:selectedID)
        try Task.checkCancellation();activity=result
    }
    private func refreshBankDirectory(_ client: WalletAPI) async throws {
        bankDirectory = nil; bankBalances = [:]; movement = nil; bankDirectoryUnavailable = false
        do {
            let directory = try await client.bankCards()
            try Task.checkCancellation(); bankDirectory = directory
            for card in directory.cards {
                do { let result = try await client.sandboxCardBalance(card.id); try Task.checkCancellation(); bankBalances[card.id] = result.balance }
                catch { try Task.checkCancellation(); if (error as? WalletError) == .http(401) { throw error } }
            }
            do { let result = try await client.sandboxMovementActivity(); try Task.checkCancellation(); movement = result }
            catch { try Task.checkCancellation(); if (error as? WalletError) == .http(401) { throw error } }

        } catch {
            try Task.checkCancellation()
            if (error as? WalletError) == .http(401) { throw error }
            bankDirectoryUnavailable = true
        }
    }
    private func reload(_ client:WalletAPI) async throws {
        accountsFresh=false;bankDirectory=nil;bankBalances=[:];movement=nil;bankDirectoryUnavailable=false
        let result=try await client.accounts();try Task.checkCancellation();accounts=result;accountsFresh=true
        if !accounts.contains(where:{$0.id==selectedID}) {selectedID=accounts.first(where:{$0.status=="active"})?.id ?? accounts.first?.id}
        try loadPending();try await refreshActivity(client);try await refreshBankDirectory(client)
    }
    func refresh() { if merchantMode { loadBusiness(); return }; start { [self] in try await reload(requireAPI()) }}
    func select(_ account:String) {
        guard accounts.contains(where:{$0.id==account}),account != selectedID else {return}
        start { [self] in
            selectedID=account;sessionGeneration=UUID();preview=nil;receipt=nil;transferReceipt=nil;activity=nil
            try loadPending();try await refreshActivity(requireAPI())
        }
    }
    func open(_ target:Page) {
        guard !busy else {return}
        if merchantMode { page = .profile; return }
        page=target;notice=nil
        if target == .card && connected {refresh()}
        if target == .history && connected {loadFinancialHistory()}
        if target == .payment && connected { loadServices() }
    }
    func previewQR(_ qr:String) {
        guard pendingOperation==nil,!pendingElsewhere,!storageBlocked else {return}
        start { [self] in
            preview=nil;receipt=nil
            let r=try await requireAPI().preview(qr:qr.trimmingCharacters(in:.whitespacesAndNewlines))
            try Task.checkCancellation();preview=r
        }
    }
    func clearPreview() {guard !busy else {return};preview=nil;receipt=nil;notice=nil}
    func pay() {
        guard paymentReady,let selected,let preview else {return}
        start { [self] in
            let client=try requireAPI(),intent=try PaymentIntent(preview:preview,payer:selected.id)
            let approval=try await client.challenge(intent);try Task.checkCancellation()
            try await stepUp()
            let confirmed=try await client.confirm(approval);try Task.checkCancellation()
            guard let store else {throw WalletError.invalidInput}
            // Durable intent is established BEFORE issuing the monetary POST. If
            // the request times out or the app is killed, it cannot be silently retried.
            do {try store.save(.invoice(intent))} catch {storageBlocked=true;try? loadPending();storageBlocked=true;throw error}
            pendingOperation = .invoice(intent)
            let _=try await client.pay(intent,confirmed:confirmed)
            try Task.checkCancellation()
            let resolved=try await client.resolve(intent);try Task.checkCancellation()
            try finishResolution(resolved,intent:intent,store:store)
            try await reload(client)
        }
    }
    private func finishResolution(_ result:PaymentResolution,intent:PaymentIntent,store:SpyderPayPendingStore) throws {
        try result.validate(intent)
        switch result.state {
        case "committed":
            receipt=result.receipt;try store.remove(.invoice(intent));pendingOperation=nil;preview=nil;page = .payment
            notice="Сервер подтвердил проводку. Только тестовые UZS."
        case "not_paid_final":
            try store.remove(.invoice(intent));pendingOperation=nil;preview=nil;receipt=nil
            notice="Сервер подтвердил, что списания по этому счёту не было."
        default:notice="Результат пока не определён. Не создавайте повторный платёж."
        }
    }
    func recover() {
        guard let intent=pending,let store else {return}
        start { [self] in
            let client=try requireAPI()
            let result=try await client.resolve(intent);try Task.checkCancellation()
            try finishResolution(result,intent:intent,store:store)
            try await reload(client)
        }
    }
    var canTransfer:Bool {
        connected && health == .compatible && accountsFresh && !busy && !bankBlocked && !storageBlocked && !pendingElsewhere && pendingOperation==nil && selected?.status=="active"
    }
    func transfer(target:String,amount:Int64) {
        guard canTransfer,let selected,selected.balance>=amount else {return}
        start { [self] in
            let client=try requireAPI(),intent=try TransferIntent(source:selected.id,target:target,amount:amount)
            let challenge=try await client.transferChallenge(intent);try Task.checkCancellation()
            try await stepUp()
            let confirmed=try await client.confirmTransfer(challenge,intent:intent);try Task.checkCancellation()
            guard let store else {throw WalletError.invalidInput}
            do {try store.save(.transfer(intent))} catch {storageBlocked=true;try? loadPending();storageBlocked=true;throw error}
            pendingOperation = .transfer(intent)
            _=try await client.transfer(intent,confirmed:confirmed);try Task.checkCancellation()
            let result=try await client.resolveTransfer(intent);try Task.checkCancellation()
            try finishTransfer(result,intent:intent,store:store)
            try await reload(client)
        }
    }
    private func finishTransfer(_ result:TransferResolution,intent:TransferIntent,store:SpyderPayPendingStore) throws {
        try result.validate(intent)
        if result.state=="committed" || result.state=="cancelled" {
            transferReceipt=result;try store.remove(.transfer(intent));pendingOperation=nil;page = .transfer
            notice=result.state=="committed" ? "Сервер подтвердил перевод. Только тестовые UZS." : "Исходный перевод отменён сервером. Поздний запрос не сможет списать деньги."
        } else {notice="Результат перевода пока не определён. Не создавайте повторный перевод."}
    }
    func recoverTransfer(cancel:Bool=false) {
        guard let intent=pendingTransfer,let store else {return}
        start { [self] in
            let client=try requireAPI(),result=try await client.resolveTransfer(intent,cancel:cancel);try Task.checkCancellation()
            try finishTransfer(result,intent:intent,store:store);try await reload(client)
        }
    }
    func clearTransferReceipt() {guard !busy else {return};transferReceipt=nil;notice=nil}
    /// Sources are independently bounded. A partial result is explicitly marked.
    func loadFinancialHistory() {
        guard connected, !busy else { return }
        historyReceipt = nil; financialHistory = .init()
        start { [self] in
            let client = try requireAPI()
            var result = SpyderPayFinancialSnapshot()
            func recordFailure(_ error: Error, _ source: SpyderPayFinancialEntry.Source) throws {
                try Task.checkCancellation()
                if (error as? WalletError) == .http(401) { throw error }
                result.unavailable.insert(source)
            }
            do {
                let owned = try await client.accounts()
                if owned.count > 10 { result.truncated.insert(.wallet) }
                for account in owned.prefix(10) {
                    do {
                        let p = try await client.activity(account: account.id)
                        result.entries += p.activity.map { .ledger($0, account: account.id) }
                        if p.has_more { result.truncated.insert(.wallet) }
                    } catch { try recordFailure(error, .wallet) }
                }
            } catch { try recordFailure(error, .wallet) }
            do {
                let p = try await client.sandboxMovementActivity()
                result.entries += p.operations.map { .movement($0) }
                if p.operations.count == 50 { result.truncated.insert(.p2p) }
            } catch { try recordFailure(error, .p2p) }
            do {
                let list = try await client.sandboxMandates().mandates
                if list.count > 10 { result.truncated.insert(.autopay) }
                for mandate in list.sorted(by: { $0.created > $1.created }).prefix(10) {
                    do {
                        let history = try await client.sandboxMandateHistory(mandate)
                        result.entries += history.runs.map { .recurring($0, mandate: mandate) }
                        if history.runs.count == 100 { result.truncated.insert(.autopay) }
                    } catch { try recordFailure(error, .autopay) }
                }
            } catch { try recordFailure(error, .autopay) }
            do {
                guard let receiptIndex else { throw WalletError.invalidResponse }
                var refs = try receiptIndex.load()
                if let current = serviceOperation?.checkout, current.state == "paid", !refs.contains(where: { $0.id == current.id }) { refs.insert(current, at: 0) }
                if refs.count > 30 { result.truncated.insert(.checkout) }
                for ref in refs.prefix(30) {
                    do {
                        let receipt = try await client.sandboxPaymentReceipt(ref)
                        let row = SpyderPayFinancialEntry.checkout(receipt)
                        result.entries.append(row); result.receipts[row.id] = receipt
                    } catch { try recordFailure(error, .checkout) }
                }
            } catch { try recordFailure(error, .checkout) }
            try Task.checkCancellation()
            result.entries = SpyderPayFinancialEntry.sorted(result.entries)
            result.loadedAt = Date(); financialHistory = result
        }
    }
    func loadHistoryReceipt(_ entry: SpyderPayFinancialEntry) {
        guard entry.source == .wallet, let invoice = entry.invoice, let account = entry.account,
              financialHistory.entries.contains(entry) else { return }
        historyReceipt = nil
        start { [self] in
            let r = try await requireAPI().receipt(invoice: invoice, payer: account)
            guard r.payment_journal == entry.reference, entry.amount < 0, r.amount == -entry.amount else { throw WalletError.mismatch }
            try Task.checkCancellation(); historyReceipt = r
        }
    }
    func clearHistoryReceipt() { historyReceipt = nil }

    func loadReceipt(_ invoice:String) {
        guard let selectedID else {return}
        start { [self] in
            let r=try await requireAPI().receipt(invoice:invoice,payer:selectedID)
            try Task.checkCancellation();receipt=r;page = .payment
        }
    }
    func loadCards() {
        start { [self] in
            cards=[];cardsLoaded=false
            let result=try await requireAPI().cards();try Task.checkCancellation()
            cards=result.cards;cardsLoaded=true
        }
    }
    func revoke(_ card:String) {
        start { [self] in
            let client=try requireAPI();try await stepUp()
            _=try await client.revokeCard(card);try Task.checkCancellation()
            let result=try await client.cards();try Task.checkCancellation()
            cards=result.cards;cardsLoaded=true;notice="Сервер подтвердил отзыв тестовой карты."
        }
    }
    func enrollCard() {
        guard cardAvailable,let aid=configuration?.cardAID else {return}
        start { [self] in
            let client=try requireAPI();try await stepUp()
            let proof=try await reader.run(aid:aid) { [weak self] channel in
                guard let self else {throw CancellationError()}
                return try await self.enrollment(channel)
            }
            try Task.checkCancellation()
            guard proof.state=="enrolled",proof.hardware_attested==false else {throw WalletError.invalidResponse}
            let result=try await client.cards();try Task.checkCancellation()
            cards=result.cards;cardsLoaded=true;notice="Владение картой подтверждено. Аппаратная аттестация не выполнена; карта не разрешает списания."
        }
    }
    func enrollment(_ channel:any CardChannel) async throws -> CardProof {
        // Caller must obtain a foreground, AID-verified, connected NFC tag after
        // explicit user consent and fresh MFA. This cannot move money.
        let client=try requireAPI(),pub=try await CardProtocol.publicKey(on:channel)
        try Task.checkCancellation()
        let challenge=try await client.enroll(publicKey:pub)
        try Task.checkCancellation()
        let sig=try await CardProtocol.sign(challenge,expected:.enroll(publicKey:pub),on:channel)
        try Task.checkCancellation()
        return try await client.proof(challenge,signature:sig)
    }
}

// Virtual bank is a separate server ledger. No local debit, credit or settlement.
extension SpyderPayModel {
    private func resetBankSession() {
        incomingPayLink=nil; merchantMode=false; businessDirectory=nil; businessOrder=nil; businessReport=nil; businessEvents=[]; businessDesk=nil; businessCursor=0; businessPending=nil; businessStorageBlocked=true; businessRefund=nil
        bankIdentity = nil; bankOperation = nil; bankStorageBlocked = true; bankBalances = [:]; movement = nil
        serviceOperation = nil; serviceStorageBlocked = true; serviceReceipt = nil; serviceInvoice = nil; clearServiceLists()
    }
    private func restoreBankOperation() throws {
        bankStorageBlocked = true
        guard let bankStore else { throw WalletError.invalidInput }
        bankOperation = try bankStore.load(); bankStorageBlocked = false
    }
    private func saveBank(_ record: SpyderPayBankOperation, initial: Bool = false) throws {
        try Task.checkCancellation()
        guard let bankStore else { throw WalletError.invalidInput }
        do { try bankStore.save(record, initial: initial); bankOperation = record }
        catch { bankStorageBlocked = true; throw error }
    }
    func restoreBankStorage() {
        start { [self] in _ = try requireAPI(); try restoreBankOperation(); try restoreServiceOperation(); try await reload(requireAPI()) }
    }
    func beginBankLink(_ fixture: String) {
        guard canStartBank, bankDirectory?.available.contains(where: { $0.fixture == fixture }) == true else { return }
        beginBank(SpyderPayBankOperation(kind: .link, fixture: fixture))
    }
    func beginBankMovement(kind: SpyderPayBankOperation.Kind, card: String, target: String, amount: Int64) {
        guard canStartBank, kind != .link, (1...1_000_000).contains(amount), bankDirectory?.cards.contains(where: { $0.id == card }) == true,
              let targetID = UUID(uuidString: target)?.uuidString.lowercased(), let balance = bankBalances[card] else { return }
        if kind == .p2p { guard targetID != card, balance >= amount + (amount * 50 + 9999) / 10000 else { return } }
        else { guard let account = selected, account.id == targetID, account.status == "active", kind == .deposit ? balance >= amount : account.balance >= amount else { return } }
        beginBank(SpyderPayBankOperation(kind: kind, card: card, target: targetID, amount: amount))
    }
    private func beginBank(_ record: SpyderPayBankOperation) {
        start { [self] in
            let client = try requireAPI()
            if record.kind == .link { try await stepUp() }
            try saveBank(record, initial: true)
            try await prepareBank(record, client: client)
        }
    }
    private func prepareBank(_ original: SpyderPayBankOperation, client: WalletAPI) async throws {
        var record = original
        switch record.kind {
        case .link:
            guard record.challenge == nil, let fixture = record.fixture else { throw WalletError.mismatch }
            record.challenge = try await client.beginBankCardLink(fixture: fixture, requestID: record.requestID)
        case .p2p:
            guard record.p2p == nil, let card = record.card, let target = record.target, let amount = record.amount else { throw WalletError.mismatch }
            record.p2p = try await client.prepareSandboxP2P(source: card, target: target, amount: amount, requestID: record.requestID)
        case .deposit, .withdrawal:
            guard record.funding == nil, let card = record.card, let target = record.target, let amount = record.amount else { throw WalletError.mismatch }
            record.funding = try await client.prepareSandboxFunding(card: card, account: target, direction: record.kind.rawValue, amount: amount, requestID: record.requestID)
        }
        try saveBank(record)
        if record.terminal { try await reload(client) }
    }
    func requestBankOTP() {
        guard !bankStorageBlocked, let current = bankOperation, !current.terminal, !current.submitted, current.kind != .link, current.challenge == nil,
              let card = current.card, let ref = current.p2p?.id ?? current.funding?.id, let operation = UUID(uuidString: ref), let total = current.p2p?.total ?? current.funding?.amount,
              current.p2p?.state == "pending" || current.funding?.state == "pending" else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp()
            var record = current
            record.challenge = try await client.beginBankCardAuthentication(card: card, amount: total, operation: operation, requestID: record.authRequestID)
            try saveBank(record)
        }
    }
    func confirmBankOTP(_ code: String) {
        guard !bankStorageBlocked, let current = bankOperation, let challenge = current.challenge, challenge.state == "pending", !current.terminal, !current.submitted,
              code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp()
            var record = current
            record.challenge = try await client.confirmBankCard(challenge, code: code)
            try saveBank(record)
            if record.terminal { try await reload(client) }
        }
    }
    func executeBankMovement() {
        guard !bankStorageBlocked, let current = bankOperation, current.canExecute, let challenge = current.challenge else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp()
            var record = current
            // This write precedes the monetary POST. A timeout can only be resolved by status/cancel.
            record.submitted = true; try saveBank(record); accountsFresh = false; bankBalances = [:]
            if let quote = record.p2p { record.p2p = try await client.executeSandboxP2P(quote, challenge: challenge) }
            else if let quote = record.funding { record.funding = try await client.confirmSandboxFunding(quote, challenge: challenge) }
            else { throw WalletError.mismatch }
            try saveBank(record); try await reload(client)
        }
    }
    func recoverBank() {
        guard !bankStorageBlocked, let current = bankOperation else { return }
        start { [self] in
            let client = try requireAPI(); var record = current
            if let quote = record.p2p { record.p2p = try await client.sandboxP2PStatus(quote) }
            else if let quote = record.funding { record.funding = try await client.sandboxFundingStatus(quote) }
            else if record.kind == .link, let challenge = record.challenge { record.challenge = try await client.bankCardChallengeStatus(challenge) }
            else {
                // Explicit recovery of preparation only, same UUID; never repeat execute/confirm.
                if record.kind == .link { try await stepUp() }
                try await prepareBank(record, client: client); return
            }
            try saveBank(record)
            if record.kind != .link, !record.terminal, !record.submitted, let challenge = record.challenge {
                record.challenge = try await client.bankCardChallengeStatus(challenge); try saveBank(record)
            }
            try await reload(client)
        }
    }
    func cancelBank() {
        guard !bankStorageBlocked, let current = bankOperation, current.canCancel else { return }
        start { [self] in
            let client = try requireAPI(); var record = current
            if let quote = record.p2p { record.p2p = try await client.cancelSandboxP2P(quote) }
            else if let quote = record.funding { record.funding = try await client.cancelSandboxFunding(quote) }
            else if let challenge = record.challenge { record.challenge = try await client.cancelBankCardChallenge(challenge) }
            else { throw WalletError.mismatch }
            try saveBank(record); try await reload(client)
        }
    }
    func dismissBankResult() {
        guard !busy, !bankStorageBlocked, let record = bankOperation, record.terminal, let bankStore else { return }
        do { try bankStore.remove(record); bankOperation = nil }
        catch { bankStorageBlocked = true; notice = message(error) }
    }
    func manageBankCard(_ card: String, revoke: Bool) {
        guard canStartBank, bankDirectory?.cards.contains(where: { $0.id == card }) == true else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp()
            if revoke { _ = try await client.revokeBankCard(card) } else { _ = try await client.setPrimaryBankCard(card) }
            try await reload(client)
        }
    }
    private func clearServiceLists() {
        serviceCatalog = nil; serviceAccounts = []; serviceOffers = []; serviceOfferAccount = nil
        serviceMandates = []; serviceHistory = nil; serviceHistoryID = nil
    }
    private func restoreServiceOperation() throws {
        serviceStorageBlocked = true
        guard let serviceStore else { throw WalletError.invalidInput }
        serviceOperation = try serviceStore.load(); serviceStorageBlocked = false
    }
    private func saveService(_ record: SpyderPayServiceOperation, initial: Bool = false) throws {
        try Task.checkCancellation()
        guard let serviceStore else { throw WalletError.invalidInput }
        do { try serviceStore.save(record, initial: initial); serviceOperation = record }
        catch { serviceStorageBlocked = true; throw error }
    }
    private func refreshServices(_ client: WalletAPI) async throws {
        clearServiceLists()
        let catalog = try await client.sandboxServiceCatalog(); try Task.checkCancellation(); serviceCatalog = catalog
        let accounts = try await client.sandboxServiceAccounts(); try Task.checkCancellation(); serviceAccounts = accounts.accounts
        let mandates = try await client.sandboxMandates(); try Task.checkCancellation(); serviceMandates = mandates.mandates
    }
    func loadServices() {
        start { [self] in
            let client = try requireAPI(); try await reload(client); try await refreshServices(client)
        }
    }
    func inspectService(_ id: String) {
        guard serviceAccounts.contains(where: { $0.id == id }) else { return }
        start { [self] in
            let client = try requireAPI(); serviceOffers = []; serviceOfferAccount = nil
            let account = try await client.sandboxServiceAccount(id); try Task.checkCancellation()
            serviceAccounts = serviceAccounts.map { $0.id == id ? account : $0 }
            let offers = try await client.sandboxServiceOffers(account); try Task.checkCancellation()
            serviceOffers = offers.offers; serviceOfferAccount = id
        }
    }
    func toggleServiceTemplate(_ id: String) {
        guard let account = serviceAccounts.first(where: { $0.id == id }) else { return }
        start { [self] in
            let updated = try await requireAPI().saveSandboxService(account, saved: !account.saved); try Task.checkCancellation()
            serviceAccounts = serviceAccounts.map { $0.id == id ? updated : $0 }
        }
    }
    func acceptIncomingPayLink(_ raw: String) {
        guard !busy, !merchantMode, SpyderPaySandboxLink.invoiceID(raw) != nil else { return }
        incomingPayLink=raw; page = .payment
    }
    func inspectIncomingPayLink() {
        guard connected, !busy, !bankBlocked, let raw=incomingPayLink else { return }
        incomingPayLink=nil; previewServiceLink(raw)
    }
    func discardIncomingPayLink() { incomingPayLink=nil }
    func previewServiceLink(_ raw: String) {
        guard !bankBlocked, let id = SpyderPaySandboxLink.invoiceID(raw) else { return }
        start { [self] in
            serviceInvoice = nil; serviceReceipt = nil
            let invoice = try await requireAPI().previewSandboxInvoice(id); try Task.checkCancellation(); serviceInvoice = invoice
        }
    }
    func clearServiceInvoice() { guard !busy else { return }; serviceInvoice = nil }
    func beginServicePayment(accountID: String?, card: String, amount: Int64) {
        guard canStartService, bankDirectory?.cards.contains(where: { $0.id == card }) == true, (1...1_000_000).contains(amount), let balance = bankBalances[card], balance >= amount else { return }
        if let accountID {
            guard let account = serviceAccounts.first(where: { $0.id == accountID }), account.debt >= amount else { return }
            beginService(SpyderPayServiceOperation(card: card, amount: amount, account: account))
        } else if let invoice = serviceInvoice, invoice.amount == amount {
            beginService(SpyderPayServiceOperation(card: card, amount: amount, invoice: invoice))
        }
    }
    func beginServiceMandate(offer: SandboxRecurringOffer, card: String, firstDue: Date, ends: Date, maxRuns: Int64) {
        let now = Date().timeIntervalSince1970, first = firstDue.timeIntervalSince1970, end = ends.timeIntervalSince1970
        guard canStartService, serviceOffers.contains(where: { $0.id == offer.id && $0.amount == offer.amount }), bankDirectory?.cards.contains(where: { $0.id == card }) == true,
              first >= now + 120, first <= now + 30 * 86400, end >= first, end <= now + 365 * 86400, (1...24).contains(maxRuns) else { return }
        beginService(SpyderPayServiceOperation(card: card, amount: offer.amount, offer: offer, firstDue: Int64(first), ends: Int64(end), maxRuns: maxRuns))
    }
    private func beginService(_ record: SpyderPayServiceOperation) {
        start { [self] in
            let client = try requireAPI(); try saveService(record, initial: true); serviceInvoice = nil; serviceReceipt = nil
            try await prepareService(record, client: client)
        }
    }
    private func prepareService(_ original: SpyderPayServiceOperation, client: WalletAPI) async throws {
        var record = original
        guard record.operationID == nil, !record.submitted else { throw WalletError.mismatch }
        if let offer = record.offer, let first = record.firstDue, let ends = record.ends, let max = record.maxRuns {
            record.mandate = try await client.prepareSandboxMandate(offer: offer, card: record.card, firstDue: first, ends: ends, maxRuns: max, requestID: record.requestID)
        } else {
            if record.invoice == nil, let account = record.account {
                record.invoice = try await client.sandboxServiceInvoice(account, amount: record.amount, requestID: record.invoiceRequestID)
                try saveService(record)
            }
            guard let invoice = record.invoice else { throw WalletError.mismatch }
            record.checkout = try await client.prepareSandboxCheckout(invoice: invoice, card: record.card, requestID: record.requestID)
        }
        try saveService(record)
    }
    func requestServiceOTP() {
        guard !serviceStorageBlocked, let current = serviceOperation, !current.terminal, !current.submitted, current.challenge == nil, let ref = current.operationID, let operation = UUID(uuidString: ref) else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp(); var record = current
            record.challenge = try await client.beginBankCardAuthentication(card: record.card, amount: record.amount, operation: operation, requestID: record.authRequestID)
            try saveService(record)
        }
    }
    func confirmServiceOTP(_ code: String) {
        guard !serviceStorageBlocked, let current = serviceOperation, !current.terminal, !current.submitted, let challenge = current.challenge, challenge.state == "pending", code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp(); var record = current
            record.challenge = try await client.confirmBankCard(challenge, code: code); try saveService(record)
        }
    }
    func executeService() {
        guard !serviceStorageBlocked, let current = serviceOperation, current.canExecute, let challenge = current.challenge else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp(); var record = current
            record.submitted = true; try saveService(record); accountsFresh = false; bankBalances = [:]
            if let checkout = record.checkout { record.checkout = try await client.executeSandboxCheckout(checkout, challenge: challenge) }
            else if let mandate = record.mandate { record.mandate = try await client.approveSandboxMandate(mandate, challenge: challenge) }
            else { throw WalletError.mismatch }
            try saveService(record); try await refreshServiceResult(record, client: client)
        }
    }
    private func refreshServiceResult(_ record: SpyderPayServiceOperation, client: WalletAPI) async throws {
        if let checkout = record.checkout, record.paid {
            let receipt = try await client.sandboxPaymentReceipt(checkout); try Task.checkCancellation(); serviceReceipt = receipt
        }
        try await reload(client); try await refreshServices(client)
    }
    func recoverService() {
        guard !serviceStorageBlocked, let current = serviceOperation else { return }
        start { [self] in
            let client = try requireAPI(); var record = current
            if let checkout = record.checkout { record.checkout = try await client.sandboxCheckoutStatus(checkout) }
            else if let mandate = record.mandate { record.mandate = try await client.sandboxMandateStatus(mandate) }
            else { try await prepareService(record, client: client); return }
            try saveService(record)
            if !record.terminal, !record.submitted, let challenge = record.challenge {
                record.challenge = try await client.bankCardChallengeStatus(challenge); try saveService(record)
            }
            try await refreshServiceResult(record, client: client)
        }
    }
    func cancelService() {
        guard !serviceStorageBlocked, let current = serviceOperation, !current.terminal, current.operationID != nil else { return }
        start { [self] in
            let client = try requireAPI(); var record = current
            if let checkout = record.checkout { record.checkout = try await client.cancelSandboxCheckout(checkout) }
            else if let mandate = record.mandate {
                // A lost approval may already be active. Cancellation is an explicit consent revocation.
                record.mandate = try await client.cancelSandboxMandate(mandate)
            }
            try saveService(record); try await refreshServiceResult(record, client: client)
        }
    }
    func dismissService() {
        guard !busy, !serviceStorageBlocked, let record = serviceOperation, record.terminal, let serviceStore else { return }
        // Keep paid checkout recoverable until the official receipt was fetched.
        guard !record.paid || serviceReceipt?.checkout.id == record.checkout?.id else { return }
        do {
            if record.paid {
                guard let receipt = serviceReceipt, let receiptIndex else { throw WalletError.invalidResponse }
                try receiptIndex.save(receipt.checkout)
            }
            try serviceStore.remove(record); serviceOperation = nil; serviceReceipt = nil
        }
        catch { serviceStorageBlocked = true; notice = "Не удалось сохранить ссылку на чек или завершить восстановление. Исходная операция остаётся защищённой; проверьте хранилище." }
    }
    enum MandateAction { case pause, resume, cancel }
    func changeMandate(_ id: String, action: MandateAction) {
        guard !bankBlocked, let mandate = serviceMandates.first(where: { $0.id == id }) else { return }
        start { [self] in
            let client = try requireAPI(); try await stepUp()
            let updated: SandboxMandate
            switch action {
            case .pause: updated = try await client.pauseSandboxMandate(mandate)
            case .resume: updated = try await client.resumeSandboxMandate(mandate)
            case .cancel: updated = try await client.cancelSandboxMandate(mandate)
            }
            try Task.checkCancellation(); serviceMandates = serviceMandates.map { $0.id == id ? updated : $0 }
            serviceHistory = nil; serviceHistoryID = nil
        }
    }
    func loadMandateHistory(_ id: String) {
        guard let mandate = serviceMandates.first(where: { $0.id == id }) else { return }
        start { [self] in
            serviceHistory = nil; serviceHistoryID = nil
            let result = try await requireAPI().sandboxMandateHistory(mandate); try Task.checkCancellation(); serviceHistory = result; serviceHistoryID = id
        }
    }

}


extension SpyderPayModel {
    func loadBusiness() {
        guard merchantMode else { return }
        start { [self] in
            let result=try await requireAPI().sandboxBusinessDirectory();try Task.checkCancellation();businessDirectory=result
        }
    }
    func selectBusinessDesk(_ desk: String, more: Bool = false) {
        guard merchantMode, !busy, businessDirectory?.stores.contains(where:{$0.desks.contains(where:{$0.id == desk})}) == true else { return }
        start { [self] in
            let client=try requireAPI()
            if !more || businessDesk != desk { businessEvents=[];businessCursor=0;businessOrder=nil;businessReport=nil;businessDesk=desk }
            let report=try await client.sandboxBusinessReport(desk:desk)
            let events=try await client.sandboxBusinessEvents(desk:desk,after:businessCursor)
            try Task.checkCancellation();businessReport=report;businessEvents += events.events;businessCursor=events.next_cursor
        }
    }
    func inspectBusinessOrder(desk:String, order:String) {
        guard merchantMode else { return }
        start { [self] in
            businessOrder=nil;businessRefund=nil
            let value=try await requireAPI().sandboxBusinessOrder(desk:desk,order:order);try Task.checkCancellation();businessOrder=value
        }
    }
    func createBusinessOrder(desk:String,amount:Int64,ttl:Int64) {
        guard businessCanMutate,businessDirectory?.stores.contains(where:{$0.desks.contains(where:{$0.id == desk && $0.active})}) == true else { return }
        let request=UUID()
        let op=SpyderPayBusinessOperation(kind:.order,request:request,desk:desk,order:request.uuidString.lowercased(),invoice:nil,amount:amount,ttl:ttl)
        beginBusiness(op)
    }
    func refundBusinessOrder(amount:Int64) {
        guard businessCanMutate,let order=businessOrder,order.state == "paid",(1...1_000_000).contains(amount),amount <= order.amount-order.refunded_total else { return }
        beginBusiness(.init(kind:.refund,request:UUID(),desk:order.desk_id,order:order.order_id,invoice:order.invoice_id,amount:amount,ttl:15))
    }
    private func beginBusiness(_ op:SpyderPayBusinessOperation) {
        guard businessCanMutate else { return }
        start { [self] in
            guard let businessStore else { throw WalletError.invalidResponse }
            let client=try requireAPI();try await stepUp();try Task.checkCancellation()
            if op.kind == .refund {
                let latest=try await client.sandboxBusinessOrder(desk:op.desk,order:op.order);try op.verify(latest)
                guard latest.state == "paid",op.amount <= latest.amount-latest.refunded_total else { throw WalletError.mismatch }
            }
            try Task.checkCancellation()
            do { try businessStore.save(op); businessPending=op }
            catch { businessStorageBlocked=true;throw error }
            try await dispatchBusiness(op,client:client,store:businessStore)
        }
    }
    private func dispatchBusiness(_ op:SpyderPayBusinessOperation,client:WalletAPI,store:SpyderPayBusinessStore) async throws {
        try op.validate();try Task.checkCancellation()
        if op.kind == .order {
            let result=try await client.sandboxBusinessOrder(desk:op.desk,order:op.order,amount:op.amount,ttl:op.ttl);try op.verify(result)
            try Task.checkCancellation();businessOrder=result;businessRefund=nil
        } else {
            guard let invoice=op.invoice else { throw WalletError.invalidInput }
            let result=try await client.sandboxMerchantRefund(invoice:invoice,requestID:op.request,amount:op.amount)
            try Task.checkCancellation();businessRefund=result
            let latest=try await client.sandboxBusinessOrder(desk:op.desk,order:op.order);try op.verify(latest)
            guard latest.refunded_total >= op.amount else { throw WalletError.mismatch }
            try Task.checkCancellation();businessOrder=latest
        }
        try store.remove(op);businessPending=nil;businessReport=nil
    }
    /// Read-only reconciliation for creation. Refund status alone cannot attribute a particular partial refund.
    func checkBusinessPending() {
        guard merchantMode,let op=businessPending else { return }
        start { [self] in
            let result=try await requireAPI().sandboxBusinessOrder(desk:op.desk,order:op.order);try op.verify(result);try Task.checkCancellation();businessOrder=result
            if op.kind == .order { guard let businessStore else { throw WalletError.invalidResponse };try businessStore.remove(op);businessPending=nil }
            else { notice="Статус счёта получен. Для подтверждения именно этого возврата требуется исходный ID запроса." }
        }
    }
    /// Explicit user action + fresh MFA, same persisted idempotent request, never automatic retry.
    func reconcileBusinessPending() {
        guard merchantMode,!businessStorageBlocked,let op=businessPending else { return }
        start { [self] in
            let client=try requireAPI();guard let businessStore else { throw WalletError.invalidResponse }
            try await stepUp();try await dispatchBusiness(op,client:client,store:businessStore)
        }
    }
    func cancelBusinessOrder() {
        guard businessCanMutate,let current=businessOrder,current.state == "pending" else { return }
        start { [self] in
            let client=try requireAPI();try await stepUp()
            let invoice=try await client.sandboxMerchantInvoice(current.invoice_id)
            guard invoice.amount == current.amount,invoice.state == "pending" else { throw WalletError.mismatch }
            try Task.checkCancellation();businessOrder=nil
            _=try await client.sandboxCancelMerchantInvoice(invoice)
            let latest=try await client.sandboxBusinessOrder(desk:current.desk_id,order:current.order_id)
            guard latest.invoice_id == current.invoice_id, latest.amount == current.amount, latest.state == "cancelled" else { throw WalletError.mismatch }
            try Task.checkCancellation();businessOrder=latest;businessReport=nil
        }
    }
}
