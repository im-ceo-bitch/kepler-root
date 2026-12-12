import SwiftUI
import UIKit
import AVFoundation

/// Ethereum Mainnet transfers share the same isolated signer and durable publication journal.
/// Unsupported networks remain read-only previews.
struct WalletSendFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var transfers: WalletUSDTTransferStore
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var access: WalletAccess
    @EnvironmentObject private var chat: SpyderChatStore
    @EnvironmentObject private var chains: WalletChainStore
    @EnvironmentObject private var assets: WalletPublicAssetsStore
    @EnvironmentObject private var addressBook: WalletAddressBookStore
    @State private var selected: SpyderChain = .ethereum
    @State private var evmAsset: WalletEVMAsset = .eth
    @State private var evmQuote: WalletEVMQuote?
    @State private var quoteLoading = false
    @State private var quoteError: String?
    @State private var quoteGeneration = UUID()
    @State private var quoteTask: Task<Void, Never>?
    @State private var recipient = ""
    @State private var amount = ""
    @State private var reviewing = false
    @State private var confirmUSDT = false
    @State private var confirmManual = false
    @State private var showQR = false
    @State private var qrError: String?
    @State private var approvedWalletID: String?
    @State private var submitted: WalletUSDTTransferRecord?
    // A single approval attempt may have an uncertain network outcome. Never offer an immediate retry.
    @State private var sendAttempted = false
    @State private var submissionPending = false
    @State private var pageVisible = false
    @State private var showAddressBook = false
    @State private var showSaveRecipient = false
    let preselected: SpyderChain?
    let chatRecipient: SpyderChatRecipient?

    init(preselected: SpyderChain? = nil, preselectedAsset: WalletEVMAsset = .eth) {
        self.preselected = preselected
        self.chatRecipient = nil
        _selected = State(initialValue: preselected ?? .ethereum)
        _evmAsset = State(initialValue: preselected == .ethereum ? preselectedAsset : .eth)
    }
    init(chatRecipient: SpyderChatRecipient) { self.preselected = .ethereum; self.chatRecipient = chatRecipient }

    private var recipientContextValid: Bool {
        guard let context = chatRecipient else { return true }
        guard access.unlocked, chat.activePersonaID == context.ownerID,
              context.payment.isValid(), selected == .ethereum, evmAsset == context.payment.asset.evmAsset,
              normalizedRecipient == context.payment.address else { return false }
        return SpyderPaymentEnvelope.recipient(in: chat.messageByPeer[context.peerID] ?? [],
            peer: context.peerID, owner: context.ownerID, asset: context.payment.asset) == context.payment
    }

    private var canSendUSDT: Bool {
        guard let context = chatRecipient, context.payment.asset == .usdtEthereum,
              selected == .ethereum, evmAsset == .usdt, approvedWalletID == access.activeWalletID,
              let quote = evmQuote, quote.matches(sender: chains.address(for: .ethereum) ?? "",
                recipient: normalizedRecipient, amount: amount.replacingOccurrences(of: ",", with: "."), asset: .usdt),
              recipientContextValid, !suspiciousRecipient, submitted == nil, !sendAttempted else { return false }
        return WalletEthereumSignature.verifyOwnership(context.payment, requester: context.ownerID,
            receiver: context.peerID, server: chat.serverAddress)
    }

    private var canSendManual: Bool {
        chatRecipient == nil && selected == .ethereum && access.financialServiceReady && access.unlocked &&
        approvedWalletID == access.activeWalletID && recipientValid && !suspiciousRecipient &&
        submitted == nil && !sendAttempted && evmQuote?.matches(sender: chains.address(for: .ethereum) ?? "",
            recipient: normalizedRecipient, amount: amount.replacingOccurrences(of: ",", with: "."), asset: evmAsset) == true
    }
    private var canSend: Bool { canSendUSDT || canSendManual }

    private var primaryButtonTitle: String {
        if transfers.busy || submissionPending { return "Подтверждение и отправка…" }
        if submitted != nil { return chatRecipient == nil ? "Готово" : "Вернуться в чат" }
        if sendAttempted { return "Готово" }
        if quoteLoading { return "Проверка сети…" }
        if reviewing && transfers.refreshing && canSend { return "Проверяется история…" }
        if reviewing {
            guard canSend else { return "Изменить реквизиты" }
            switch evmAsset {
            case .eth: return "Подтвердить и отправить ETH"
            case .usdt: return "Подтвердить и отправить USDT"
            case .usdc: return "Подтвердить и отправить USDC"
            }
        }
        return "Проверить реквизиты"
    }

    private var normalizedRecipient: String { recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var parsedAmount: Decimal? {
        let raw = amount.replacingOccurrences(of: ",", with: ".")
        guard raw.range(of: "^[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil,
              let value = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        let decimals = raw.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        let allowed = selected == .ethereum ? evmAsset.decimals : selected == .solana ? 9 : 8
        return decimals <= allowed ? value : nil
    }
    private var suspiciousRecipient: Bool {
        addressBook.walletID == access.activeWalletID && WalletAddressValidator.resemblesSavedAddress(normalizedRecipient, saved: addressBook.entries.filter { $0.chain == selected }.map(\.address), chain: selected)
    }
    private var recipientValid: Bool { WalletAddressValidator.check(normalizedRecipient, for: selected) == .valid }
    private var validToReview: Bool {
        guard access.unlocked, recipientContextValid, recipientValid, !suspiciousRecipient,
              let sender = chains.address(for: selected),
              WalletAddressValidator.check(sender, for: selected) == .valid,
              !WalletAddressValidator.sameAddress(normalizedRecipient, sender, for: selected),
              let entered = parsedAmount else { return false }
        // Ethereum preflight uses fresh, exact RPC balances. Cached display balances are not authority.
        if selected == .ethereum { return (try? WalletEVMUnits.baseUnits(amount, decimals: evmAsset.decimals)) != nil }
        return assets.balances[selected].map { entered <= $0 } ?? false
    }

    private func clearQuote() {
        if transfers.busy { transfers.cancelAuthorization() }
        confirmUSDT = false
        confirmManual = false
        quoteTask?.cancel(); quoteTask = nil
        quoteGeneration = UUID()
        evmQuote = nil
        quoteLoading = false
        quoteError = nil
        reviewing = false
        approvedWalletID = nil
    }

    private func prepareReview() {
        guard pageVisible, validToReview, !sendAttempted, !quoteLoading else { return }
        guard selected == .ethereum else {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { reviewing = true }
            return
        }
        guard let sender = chains.address(for: .ethereum) else {
            quoteError = "Не удалось получить адрес Ethereum. Разблокируйте кошелёк."
            return
        }
        let currentGeneration = UUID()
        quoteGeneration = currentGeneration
        quoteLoading = true
        quoteError = nil
        let to = normalizedRecipient
        let entered = amount.replacingOccurrences(of: ",", with: ".")
        let asset = evmAsset
        let walletID = access.activeWalletID
        quoteTask = Task {
            defer { if quoteGeneration == currentGeneration { quoteLoading = false; quoteTask = nil } }
            do {
                let prepared = try await WalletEVMPreflightClient().quote(
                    sender: sender, recipient: to, amount: entered, asset: asset)
                guard !Task.isCancelled, pageVisible, access.unlocked, quoteGeneration == currentGeneration, recipientContextValid, access.activeWalletID == walletID,
                      chains.address(for: .ethereum)?.caseInsensitiveCompare(sender) == .orderedSame else { return }
                evmQuote = prepared
                approvedWalletID = walletID
                reviewing = true
                UISelectionFeedbackGenerator().selectionChanged()
            } catch {
                guard !Task.isCancelled, quoteGeneration == currentGeneration else { return }
                quoteError = error.localizedDescription
                evmQuote = nil
                reviewing = false
            }
            if quoteGeneration == currentGeneration { quoteLoading = false }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 5) {
                        Capsule().fill(WalletTheme.accent).frame(height: 3)
                        Capsule().fill(reviewing ? WalletTheme.accent : WalletTheme.divider).frame(height: 3)
                    }.accessibilityHidden(true)
                    Label(LocalizedStringKey(reviewing ? "Проверка реквизитов" : (chatRecipient == nil ? "Подготовить перевод" : "Перевод в чате")), systemImage: reviewing ? "checkmark.shield" : "arrow.up.right")
                        .font(.title2.weight(.semibold))
                    Text(LocalizedStringKey(chatRecipient == nil ? "ETH, USDT и USDC в Ethereum Mainnet: проверьте адрес, сумму и максимальную комиссию. BTC, SOL и SPL доступны через выбор сети на главной." : "Отправка USDT доступна только с подтверждёнными реквизитами собеседника."))
                        .font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    Label(submitted != nil ? "Результат перевода" : (sendAttempted ? "Результат попытки" : (reviewing ? "Шаг 2 из 2 · Проверка" : "Шаг 1 из 2 · Реквизиты")),
                          systemImage: reviewing ? "checkmark.circle" : "1.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WalletTheme.secondary)
                        .accessibilityAddTraits(.isHeader)
                    if !reviewing && submitted == nil && !sendAttempted {
                    WalletCard {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Актив и сеть").font(.system(size: 14, weight: .semibold))
                            if let context = chatRecipient {
                                Text(context.payment.asset.ticker + " · " + context.payment.asset.network)
                                    .font(.headline)
                            } else {
                            Picker("Актив", selection: $selected) {
                                ForEach([SpyderChain.ethereum]) { chain in
                                    Label(chain.name + " · " + chain.ticker, systemImage: chain.symbol).tag(chain)
                                }
                            }
                            .pickerStyle(.menu)
                            .onChange(of: selected) { _, _ in
                                clearQuote(); evmAsset = chatRecipient?.payment.asset.evmAsset ?? .eth; amount = ""
                            }
                            if selected == .ethereum {
                                Picker("Актив Ethereum", selection: $evmAsset) {
                                    ForEach(WalletEVMAsset.allCases) { asset in
                                        Text(asset.rawValue).tag(asset)
                                    }
                                }
                                .pickerStyle(.menu)
                                .onChange(of: evmAsset) { _, _ in clearQuote(); amount = "" }
                                Text(evmAsset == .eth ? "Нативная монета Ethereum Mainnet" : "ERC-20 · сеть Ethereum Mainnet")
                                    .font(.caption).foregroundStyle(WalletTheme.secondary)
                            }
                            }
                        }
                    }
                    VStack(spacing: 10) {
                            Text("Сумма \(selected == .ethereum ? evmAsset.rawValue : selected.ticker)").font(.system(size: 14, weight: .semibold))
                            TextField("0.00", text: $amount)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.center)
                                .font(.system(.largeTitle, design: .default, weight: .semibold)).monospacedDigit()
                                .onChange(of: amount) { _, _ in clearQuote() }
                            Text("Баланс: " + ((selected == .ethereum && evmAsset != .eth
                                ? assets.stablecoins[evmAsset.rawValue] : assets.balances[selected]).map {
                                WalletPublicAssetsStore.formatted($0) + " " +
                                (selected == .ethereum ? evmAsset.rawValue : selected.ticker)
                            } ?? "нет данных"))
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                                .privacySensitive()
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 22).modifier(SpyderCardSurface())
                    WalletCard {
                        VStack(alignment: .leading, spacing: 12) {
                            if let context = chatRecipient {
                                Text("Получатель").font(.system(size: 14, weight: .semibold))
                                Text(context.name).font(.headline)
                                Text(context.handle).font(.subheadline).foregroundStyle(WalletTheme.secondary)
                                DisclosureGroup("Адрес из защищённого чата") {
                                    Text(normalizedRecipient).font(.footnote.monospaced()).textSelection(.enabled)
                                }
                                if !recipientContextValid {
                                    Text("Реквизиты изменились, истекли или личность переключена. Запроси их заново в чате.")
                                        .font(.footnote).foregroundStyle(.red)
                                }
                            } else {
                            Text("Адрес получателя").font(.system(size: 14, weight: .semibold))
                            TextField("Вставить адрес", text: $recipient)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textContentType(.none)
                                .font(.system(size: 14, design: .monospaced))
                                .onChange(of: recipient) { _, _ in clearQuote() }
                            #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
                            if selected == .ethereum && SpyderPayCameraScanner.supported {
                                Button { requestQR() } label: {
                                    Label("Сканировать QR", systemImage: "qrcode.viewfinder").frame(minHeight: 44)
                                }.buttonStyle(.plain)
                            }
                            #endif
                            if let qrError { Text(qrError).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                            let recipientActions = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                            recipientActions {
                                Button {
                                    if let text = UIPasteboard.general.string { recipient = text }
                                } label: { Label("Вставить", systemImage: "doc.on.clipboard")
                                    .frame(minHeight: 44).contentShape(Rectangle()) }
                                .accessibilityHint("Вставить адрес получателя из буфера обмена")
                                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                                Button { showAddressBook = true } label: {
                                    Label("Получатели", systemImage: "person.crop.rectangle.stack")
                                        .frame(minHeight: 44).contentShape(Rectangle())
                                }
                                if recipientValid {
                                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                                    Button { showSaveRecipient = true } label: {
                                        Label("Сохранить", systemImage: "bookmark")
                                            .frame(minHeight: 44).contentShape(Rectangle())
                                    }
                                    .accessibilityHint("Сохранить проверенный адрес в адресную книгу")
                                }
                            }
                            .font(.footnote)
                            .buttonStyle(.plain)
                            if suspiciousRecipient {
                                Text("Recipient resembles a saved address but is not identical. Recheck the complete address.").font(.footnote).foregroundStyle(.red)
                            }
                            if !recipient.isEmpty && !recipientValid {
                                if case .invalid(let detail) = WalletAddressValidator.check(recipient, for: selected) {
                                    Label(detail, systemImage: "exclamationmark.triangle")
                                        .font(.footnote).foregroundStyle(.orange)
                                }
                            }
                            }
                        }
                    }
                    }
                    if reviewing {
                        WalletCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 12) {
                                    Label("Итоговая проверка", systemImage: "checkmark.shield")
                                        .font(.system(size: 17, weight: .semibold))
                                    Spacer(minLength: 8)
                                    if submitted == nil && !transfers.busy && !sendAttempted {
                                        Button("Изменить") { clearQuote() }
                                            .font(.subheadline.weight(.semibold))
                                            .frame(minHeight: 44)
                                    }
                                }
                                Text("Сеть: \(selected.name)")
                                Text("Сумма: \(amount) \(selected == .ethereum ? evmAsset.rawValue : selected.ticker)")
                                    .font(.system(size: 20, weight: .medium))
                                Text(normalizedRecipient)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                Divider()
                                if let quote = evmQuote, selected == .ethereum {
                                    Label("Проверено по Ethereum Mainnet", systemImage: "checkmark.shield")
                                        .font(.subheadline).foregroundStyle(.green)
                                    Text("Макс. комиссия: \(quote.maxFeeETH) ETH")
                                    DisclosureGroup("Технические сведения о сети") {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text("Gas limit: \(quote.gasLimit) · nonce: \(quote.nonce)")
                                            Text("Провайдер: \(quote.provider)")
                                        }
                                        .font(.caption.monospaced())
                                        .foregroundStyle(WalletTheme.secondary)
                                        .padding(.top, 6)
                                    }
                                    Text("Комиссия приблизительная: сеть может изменить её до включения транзакции в блок.")
                                        .font(.caption).foregroundStyle(WalletTheme.secondary)
                                } else {
                                    Label("Сетевая комиссия не рассчитана", systemImage: "exclamationmark.shield")
                                        .font(.footnote).foregroundStyle(.orange)
                                }
                                if !sendAttempted {
                                Label(LocalizedStringKey(canSend
                                    ? "После системной авторизации подписанная транзакция будет передана в Ethereum. Отменить её нельзя; комиссия оплачивается в ETH."
                                    : "Это предпросмотр. Отправка выбранного актива здесь недоступна."),
                                    systemImage: canSend ? "exclamationmark.shield" : "info.circle")
                                    .font(.footnote)
                                    .foregroundStyle(canSend ? Color.orange : WalletTheme.secondary)
                                }
                                if selected == .ethereum {
                                    Text("Адрес проверен по формату и EIP-55 для смешанного регистра. Перед отправкой всё равно сверяйте его с получателем.")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                    if let submitted {
                        WalletCard {
                            if submitted.isStandalone {
                                WalletDirectTransferStatusView(record: transfers.records.first(where: { $0.id == submitted.id }) ?? submitted)
                            } else {
                                SpyderTransferStatusView(transfer: SpyderTransferEnvelope(requestID: submitted.requestID,
                                    txHash: submitted.txHash, intent: submitted.intent, submittedAt: submitted.submittedAt, binding: submitted.binding, authorizationSignature: submitted.authorizationSignature))
                            }
                        }
                        Text("Попытка сохранена. Статус проверяется по хешу; повторная отправка автоматически не выполняется.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if sendAttempted && submitted == nil && !submissionPending {
                        Label("Результат отправки неизвестен. Не повторяйте перевод: сначала проверьте историю и сеть Ethereum.", systemImage: "exclamationmark.shield")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let error = transfers.error {
                        DisclosureGroup("Причина сбоя") {
                            Text(error).font(.footnote).textSelection(.enabled)
                        }.font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                    if let quoteError {
                        Label(quoteError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                    if !reviewing && submitted == nil && !sendAttempted {
                        if normalizedRecipient.isEmpty {
                            Label("Введите публичный адрес получателя.", systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        } else if !recipientValid {
                            Label("Адрес не соответствует выбранной сети.", systemImage: "exclamationmark.circle")
                                .font(.footnote).foregroundStyle(.orange)
                        } else if parsedAmount == nil {
                            Label("Введите сумму больше нуля в допустимом формате.", systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        } else if !validToReview {
                            Label("Проверка недоступна: проверьте баланс и актуальность реквизитов.", systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        }
                    }
                    Label("Никогда не вставляйте сюда seed-фразу или приватный ключ. Нужен только публичный адрес получателя.", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                .foregroundStyle(WalletTheme.ink)
                .padding(WalletTheme.pageInset)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                Button {
                    if submitted != nil || sendAttempted { dismiss() }
                    else if !reviewing { prepareReview() }
                    else if transfers.refreshing && canSend { return }
                    else if canSendUSDT { confirmUSDT = true }
                    else if canSendManual { confirmManual = true }
                    else { clearQuote() }
                } label: {
                    Label(LocalizedStringKey(primaryButtonTitle), systemImage: reviewing ? "lock.shield" : "arrow.right")
                        .spyderPrimaryButton()
                }
                .buttonStyle(.plain)
                .disabled(transfers.busy || submissionPending || (submitted == nil && !sendAttempted && !reviewing && (!validToReview || quoteLoading)))
                .disabled(reviewing && canSend && transfers.refreshing)
                .accessibilityHint(sendAttempted ? "Закрыть проверку и просмотреть историю переводов" : (reviewing && canSend ? "Откроется отдельное подтверждение перед подписью перевода" : "Сохранённые средства не списываются без подтверждения"))
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(WalletTheme.canvas)
            }
            .background(WalletTheme.canvas.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() }.disabled(transfers.busy || submissionPending) } }
        }
        .interactiveDismissDisabled(transfers.busy || submissionPending)
        .onDisappear { pageVisible = false; quoteTask?.cancel(); transfers.cancelAuthorization() }
        .onAppear {
            pageVisible = true
            if let preselected { selected = preselected }
            if let context = chatRecipient {
                selected = .ethereum; evmAsset = context.payment.asset.evmAsset
                recipient = context.payment.address ?? ""
            }
        }
        .task {
            while !Task.isCancelled {
                if !sendAttempted {
                    if !recipientContextValid && (reviewing || quoteLoading) { clearQuote() }
                    if let quote = evmQuote, !quote.matches(sender: chains.address(for: .ethereum) ?? "",
                        recipient: normalizedRecipient, amount: amount.replacingOccurrences(of: ",", with: "."), asset: evmAsset) {
                        clearQuote()
                        quoteError = String(localized: "Расчёт комиссии устарел. Проверьте реквизиты заново.")
                        confirmUSDT = false
                        confirmManual = false
                    }
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
        .onChange(of: access.unlocked) { _, unlocked in
            if !unlocked && !sendAttempted { clearQuote() }
        }
        .onChange(of: access.activeWalletID) { _, _ in clearQuote() }
        .onChange(of: chat.activePersonaID) { _, _ in if chatRecipient != nil { clearQuote() } }
        .confirmationDialog("Отправить USDT в Ethereum?", isPresented: $confirmUSDT, titleVisibility: .visible) {
            Button("Подтвердить через Face ID / код") { sendUSDT() }
        } message: {
            Text("\(amount) USDT → \(chatRecipient?.name ?? "")\n\(normalizedRecipient)\nМаксимальная комиссия: \(evmQuote?.maxFeeETH ?? "") ETH")
        }
        .confirmationDialog("Отправить в Ethereum Mainnet?", isPresented: $confirmManual, titleVisibility: .visible) {
            Button("Подтвердить через Face ID / код") { sendManual() }
        } message: {
            Text("\(amount) \(evmAsset.rawValue) → \(normalizedRecipient)\nМаксимальная комиссия: \(evmQuote?.maxFeeETH ?? "") ETH")
        }
        #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
        .sheet(isPresented: $showQR) {
            NavigationStack {
                SpyderPayCameraScanner(onToken: { value in
                    if selected == .ethereum && chatRecipient == nil && !sendAttempted {
                        recipient = value
                        qrError = nil
                    }
                    showQR = false
                }, onFailure: {
                    qrError = "Камера недоступна. Вставьте адрес вручную."
                    showQR = false
                }, accept: { WalletEthereumRecipientQR.address($0) })
                .navigationTitle("Адрес Ethereum")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showQR = false } } }
            }.spyderNativeSheetChrome()
        }
        #endif
        .sheet(isPresented: $showAddressBook) {
            NavigationStack {
            WalletAddressBookView(onSelect: { entry in
                selected = entry.chain
                clearQuote()
                evmAsset = .eth
                recipient = entry.address
                amount = ""
            })
            }.spyderNativeSheetChrome()
        }
        .sheet(isPresented: $showSaveRecipient) {
            WalletAddressBookAddView(chain: selected, address: normalizedRecipient).spyderNativeSheetChrome()
        }
    }
    #if canImport(VisionKit) && os(iOS) && !targetEnvironment(macCatalyst)
    private func requestQR() {
        qrError = nil
        Task {
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: granted = true
            case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: .video)
            default: granted = false
            }
            guard pageVisible, selected == .ethereum, chatRecipient == nil, !reviewing else { return }
            if granted { showQR = true }
            else { qrError = "Разрешите доступ к камере в настройках или вставьте адрес вручную." }
        }
    }
    #endif

    private func sendManual() {
        guard canSendManual, !transfers.busy, !transfers.refreshing, let quote = evmQuote,
              let sender = chains.address(for: .ethereum) else { return }
        submit(quote: quote, sender: sender, recipient: nil, server: "")
    }

    private func sendUSDT() {
        guard canSendUSDT, !transfers.busy, !sendAttempted, !transfers.refreshing, let quote = evmQuote, let recipient = chatRecipient,
              let sender = chains.address(for: .ethereum) else { return }
        submit(quote: quote, sender: sender, recipient: recipient, server: chat.serverAddress)
    }

    private func submit(quote: WalletEVMQuote, sender: String, recipient: SpyderChatRecipient?, server: String) {
        let walletID = access.activeWalletID
        do {
            let intent = try WalletEVMUnsignedIntent(quote: quote, expectedSender: sender)
            sendAttempted = true
            submissionPending = true
            Task {
                let result = await transfers.send(intent: intent, quote: quote, walletID: walletID,
                    recipient: recipient, server: server, authorize: {
                        pageVisible && scenePhase == .active && access.unlocked && access.financialServiceReady &&
                        access.activeWalletID == walletID && (recipient == nil || chat.serverAddress == server) &&
                        recipientContextValid && recipientValid && !suspiciousRecipient && selected == .ethereum &&
                        chains.address(for: .ethereum)?.caseInsensitiveCompare(sender) == .orderedSame &&
                        reviewing && evmQuote == quote && approvedWalletID == walletID
                    })
                submitted = result ?? transfers.records.first(where: { $0.walletID == walletID && $0.intent == intent && $0.isStandalone == (recipient == nil) && $0.stage != .prepared })
                submissionPending = false
                if submitted != nil {
                    if recipient != nil { await transfers.announce(chat: chat) }
                    await assets.refresh(addresses: chains.addresses)
                }
                // An unknown outcome is not permission to resubmit.
                // Keep the result screen available and require an independent status check.
            }
        } catch { quoteError = error.localizedDescription; reviewing = false }
    }

}
