import SwiftUI
import UIKit

private enum SpyderChatClock {
    static func text(_ value: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return "" }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// Conversation is a financial contact context. Decorations never enter the message renderer.
struct ChatDetailView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.spyderChatSectionActive) private var sectionActive
    let contact: WalletContact
    let onBack: () -> Void
    let onAction: (WalletModal) -> Void
    let onOpenActivity: () -> Void
    var onOpenContact: () -> Void = {}
    var isVisible = true
    var externalPaymentRequest: Binding<Bool> = .constant(false)
    @State private var pageVisible = false
    @State private var draft = ""
    @State private var sending = false
    @State private var candidateDraft = SpyderMessengerDraftRetry()
    @State private var choosingPersona = false
    @State private var changingPersona = false
    @State private var showingPayment = false
    @State private var paymentRequest: SpyderPaymentEnvelope?
    @State private var paymentAsset = SpyderPaymentAsset.usdtEthereum
    @State private var showingSecurity = false
    @State private var showingSearch = false
    @State private var showingMediaComposer = false
    @State private var showingSPDShare = false
    @State private var spdRecipient: SpyderSPDChatAddress?
    @State private var mediaMessage: SpyderServerMessage?
    @State private var searchTarget: String?
    @State private var bottomFrame = CGRect.zero
    @State private var didInitialScroll = false
    @State private var loadedOnce = false
    @State private var localReactions: [String: String] = [:]
    @State private var messageFrames: [String: CGRect] = [:]
    @State private var viewport = CGRect.zero
    @State private var lastTypingAt = Date.distantPast
    @FocusState private var composerFocused: Bool

    private var allMessages: [SpyderServerMessage] { chat.messageByPeer[contact.id] ?? [] }
    private var messages: [SpyderServerMessage] { chat.usesCandidateEvents ? allMessages : allMessages.filter { !$0.verified || !($0.text.hasPrefix(SpyderChatReaction.prefix)) } }
    private var syncedReactions: [String: [String: String]] { SpyderChatReaction.state(allMessages) }
    @State private var sendingReaction = false
    private var peerAvatar: SpyderPersonaAvatar? { chat.contacts.first(where: { $0.id == contact.id })?.avatar }
    private var summary: SpyderConversationSummary? { chat.conversations.first(where: { $0.id == contact.id }) }
    private var cleanDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var draftFits: Bool { cleanDraft.count <= 2000 && cleanDraft.utf8.count <= 10000 }
    private var canSend: Bool { (!chat.usesCandidateEvents || chat.candidateReady) && chat.encryptionReady && !sending && !changingPersona && !cleanDraft.isEmpty && draftFits }
    private var reactionScope: String? { SpyderMessengerFolderStore.key(persona: chat.activePersonaID, server: chat.serverAddress) }
    private var atBottom: Bool { !bottomFrame.isEmpty && !viewport.isEmpty && bottomFrame.minY <= viewport.maxY + 60 && bottomFrame.maxY >= viewport.minY - 60 }
    private var readable: Bool { sectionActive && pageVisible && scenePhase == .active && isVisible && !showingPayment && !choosingPersona && !showingSecurity && !showingSearch && !showingMediaComposer && mediaMessage == nil && !showingSPDShare && spdRecipient == nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        if !loadedOnce && messages.isEmpty {
                            ProgressView("Загружаем переписку…").padding(32)
                        } else if messages.isEmpty && !chat.connected {
                            ContentUnavailableView("Нет соединения", systemImage: "wifi.slash", description: Text("История появится после подключения к Spyder."))
                        } else if messages.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.title2.weight(.medium)).frame(width: 56, height: 56)
                                    .background(WalletTheme.surface, in: Circle())
                                Text("Переписка с \(contact.name)").font(.headline)
                                Text(chat.usesCandidateEvents ? "Напиши первое сообщение." : "Напиши первое сообщение или начни оформление перевода.")
                                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                if !chat.usesCandidateEvents { Button { openPayment() } label: {
                                    Label("Начать перевод", systemImage: "arrow.up.right")
                                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 44)
                                        .background(WalletTheme.ink, in: Capsule()).foregroundStyle(WalletTheme.canvas)
                                }.buttonStyle(.plain) }
                            }.padding(.vertical, 45).padding(.horizontal, 25)
                        }
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            if let day = SpyderMessengerTimeline.day(message.created_at),
                               index == 0 || day != SpyderMessengerTimeline.day(messages[index - 1].created_at) {
                                dayHeader(day)
                            }
                            messageRow(message).id(message.id)
                        }
                        Color.clear.frame(height: 1)
                            .id(SpyderTimelineAnchor.bottom)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: SpyderChatBottomKey.self, value: geometry.frame(in: .global))
                            }).accessibilityHidden(true)
                    }.frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.vertical, 12)
                }
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: SpyderChatViewportKey.self, value: geometry.frame(in: .global))
                })
                .onPreferenceChange(SpyderChatViewportKey.self) { viewport = $0; acknowledgeVisible() }
                .onPreferenceChange(SpyderChatMessageFramesKey.self) { messageFrames = $0; acknowledgeVisible() }
                .scrollDismissesKeyboard(.interactively)
                .onPreferenceChange(SpyderChatBottomKey.self) { bottomFrame = $0 }
                .onAppear {
                    if !didInitialScroll, !messages.isEmpty {
                        proxy.scrollTo(SpyderTimelineAnchor.bottom, anchor: .bottom)
                        didInitialScroll = true
                    }
                }
                .onChange(of: messages.last?.id) { _, id in
                    guard id != nil else { didInitialScroll = false; return }
                    if !didInitialScroll || (readable && (atBottom || sending)) {
                        proxy.scrollTo(SpyderTimelineAnchor.bottom, anchor: .bottom)
                        didInitialScroll = true
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if didInitialScroll && !atBottom && !messages.isEmpty {
                        Button {
                            proxy.scrollTo(SpyderTimelineAnchor.bottom, anchor: .bottom)
                        } label: {
                            Image(systemName: "chevron.down").font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }.buttonStyle(.plain).spyderControlGlass()
                            .accessibilityLabel("К последним сообщениям")
                            .padding(12)
                    }
                }
                .sheet(isPresented: $showingSearch, onDismiss: {
                    if let target = searchTarget, messages.contains(where: { $0.id == target && $0.verified }) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                    searchTarget = nil
                }) {
                    SpyderMessengerHistoryView(peerID: contact.id, onSelect: { searchTarget = $0 })
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .background(WalletTheme.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button(action: onOpenContact) {
                    HStack(spacing: 8) {
                        SpyderProfileAvatarView(motion: peerAvatar?.motion ?? .quiet,
                            accent: peerAvatar?.color ?? .blue, diameter: 32,
                            seed: peerAvatar?.seed ?? "")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(contact.name).font(.subheadline.bold()).lineLimit(1)
                            Text(summary?.typing == true ? "печатает…" : (summary?.online == true ? "В сети" : (chat.encryptionReady ? "Защищённый чат" : "Подготовка ключей")))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }.foregroundStyle(WalletTheme.ink)
                }.buttonStyle(.plain).disabled(chat.usesCandidateEvents)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { openSearch() } label: {
                    Image(systemName: "magnifyingglass").frame(minWidth: 44, minHeight: 44)
                }.accessibilityLabel("Поиск в переписке")
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !chat.usesCandidateEvents { Button { openPayment() } label: {
                    Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold))
                        .foregroundStyle(WalletTheme.accentText)
                        .frame(minWidth: 44, minHeight: 44)
                }
                    .accessibilityLabel("Начать перевод")
                    .accessibilityIdentifier("spyder.chat.transfer") }
            }
        }
        .sheet(isPresented: $showingPayment) {
            SpyderChatPaymentView(contact: contact, incomingRequest: paymentRequest, initialAsset: paymentAsset)
        }
        .sheet(isPresented: $showingSPDShare) { SpyderSPDChatShare(peer: contact.id) }
        .sheet(item: $spdRecipient) { item in
            WalletTransferView(isRequest: false, contact: contact, initialRecipient: item.address, expectedGenesis: item.genesis)
        }
        .sheet(isPresented: $showingMediaComposer) { SpyderChatMediaComposer(peer: contact.id) }
        .sheet(item: $mediaMessage) { message in
            if let item = SpyderChatAttachment.decode(message.text), message.verified { SpyderChatMediaPreview(item: item, message: message, peer: contact.id) }
        }
        .sheet(isPresented: $choosingPersona) { personaPicker }
        .sheet(isPresented: $showingSecurity) { securitySheet }
        .task(id: "\(chat.activePersonaID ?? "")-\(scenePhase == .active)-\(isVisible)-\(pageVisible)-\(sectionActive)") {
            guard sectionActive, pageVisible, scenePhase == .active, isVisible else { return }
            chat.resumeDecryption()
            await chat.loadMessages(peer: contact.id)
            guard !Task.isCancelled else { return }
            loadedOnce = true
            await chat.loadConversationSummaries()
            acknowledgeVisible()
            if chat.usesCandidateEvents {
                // New engine publishes local journal changes; no HTTP polling.
                await chat.updatePresence(active: true)
                for await _ in chat.candidateChanges() {
                    guard !Task.isCancelled, sectionActive, pageVisible, scenePhase == .active, isVisible else { break }
                    await chat.loadMessages(peer: contact.id)
                    await chat.loadConversationSummaries()
                    acknowledgeVisible()
                }
                return
            }
            while !Task.isCancelled {
                await chat.updatePresence(active: true)
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
                guard !Task.isCancelled, sectionActive, pageVisible, scenePhase == .active, isVisible else { break }
                await chat.loadMessages(peer: contact.id)
                await chat.loadConversationSummaries()
                acknowledgeVisible()
                if readable && !draft.isEmpty { await chat.updateTyping(peer: contact.id, active: true) }
            }
        }
        .onChange(of: draft) { _, value in
            if chat.usesCandidateEvents { candidateDraft.changed(to: value.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard readable else { return }
            if value.isEmpty || Date().timeIntervalSince(lastTypingAt) > 2 {
                lastTypingAt = Date()
                Task { await chat.updateTyping(peer: contact.id, active: !value.isEmpty) }
            }
        }
        .onChange(of: showingSearch) { _, active in if active { stopTyping() } }
        .onChange(of: showingPayment) { _, active in
            if active { Task { await chat.updateTyping(peer: contact.id, active: false) } }
        }
        .onAppear { pageVisible = true; reloadLocalReactions(); consumeExternalPaymentRequest() }
        .onChange(of: reactionScope) { _, _ in reloadLocalReactions() }
        .onChange(of: externalPaymentRequest.wrappedValue) { _, _ in consumeExternalPaymentRequest() }
        .onDisappear { pageVisible = false; stopTyping() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { stopTyping(); showingSearch = false; searchTarget = nil; localReactions = [:]; mediaMessage = nil; spdRecipient = nil }
            else { reloadLocalReactions() }
        }
        .onChange(of: sectionActive) { _, active in if !active { stopTyping(); mediaMessage = nil; spdRecipient = nil; showingMediaComposer = false; showingSPDShare = false } }
        .onChange(of: isVisible) { _, active in
            if !active { stopTyping() } else { consumeExternalPaymentRequest() }
        }
        .alert("Spyder", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("Закрыть", role: .cancel) { chat.errorMessage = nil }
        } message: { Text(chat.errorMessage ?? "") }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if !draftFits {
                Text("Сообщение слишком длинное: максимум 2000 символов и 10 КБ текста.")
                    .font(.caption).foregroundStyle(WalletTheme.secondary).padding(.horizontal, 12)
            } else if !chat.encryptionReady {
                Text("Ожидаем готовность ключей шифрования").font(.caption).foregroundStyle(WalletTheme.secondary)
            }
            SpyderNativeComposer(spacing: 9, horizontalInset: 12) { composerContent }
        }
    }

    private var composerContent: some View {
        HStack(alignment: .bottom, spacing: 9) {
            if !chat.usesCandidateEvents { Menu {
                Button { composerFocused = false; showingMediaComposer = true } label: { Label("Фото, видео, голосовое, файл", systemImage: "paperclip") }.disabled(!chat.encryptionReady)
                Button { composerFocused = false; showingSPDShare = true } label: { Label("Поделиться адресом SPD", systemImage: "wallet.bifold") }
                Button { openPayment() } label: { Label("Перевод / запрос реквизитов", systemImage: "arrow.up.right") }
                Button { openSearch() } label: { Label("Поиск в переписке", systemImage: "magnifyingglass") }
                Button(action: onOpenActivity) { Label("История операций", systemImage: "clock") }
                Button(action: onOpenContact) { Label("Профиль собеседника", systemImage: "person.crop.circle") }
                Button { choosingPersona = true } label: { Label("Личность: " + chat.myName, systemImage: "person.crop.circle.badge.checkmark") }
                Button { showingSecurity = true } label: { Label("Проверить ключи", systemImage: "lock.shield") }
            } label: {
                Image(systemName: "plus").font(.body.weight(.medium)).frame(width: 44, height: 44)
                    
            }.spyderControlGlass().accessibilityLabel("Другие действия в чате") }
            TextField("Сообщение…", text: $draft, axis: .vertical)
                .font(.body).lineLimit(1...5).focused($composerFocused)
                .submitLabel(.send).onSubmit(send)
                .disabled(chat.usesCandidateEvents && sending)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(minHeight: 44)
                .spyderControlGlass(interactive: false)
            Button(action: send) {
                Group { if sending { ProgressView().tint(.white) } else { Image(systemName: "arrow.up").font(.headline) } }
                    .foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(canSend ? WalletTheme.accent : Color.gray, in: Circle())
            }.buttonStyle(.plain).disabled(!canSend).accessibilityLabel("Отправить сообщение")
        }
        .foregroundStyle(WalletTheme.ink)
    }

    private func dayHeader(_ day: Date) -> some View {
        let title = Calendar.current.isDateInToday(day) ? "Сегодня" : Calendar.current.isDateInYesterday(day) ? "Вчера" : day.formatted(date: .abbreviated, time: .omitted)
        return Text(title).font(.caption.weight(.semibold))
            .foregroundStyle(WalletTheme.secondary).padding(.horizontal, 12).padding(.vertical, 6)
            .background(WalletTheme.surface, in: Capsule())
            .frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func openSearch() {
        composerFocused = false; searchTarget = nil; showingSearch = true
    }

    private func reloadLocalReactions() {
        guard scenePhase == .active, let reactionScope else { localReactions = [:]; return }
        localReactions = SpyderLocalChatReactions.load(peer: contact.id, persona: reactionScope)
    }

    private func canMark(_ message: SpyderServerMessage) -> Bool {
        message.verified && !message.text.hasPrefix("spyder:")
    }

    private func mark(_ message: SpyderServerMessage, emoji: String) {
        guard readable, let reactionScope, canMark(message), messages.contains(message) else { return }
        localReactions = SpyderLocalChatReactions.toggle(peer: contact.id, messageID: message.id, emoji: emoji, persona: reactionScope)
    }

    private func publishReaction(_ message: SpyderServerMessage, _ emoji: String) {
        guard readable, !sendingReaction, message.verified, messages.contains(message), let owner = chat.activePersonaID else { return }
        let selected = syncedReactions[message.id]?[owner]
        guard let payload = SpyderChatReaction(target: message.id, emoji: selected == emoji ? nil : emoji).payload else { return }
        sendingReaction = true
        Task { _ = await chat.sendMessage(to: contact.id, text: payload); sendingReaction = false }
    }

    private func messageRow(_ message: SpyderServerMessage) -> some View {
        let outgoing = chat.isOutgoing(message)
        let payment = !chat.usesCandidateEvents && message.verified ? SpyderPaymentEnvelope.decode(message.text) : nil
        let transfer = !chat.usesCandidateEvents && message.verified ? SpyderTransferEnvelope.decode(message.text) : nil
        let invalidPayment = !chat.usesCandidateEvents && message.text.hasPrefix(SpyderPaymentEnvelope.prefix) && payment == nil
        let darkBubble = outgoing && payment == nil && transfer == nil && !invalidPayment
        let bubbleShape = UnevenRoundedRectangle(topLeadingRadius: 19,
            bottomLeadingRadius: outgoing ? 19 : 6,
            bottomTrailingRadius: outgoing ? 6 : 19, topTrailingRadius: 19)
        return HStack(alignment: .bottom, spacing: 0) {
            if outgoing { Spacer(minLength: 44) }
            VStack(alignment: .leading, spacing: 7) {
                if chat.usesCandidateEvents {
                    Text(message.verified ? message.text : "Сообщение не подтверждено").font(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                } else if let transfer {
                    if hasEarlierTransfer(transfer.txHash, before: message.id) {
                        Text("Повторная ссылка на тот же перевод").font(.caption).foregroundStyle(.secondary)
                    } else if transfer.matches(messages: messages, sender: message.sender_id, receiver: message.recipient_id, server: chat.serverAddress) {
                        SpyderTransferStatusView(transfer: transfer, enabled: readable, outgoing: outgoing)
                    } else {
                        Text("Перевод требует проверки реквизитов").font(.subheadline)
                        Text("Не удалось связать платёж с подтверждённым адресом этой переписки.").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let payment {
                    Label(payment.kind == .request ? "Запрос реквизитов" : "Реквизиты для перевода",
                          systemImage: payment.kind == .request ? "arrow.down.left" : "wallet.bifold")
                        .font(.subheadline.weight(.semibold))
                    Text(payment.asset.ticker + " · " + payment.asset.network).font(.caption).foregroundStyle(.secondary)
                    if !outgoing && payment.kind == .request {
                        Button("Поделиться реквизитами") { openPayment(request: payment) }.font(.subheadline.weight(.medium))
                    } else if !outgoing && payment.kind == .address {
                        Button("Выбрать сумму") { openPayment(asset: payment.asset) }.font(.subheadline.weight(.medium))
                    }
                    Text("Средства не переводились").font(.caption2).foregroundStyle(.secondary)
                } else if message.verified, let address = SpyderSPDChatAddress.decode(message.text) {
                    Label("Тестовые SPD · Devnet", systemImage: "wallet.bifold").font(.subheadline.weight(.semibold))
                    Text(address.address).font(.caption.monospaced()).textSelection(.enabled)
                    Text("Адрес не является доказательством владения. Сверьте его с собеседником.").font(.caption2)
                    if !outgoing {
                        Button("Открыть перевод SPD") { guard readable, spider.configuration?.genesisHash.lowercased() == address.genesis else { return }; spdRecipient = address }
                            .disabled(spider.configuration?.genesisHash.lowercased() != address.genesis)
                    }
                } else if message.verified, let attachment = SpyderChatAttachment.decode(message.text) {
                    Button { guard readable else { return }; mediaMessage = message } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(attachment.kind.title, systemImage: attachment.kind.icon).font(.subheadline.weight(.semibold))
                            Text(attachment.name).lineLimit(2)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.count), countStyle: .file)).font(.caption2)
                        }
                    }.buttonStyle(.plain).accessibilityLabel("Открыть вложение " + attachment.name)
                } else if invalidPayment {
                    Label("Платёжные реквизиты", systemImage: "wallet.bifold").font(.subheadline.weight(.semibold))
                    Text("Срок истёк или данные не поддерживаются. Запросите новые реквизиты.").font(.caption).foregroundStyle(WalletTheme.secondary)
                } else {
                    Text(SpyderPaymentEnvelope.preview(message.text)).font(.body)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if !chat.usesCandidateEvents, canMark(message), let emoji = localReactions[message.id] {
                    Text(emoji + " · Только у вас").font(.caption2)
                        .foregroundStyle(darkBubble ? Color.white.opacity(0.85) : WalletTheme.secondary)
                        .accessibilityLabel("Локальная отметка " + emoji + ". Собеседник её не видит.")
                }
                if !chat.usesCandidateEvents, let reactions = syncedReactions[message.id], !reactions.isEmpty {
                    Text(reactions.values.sorted().joined(separator: " ")).font(.subheadline)
                        .accessibilityLabel("Реакции участников: " + reactions.values.sorted().joined(separator: " "))
                }
                HStack(spacing: 5) {
                    Text(SpyderChatClock.text(message.created_at)).font(.caption2)
                        .foregroundStyle(darkBubble ? Color.white.opacity(0.78) : WalletTheme.secondary)
                    if outgoing && message.verified {
                        SpyderReceiptMark(state: SpyderMessageReceipt(deliveredAt: message.delivered_at, readAt: message.read_at, queued: message.queued == true), accent: darkBubble ? .white : WalletTheme.ink)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            .foregroundStyle(darkBubble ? Color.white : WalletTheme.ink)
            .background(darkBubble ? Color(red: 0.15, green: 0.15, blue: 0.16) : WalletTheme.surface, in: bubbleShape)
            .overlay(bubbleShape.stroke(payment != nil || transfer != nil || invalidPayment ? WalletTheme.divider : Color.clear, lineWidth: 1))
            .contextMenu {
                if !chat.usesCandidateEvents, message.verified, chat.activePersonaID != nil {
                    Menu("Реакция для обоих") {
                        ForEach(SpyderChatReaction.choices, id: \.self) { emoji in
                            Button(emoji) { publishReaction(message, emoji) }.disabled(sendingReaction)
                        }
                    }
                }
                if !chat.usesCandidateEvents && canMark(message) && reactionScope != nil {
                    Menu("Моя отметка · локально") {
                        ForEach(SpyderLocalChatReactions.choices, id: \.self) { emoji in
                            Button(emoji + (localReactions[message.id] == emoji ? " · снять" : "")) {
                                mark(message, emoji: emoji)
                            }
                        }
                    }
                }
                if message.verified {
                    Button {
                        guard readable, messages.contains(message) else { return }
                        UIPasteboard.general.setItems([["public.utf8-plain-text": (chat.usesCandidateEvents ? message.text : SpyderMessengerHistoryView.safePreview(message))]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    } label: { Label("Копировать", systemImage: "doc.on.doc") }
                }
            }
            if !outgoing { Spacer(minLength: 44) }
        }
        .background(GeometryReader { geometry in
            Color.clear.preference(key: SpyderChatMessageFramesKey.self,
                value: !outgoing && message.verified ? [message.id: geometry.frame(in: .global)] : [:])
        })
    }
    private func hasEarlierTransfer(_ hash: String, before messageID: String) -> Bool {
        messages.prefix(while: { $0.id != messageID }).contains { message in
            guard message.verified, let transfer = SpyderTransferEnvelope.decode(message.text), transfer.txHash == hash else { return false }
            return transfer.matches(messages: messages, sender: message.sender_id, receiver: message.recipient_id, server: chat.serverAddress)
        }
    }

    private var personaPicker: some View {
        NavigationStack {
            List {
                Section { Text("Личности разделяют переписки. Кошелёк для переводов выбирается отдельно в разделе «Кошелёк».").font(.footnote) }
                ForEach(chat.personaIDs, id: \.self) { id in
                    if let person = chat.personaSummary(id) {
                        Button(person.name + (id == chat.activePersonaID ? " · текущая" : "")) {
                            changingPersona = true
                            Task { _ = await chat.selectChatPersona(id, peer: contact); choosingPersona = false; changingPersona = false }
                        }.disabled(changingPersona)
                    }
                }
            }.navigationTitle("Личность в чате")
        }
    }
    private var securitySheet: some View {
        NavigationStack {
            List {
                Text(chat.peerFingerprints[contact.id] ?? "Отпечаток будет доступен после получения ключей.")
                    .font(.footnote.monospaced()).textSelection(.enabled)
                Text("Сравни отпечаток с собеседником через независимый канал. Шифрование чата не подтверждает личность человека или владение адресом кошелька.")
                    .font(.footnote).foregroundStyle(.secondary)
            }.navigationTitle("Ключи собеседника")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { showingSecurity = false } } }
        }
    }
    private func consumeExternalPaymentRequest() {
        guard pageVisible, scenePhase == .active, sectionActive, isVisible, externalPaymentRequest.wrappedValue else { return }
        externalPaymentRequest.wrappedValue = false
        openPayment()
    }
    private func openPayment(request: SpyderPaymentEnvelope? = nil, asset: SpyderPaymentAsset = .usdtEthereum) {
        guard !chat.usesCandidateEvents else { return }
        composerFocused = false; paymentRequest = request; paymentAsset = asset; showingPayment = true
    }
    private func stopTyping() { Task { await chat.updateTyping(peer: contact.id, active: false) } }
    private func acknowledgeVisible() {
        guard readable, !viewport.isEmpty else { return }
        let ids = SpyderReadViewport.visibleIDs(frames: messageFrames, viewport: viewport)
        let events = allMessages.filter { $0.verified && SpyderChatReaction.decode($0.text).map { ids.contains($0.target) } == true }.map(\.id)
        Task { await chat.markRead(peer: contact.id, visibleIDs: ids.union(events)) }
    }
    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, !text.isEmpty else { return }
        sending = true
        let epoch = chat.candidateMessageEpoch
        if chat.usesCandidateEvents && epoch == nil { sending = false; return }
        let id = chat.usesCandidateEvents ? candidateDraft.identifier(for: text) : UUID().uuidString.lowercased()
        Task {
            if await chat.sendMessage(to: contact.id, text: text, clientID: id, requiredEpoch: epoch) {
                if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { candidateDraft = SpyderMessengerDraftRetry(); draft = ""; stopTyping() }
            }
            sending = false
        }
    }
}

private struct SpyderChatMessageFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}
private struct SpyderChatViewportKey: PreferenceKey {
    static var defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private enum SpyderTimelineAnchor: Hashable { case bottom }
private struct SpyderChatBottomKey: PreferenceKey {
    static var defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}
