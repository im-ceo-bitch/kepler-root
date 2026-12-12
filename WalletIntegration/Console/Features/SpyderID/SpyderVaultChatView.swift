import SwiftUI
import NativeComposerKit
import AVFoundation
import PDFKit
import UIKit

/// Native chat with ChatGPT; raw secrets remain local.
@MainActor struct SpyderVaultChatView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var voice = PassSpeech()
    @State private var draft = ""
    @State private var attachments: [ComposerAttachment] = []
    @State private var model = 0
    @State private var focused = false
    @State private var locale = "ru-RU"
    @State private var pending: PassChatCapture.Account?
    @State private var turns: [PassChatTurn] = []
    @State private var threadID = UUID()
    @State private var threads: [PassChatThread] = []
    @State private var historyReady = false
    @State private var historyIssue = false
    @State private var historyShown = false
    @State private var reviewShown = false
    @State private var reviewText = ""
    @State private var reviewOriginal = ""
    @State private var reviewBlocked = false
    @State private var pendingDisplay: String?
    @State private var cloudOperation: UUID?
    @State private var cloudClient: PassChatGPTRoute?
    @State private var jobID = UUID()
    @State private var voiceJob: Task<Void, Never>?
    @State private var settings = false
    @State private var setupConnection = false
    @State private var localLibraryShown = false
    @State private var protectedEntry = false
    @State private var restrictedPrompt = false
    @State private var processing = false
    @State private var captureJob: Task<Void, Never>?
    @State private var mediaDrafts: [PassMediaBatch.Draft] = []
    @State private var mediaPartial = 0
    @State private var mediaProgress: String? = nil
    @State private var mediaVisible: Set<UUID> = []
    @State private var proposedRecord: SpyderIDRecord?
    @State private var proposedOCR = false
    @State private var proposalVisible = false
    @State private var showQuickCapture = false
    @State private var pendingProject: String?
    @State private var proposedReplacement: SpyderIDRecord?
    @State private var proposalPartial = false
    let root: Bool
    private let onLock: () -> Void
    private let initialMode: PassQuickMode
    init(initialMode: PassQuickMode = .search, root: Bool = false, onLock: @escaping () -> Void = {}) { self.initialMode = initialMode; self.root = root; self.onLock = onLock }

    var body: some View {
        Group {
            if store.passVerifiedModel != nil {
                NativeComposerHost(focused: focused) {
                    VStack(spacing: 0) {
                        if root {
                            SpyderRootInlineHeader(title: "Сейф").padding(.horizontal, WalletTheme.pageInset)
                            rootActions.padding(.horizontal, WalletTheme.pageInset)
                        }
                        conversation
                    }.background(WalletTheme.canvas)
                } composer: { composer } bottomBar: { EmptyView() }
            } else {
                SIDPage {
                    if root { SpyderRootInlineHeader(title: "Сейф") }
                    PassProviderCards(checking: store.passConnectionChecking, connect: { setupConnection = true; settings = true }, library: { localLibraryShown = true })
                }
            }
        }
        .navigationTitle(root ? "" : "Spider Pass").navigationBarTitleDisplayMode(.inline)
        .toolbar(root ? .hidden : .visible, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if !root { chatMenu } } }
        .sheet(isPresented: $historyShown) { NavigationStack { historyView }.privacySensitive().modifier(SIDPrivacyShield()).spyderNativeSheetChrome() }
        .sheet(isPresented: $reviewShown, onDismiss: { reviewText = ""; reviewOriginal = "" }) { NavigationStack { reviewView }.privacySensitive().modifier(SIDPrivacyShield()).spyderNativeSheetChrome() }
        .sheet(isPresented: $settings, onDismiss: { setupConnection = false }) { NavigationStack { PassChatGPTSettingsView(connectionOnly: setupConnection).environmentObject(store) }.spyderNativeSheetChrome() }
        .sheet(isPresented: $localLibraryShown) {
            NavigationStack {
                SIDCatalogPage(category: nil).environmentObject(store)
                    .navigationDestination(for: SIDVaultRoute.self) { route in
                        switch route {
                        case .record(let id): SIDRecordView(id: id).environmentObject(store)
                        case .capture: SpyderVaultChatView(initialMode: .capture).environmentObject(store)
                        default: EmptyView()
                        }
                    }
            }.spyderNativeSheetChrome()
        }
        .sheet(isPresented: $showQuickCapture) { PassQuickCaptureSheet().environmentObject(store).spyderNativeSheetChrome() }
        .sheet(isPresented: $protectedEntry) { NavigationStack { protectedEditor }.privacySensitive().modifier(SIDPrivacyShield()).spyderNativeSheetChrome() }
        .privacySensitive().modifier(SIDPrivacyShield())
        .task { restoreHistory(); if !root && store.passVerifiedModel == nil { await store.refreshPassConnection() } }
        .onChange(of: phase) { _, value in if value == .background { clear() } else if value == .active && store.unlocked { restoreHistory() } }
        .onChange(of: store.unlocked) { _, open in if !open { clear() } else { restoreHistory() } }
        .onDisappear { if !reviewShown && !settings && !historyShown { clearTransient() } }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in if UIScreen.main.isCaptured { clear() } else if phase == .active && store.unlocked { restoreHistory() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in voiceJob?.cancel(); voice.cancel() }
    }
    private var chatMenu: some View {
        Menu {
            Button("ChatGPT") { settings = true }
            Button(sidText("Библиотека", "Library")) { localLibraryShown = true }
            if root { Button(sidText("Заблокировать сейф", "Lock vault"), action: onLock) }
            Button(sidText("Новый чат", "New chat")) { newChat() }.disabled(processing || proposedRecord != nil || !mediaDrafts.isEmpty)
            Button(sidText("История чатов", "Chat history")) { refreshThreads(); historyShown = true }.disabled(processing || proposedRecord != nil || !mediaDrafts.isEmpty)
            Menu(sidText("Язык голоса", "Voice language")) {
                Button("Русский") { locale = "ru-RU" }
                Button("English") { locale = "en-US" }
                Button("O‘zbekcha") { locale = "uz-UZ" }
            }
            Button(sidText("Защищённый ввод ключа", "Protected key entry")) { protectedEntry = true }.disabled(processing || !mediaDrafts.isEmpty)
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(sidText("Настройки интеллекта", "Intelligence settings"))
    }
    private var protectedEditor: some View {
        PassProtectedSecretEntry { title, value in
            var record = SpyderIDRecord(kind: .notes); record.title = title; record.note = value
            record.privateNote = true; record.categoryLabel = "Crypto recovery"
            try store.save(record)
            add(sidText("Защищённый ключ", "Protected key"), sidText("Сохранено в Spider Pass.", "Saved in Spider Pass."), ids: [record.id])
            restrictedPrompt = false; protectedEntry = false
        }.environmentObject(store)
    }
    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if turns.isEmpty && !processing && mediaDrafts.isEmpty { welcome }
                    ForEach(turns) { turn in turnView(turn) }
                    if historyIssue { Label(sidText("История недоступна. Записи сейфа не изменены.", "Chat history unavailable. Vault records are unchanged."), systemImage: "exclamationmark.circle").font(.footnote) }
                    if let pendingDisplay { HStack { Spacer(minLength: 36); Text(pendingDisplay).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 20)) } }
                    if processing { HStack { ProgressView(); Text(mediaProgress ?? (cloudOperation == nil ? sidText("Обрабатываю локально…", "Processing on device…") : sidText("ChatGPT отвечает…", "ChatGPT is responding…"))) }.font(.footnote) }
                    if let proposal = proposedRecord { proposalView(proposal) }
                    if !mediaDrafts.isEmpty { mediaProposalView }
                    if restrictedPrompt { Button(sidText("Открыть защищённый ввод", "Open protected entry")) { protectedEntry = true }.buttonStyle(SpyderActionButtonStyle(.primary)) }
                    if pending != nil { Button(sidText("Отменить сохранение", "Cancel capture")) { pending = nil; pendingProject = nil; draft = "" }.font(.footnote).foregroundStyle(WalletTheme.secondary) }
                    if voice.listening || voice.pending || !voice.transcript.isEmpty || voice.error != nil { voicePanel }
                    Color.clear.frame(height: 1).id("pass-chat-bottom")
                }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
            }.background(WalletTheme.canvas)
            .onChange(of: turns.count) { _, _ in withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("pass-chat-bottom", anchor: .bottom) } }
            .onChange(of: processing) { _, active in if active { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo("pass-chat-bottom", anchor: .bottom) } } }
        }
    }
    private var rootActions: some View {
        HStack(spacing: 10) {
            Button { settings = true } label: {
                HStack(spacing: 6) {
                    Image("PassChatGPTMark").resizable().renderingMode(.template).scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                    Text("ChatGPT").font(.headline)
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
            Spacer()
            Button { newChat() } label: { Image(systemName: "square.and.pencil").frame(width: 36, height: 44) }.disabled(processing || proposedRecord != nil || !mediaDrafts.isEmpty).accessibilityLabel(sidText("Новый чат", "New chat"))
            chatMenu.frame(minWidth: 44, minHeight: 44)
        }.font(.subheadline).foregroundStyle(WalletTheme.ink)
    }
    private var welcome: some View {
        VStack(spacing: 12) {
            SpyderSpiderLogo().frame(width: 48, height: 48)
            Text(sidText("Что сохраним сегодня?", "What shall we save today?")).font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text(sidText("Напиши, скажи или прикрепи файл. Я помогу сохранить и найти твои данные.", "Type, speak or attach a file. I can help save and retrieve your data.")).foregroundStyle(WalletTheme.secondary).multilineTextAlignment(.center)
            Label(sidText("Локальный сейф · ChatGPT", "Local vault · ChatGPT"), systemImage: "lock.shield").font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }
    private func proposalView(_ item: SpyderIDRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(item.title, systemImage: item.kind.symbol).font(.headline)
            Text(proposedOCR ? sidText("Проверь секрет перед сохранением.", "Check the secret before saving.") : proposedReplacement != nil ? sidText("Похожая запись уже существует. Обновить её или сохранить отдельно?", "A matching item exists. Update it or save separately?") : sidText("Сохранить эту запись локально?", "Save this item locally?")).font(.subheadline)
            if item.kind == .passwords && item.username.isEmpty {
                NativePrivateField(sidText("Логин или email", "Username or email"), text: Binding(get: { proposedRecord?.username ?? "" }, set: { proposedRecord?.username = $0 })).privacySensitive()
            } else if !item.username.isEmpty { Text(item.username).privacySensitive() }
            if proposedOCR {
                let field = Binding<String>(get: {
                    guard let value = proposedRecord else { return "" }
                    return value.kind == .passwords ? value.password : value.note
                }, set: { value in
                    if proposedRecord?.kind == .passwords { proposedRecord?.password = value }
                    else { proposedRecord?.note = value }
                })
                HStack {
                    if proposalVisible { NativePrivateField(sidText("Секрет", "Secret"), text: field).privacySensitive() }
                    else { SecureField(sidText("Секрет", "Secret"), text: field).autocorrectionDisabled().textInputAutocapitalization(.never) }
                    Button { proposalVisible.toggle() } label: { Image(systemName: proposalVisible ? "eye.slash" : "eye").frame(width: 44, height: 44) }.accessibilityLabel(sidText("Показать или скрыть ввод", "Show or hide entry"))
                }
            }
            if proposedReplacement != nil {
                Button(sidText("Обновить запись", "Update item")) { commitProposal(replace: true) }.buttonStyle(SpyderActionButtonStyle(.primary))
            }
            Button(proposedReplacement == nil ? sidText("Сохранить", "Save") : sidText("Сохранить отдельно", "Save separately")) { commitProposal(replace: false) }.buttonStyle(SpyderActionButtonStyle(proposedReplacement == nil ? .primary : .secondary)).disabled((item.kind == .passwords && (proposedRecord?.username.isEmpty ?? true)) || (proposedOCR && (item.kind == .passwords ? (proposedRecord?.password.isEmpty ?? true) : (proposedRecord?.note.isEmpty ?? true))))
            Button(sidText("Отмена", "Cancel")) { clearProposal() }.font(.subheadline)
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }
    private func clearProposal() { proposedRecord = nil; proposedReplacement = nil; proposedOCR = false; proposalVisible = false; proposalPartial = false }
    private func commitProposal(replace: Bool) {
        guard var record = proposedRecord, store.unlocked, phase == .active else { return }
        if !replace, let old = matchingAccount(record), proposedReplacement == nil {
            proposedReplacement = old; return
        }
        if replace, var old = proposedReplacement {
            // Edit only the credential fields, preserving all unrelated metadata.
            old.password = record.password; old.username = record.username
            if let file = record.fileData { old.fileData = file; old.fileName = record.fileName }
            old.searchDescription = record.searchDescription ?? old.searchDescription
            record = old
        }
        save(record, replacingExisting: replace, partial: proposalPartial)
    }
    private func turnView(_ turn: PassChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Spacer(minLength: 36); Text(turn.request).padding(14).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 20)) }
            HStack(alignment: .top, spacing: 10) {
                SpyderSpiderLogo().frame(width: 25, height: 25)
                PassStableReplyText(source: turn.reply).equatable().lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.openURL, OpenURLAction { _ in .discarded })
            }
            if let input = turn.cloudInput {
                HStack(spacing: 20) {
                    Button { reviewOriginal = input; reviewText = input; reviewBlocked = false; reviewShown = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel(sidText("Изменить запрос", "Edit request"))
                    Button { reviewOriginal = input; reviewText = input; reviewBlocked = false; reviewShown = true } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(sidText("Повторить запрос", "Retry request"))
                }.font(.subheadline).foregroundStyle(WalletTheme.secondary).buttonStyle(.plain).disabled(processing || proposedRecord != nil || !mediaDrafts.isEmpty)
            }
            if let card = turn.card, card.isValid, turn.records.isEmpty {
                PassInteractiveResponseCard(card: card)
            }
            if !turn.records.isEmpty {
                if turn.presentation == .collection || (turn.presentation == nil && turn.records.count > 2) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(turn.records.indices, id: \.self) { index in
                            responseRecord(turn, index: index, compact: true)
                            if index < turn.records.count - 1 { Divider() }
                        }
                    }.padding(12).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                } else {
                    ForEach(turn.records.indices, id: \.self) { index in responseRecord(turn, index: index, compact: false) }
                }
            }
        }
    }
    private func responseRecord(_ turn: PassChatTurn, index: Int, compact: Bool) -> some View {
        let id = turn.records[index]
        return HStack(alignment: .top, spacing: 8) {
            if turn.records.count > 1 { Text("\(index + 1).").font(.caption).monospacedDigit().foregroundStyle(WalletTheme.secondary).padding(.top, 16) }
            if store.records.contains(where: { $0.id == id }) {
                PassVaultResponseCard(id: id, compact: compact)
            } else { Text(sidText("Запись недоступна", "Item unavailable")).font(.footnote).foregroundStyle(WalletTheme.secondary) }
        }
    }
    private var voicePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(voice.listening ? sidText("Слушаю локально…", "Listening on device…") : sidText("Голосовой ввод", "Voice input"), systemImage: "waveform").font(.headline)
            if voice.pending { ProgressView() }
            if !voice.transcript.isEmpty { Text(voice.transcript).textSelection(.disabled).privacySensitive() }
            if let error = voice.error { Text(error).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            HStack {
                Button(sidText("Отмена", "Cancel")) { voiceJob?.cancel(); voice.cancel() }
                Spacer()
                if voice.listening { Button(sidText("Остановить", "Stop")) { voice.stop() } }
                else if !voice.transcript.isEmpty { Button(sidText("Вставить", "Insert")) { draft = voice.transcript; voice.cancel() }.fontWeight(.semibold) }
            }
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }
    private var config: ComposerConfiguration {
        var c = ComposerConfiguration()
        c.placeholder = pending == nil ? sidText("Напиши или скажи…", "Type or speak…") : sidText("Введи пароль…", "Enter password…")
        c.accent = WalletTheme.accent
        c.showModel = false; c.showMicrophone = true; c.builtInRecording = false; c.showCamera = pending == nil && mediaDrafts.isEmpty && !processing; c.builtInCamera = true; c.includeVideos = true
        c.showPhotos = pending == nil && mediaDrafts.isEmpty && !processing; c.showFiles = c.showPhotos; c.showPlugins = false
        c.useLiquidGlass = true; c.privateInput = true
        c.inputLocked = processing || !mediaDrafts.isEmpty
        c.clearOnSend = false
        c.importLimits = ComposerImportLimits(maxCount: PassMediaBatch.maxCount, maxItemBytes: PassMediaBatch.maxItemBytes, maxTotalBytes: PassMediaBatch.maxTotalBytes)
        return c
    }
    private var composer: some View {
        NativeComposer(text: $draft, attachments: $attachments, model: $model,
                       focused: $focused, models: ["ChatGPT"], configuration: config, isGenerating: processing,
                       onSend: { submission in submit(submission) }, onVoice: {
                           guard store.unlocked, phase == .active, mediaDrafts.isEmpty, !processing, !voice.listening, !voice.pending else { return }
                           focused = false; voiceJob?.cancel(); voiceJob = Task { await voice.start(locale: locale) }
                       }, onStop: { stopJob() }, canSubmit: { submission in
                           store.unlocked && store.passVerifiedModel != nil && !processing && proposedRecord == nil && mediaDrafts.isEmpty && !voice.listening && !voice.pending && (!PassChatCapture.trim(submission.text).isEmpty || !submission.attachments.isEmpty)
                       })
    }
    private func refreshThreads() {
        do { threads = try store.passChatHistory().threads.sorted { $0.modified > $1.modified }; historyReady = true; historyIssue = false }
        catch { historyReady = false; historyIssue = true }
    }
    private func restoreHistory() {
        store.preparePassLogos()
        guard store.unlocked, !historyReady else { return }; refreshThreads()
        if initialMode != .capture, let first = threads.first, turns.isEmpty { threadID = first.id; turns = first.turns }
    }
    private func persist() {
        guard historyReady, !turns.isEmpty else { return }
        do { try store.savePassChatThread(PassChatThread(id: threadID, modified: Date(), turns: turns)); historyIssue = false }
        catch { historyIssue = true }
    }
    private func newChat() {
        guard !processing, proposedRecord == nil, mediaDrafts.isEmpty else { return }
        persist(); clearTransient(); threadID = UUID(); turns = []
    }
    private var historyView: some View {
        List {
            Button { newChat(); historyShown = false } label: { Label(sidText("Новый чат", "New chat"), systemImage: "square.and.pencil") }
            ForEach(threads) { item in
                Button { persist(); clearTransient(); threadID = item.id; turns = item.turns; historyShown = false } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.turns.first?.request ?? "Spider Pass").lineLimit(1)
                        Text(item.modified, style: .date).font(.caption).foregroundStyle(WalletTheme.secondary)
                    }
                }.foregroundStyle(WalletTheme.ink)
            }
        }.navigationTitle(sidText("История", "History")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Закрыть", "Close")) { historyShown = false } } }
    }
    private var reviewView: some View {
        Form {
            Section { Text(sidText("В ChatGPT будет отправлен только текст ниже. Удали пароли, ключи, адреса и любые личные данные. Исходный текст остаётся на устройстве. Недавние проверенные запросы могут быть отправлены для контекста.", "Only the text below is sent to ChatGPT. Remove passwords, keys, addresses and any personal data. The original stays on device. Recent reviewed requests may also be sent for context.")) }
            Section(sidText("Текст для ChatGPT", "Text for ChatGPT")) {
                NativePrivateField(sidText("Безопасное описание запроса", "Safe request description"), text: $reviewText, minimumHeight: 100, maximumHeight: 220, singleLine: false).privacySensitive()
                Button(sidText("Отправить проверенный текст", "Send reviewed text")) {
                    let input = reviewText; let original = reviewOriginal
                    guard store.unlocked, phase == .active, PassCloudPrivacy.permits(input, secrets: cloudSecrets()) else { reviewBlocked = true; return }
                    reviewShown = false; reviewText = ""; reviewOriginal = ""
                    sendCloud(input: input, original: original, candidate: nil, reviewed: true)
                }.disabled(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reviewText.utf8.count > 2500)
                if reviewBlocked { Text(sidText("Текст содержит возможный секрет или личные данные. Измени описание или сохрани локально.", "Possible secret or personal data detected. Edit the description or save locally.")).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                Button(sidText("Сохранить только локально", "Save locally only")) {
                    let original = reviewOriginal; reviewShown = false; reviewText = ""; reviewOriginal = ""
                    processNote(original)
                }
                Button(sidText("Искать только локально", "Search locally only")) {
                    let original = reviewOriginal; reviewShown = false; reviewText = ""; reviewOriginal = ""
                    searchLocal(original); consumed()
                }
            }
        }.navigationTitle(sidText("Приватность", "Privacy")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Отмена", "Cancel")) { reviewShown = false } } }
    }
    private func add(_ request: String, _ reply: String, ids: [UUID] = [], cloudInput: String? = nil, cloudReply: String? = nil, presentation: PassChatPlan.Presentation? = nil, card: PassResponseCard? = nil) {
        turns.append(PassChatTurn(request: request, reply: reply, records: ids, cloudInput: cloudInput, cloudReply: cloudReply, presentation: presentation, card: card)); persist()
        // A successful local save or lookup is the only source of a service identity.
        for id in ids {
            if let item = store.records.first(where: { $0.id == id }), let brand = PassBrand.resolve(website: item.website, category: item.categoryLabel, title: item.title) { store.requestPassLogo(brand) }
        }
    }
    private func consumed() { draft = ""; attachments = []; focused = false; voice.cancel() }
    private func stopJob() {
        jobID = UUID(); captureJob?.cancel(); captureJob = nil; processing = false; mediaProgress = nil
        if let op = cloudOperation, let client = cloudClient { Task { _ = try? await client.request(.cancel, operation: op) } }
        cloudOperation = nil; cloudClient = nil; pendingDisplay = nil
    }
    private func searchReply(_ result: PassContextSearch.Result) -> String {
        guard !result.ids.isEmpty else { return sidText("Ничего не найдено. Уточни название, сервис или проект.", "Nothing found. Try a title, service or project.") }
        let prefix = result.rewritten ? sidText("Возможные совпадения по уточнённому запросу: ", "Possible matches for the refined query: ") : sidText("Найдено записей: ", "Matching items: ")
        let more = result.total > result.ids.count ? sidText(". Показаны первые \(result.ids.count); уточни запрос.", ". Showing the first \(result.ids.count); refine the search.") : "."
        return prefix + String(result.total) + more + (result.dateFiltered ? sidText(" По дате изменения записи.", " By last modified date.") : "")
    }
    private func searchLocal(_ text: String) {
        let result = PassContextSearch.search(store.records, original: text)
        add(sidText("Поиск в сейфе", "Search vault"), searchReply(result), ids: result.ids)
    }
    private func resolveFollowUp(_ followUp: PassContextSearch.FollowUp) {
        let outcome = PassContextSearch.resolve(followUp, previous: turns.last?.records ?? [], records: store.records)
        let label = sidText("Уточнение результата", "Refine results")
        switch outcome {
        case .records(let ids):
            add(label, ids.isEmpty ? sidText("В предыдущем списке нет таких записей.", "No matching items in the previous list.") : sidText("Подходящие записи: ", "Matching items: ") + String(ids.count), ids: ids)
        case .unavailable: add(label, sidText("Эта запись недоступна. Повтори поиск.", "That item is unavailable. Search again."))
        case .noContext: add(label, sidText("Уточни название или номер записи из последнего списка.", "Specify a title or a number from the last list."))
        }
        consumed()
    }
    private func submit(_ submission: ComposerSubmission) {
        guard store.unlocked, store.passVerifiedModel != nil, phase == .active, !processing, proposedRecord == nil, mediaDrafts.isEmpty else { return }
        let text = submission.text
        if !submission.attachments.isEmpty {
            guard pending == nil, PassMediaBatch.permits(submission.attachments.map { $0.data.count }, caption: text) else {
                add(sidText("Вложения", "Attachments"), sidText("До 6 файлов, 10 МБ на файл, 15 МБ всего. Проверь также длину подписи. Данные не сохранены.", "Up to 6 files, 10 MB each, 15 MB total. Check caption length too. Nothing saved.")); return
            }
            processMedia(submission.attachments, caption: text); return
        }
        if var account = pending {
            guard !PassChatCapture.trim(text).isEmpty, text.count <= 16_384 else { add("••••••••", sidText("Пароль не сохранён. Проверь длину.", "Password not saved. Check its length.")); return }
            account.password = text; classifyAccount(account, project: pendingProject); return
        }
        if let followUp = PassContextSearch.followUp(text) { resolveFollowUp(followUp); return }
        if PassIntelligencePolicy.isRetrieval(text) {
            if PassChatGPTRoute.current() == nil { searchLocal(text); consumed(); return }
            if let safe = publicSearchDescription(text) { sendCloud(input: safe, original: text, candidate: nil); return }
            // Exact private queries do not require a cloud round trip or a privacy modal.
            let local = PassContextSearch.search(store.records, original: text)
            if !local.ids.isEmpty || PassIntelligencePolicy.restricted(text) {
                add(sidText("Поиск в сейфе", "Search vault"), searchReply(local), ids: local.ids); consumed(); return
            }
            // Arbitrary user language is not automatically safe for cloud transmission.
            openReview(text); return
        }
        switch PassChatCapture.parse(text) {
        case .account(let account): classifyAccount(account, project: PassIntelligencePolicy.projectHint(text))
        case .missingPassword(let account):
            pending = account; pendingProject = PassIntelligencePolicy.projectHint(text); consumed()
            add(account.title, sidText("Отправь пароль следующим сообщением. Логин необязателен.", "Send the password in your next message. A username is optional."))
        case .secret(let title, let value):
            var record = SpyderIDRecord(kind: .notes); record.title = title; record.note = value; record.privateNote = true
            record.categoryLabel = "API key"; record.searchDescription = PassIntelligencePolicy.projectHint(text)
            classify(record, descriptor: "Capture an API credential. Category: API key.")
        case .restricted:
            // Preserve literal recovery input locally without attempting to interpret its words.
            var record = SpyderIDRecord(kind: .notes); record.title = "Recovery key"; record.note = text; record.privateNote = true; record.categoryLabel = "Crypto recovery"
            proposedRecord = record; proposedOCR = true
        case .note(_, let value):
            var record = SpyderIDRecord(kind: .notes); record.title = sidText("Личная заметка", "Personal note"); record.note = value; record.privateNote = true; record.categoryLabel = "Note"
            record.searchDescription = PassIntelligencePolicy.projectHint(text)
            classify(record, descriptor: "Capture a private note. Category: Note.")
        case .needsDescription: openReview(text)
        }
    }
    private func openReview(_ text: String) {
        reviewOriginal = text; reviewBlocked = false
        // A blank review prevents accidentally sending an unrecognized password or mnemonic.
        reviewText = ""
        // Only known search vocabulary can be prefilled, never arbitrary user strings.
        if let safe = publicSearchDescription(text) { reviewText = safe }
        focused = false; reviewShown = true
    }
    private func publicSearchDescription(_ text: String) -> String? {
        guard PassIntelligencePolicy.isRetrieval(text), !PassIntelligencePolicy.restricted(text) else { return nil }
        let words = Set(PassLanguage.tokens(text))
        let known = PassChatCapture.services.filter { $0.words.contains(where: { words.contains($0) }) }
        guard known.count == 1, let service = known.first else { return nil }
        return "Search my local vault for items related to the public service " + service.title + "."
    }
    private func classifyAccount(_ account: PassChatCapture.Account, project: String?) {
        var record = SpyderIDRecord(kind: .passwords)
        record.title = account.title; record.website = account.website; record.username = account.username; record.password = account.password
        record.categoryLabel = "Account"; record.searchDescription = project
        let service = PassChatCapture.services.first { $0.host == account.website }?.title ?? "Account"
        classify(record, descriptor: "Capture an account for public service " + service + ". Category: Account.")
    }
    private func classify(_ record: SpyderIDRecord, descriptor: String) {
        guard PassChatGPTRoute.current() != nil, UserDefaults.standard.string(forKey: "spyder.pass.chatgpt.selected.v1") != nil else { saveCandidate(record); return }
        sendCloud(input: descriptor, original: "", candidate: record)
    }
    private func saveCandidate(_ record: SpyderIDRecord) {
        if record.kind == .passwords && record.username.isEmpty {
            proposedRecord = record; proposedOCR = false; return
        }
        if record.kind == .notes, let old = store.records.first(where: { $0.kind == .notes && $0.title == record.title && $0.note == record.note && $0.categoryLabel == record.categoryLabel && $0.fileData == record.fileData }) {
            pending = nil; consumed(); add(sidText("Запись", "Item"), sidText("Эта запись уже сохранена.", "This item is already saved."), ids: [old.id]); return
        }
        if let old = matchingAccount(record) {
            if old.password == record.password { pending = nil; consumed(); add(sidText("Аккаунт", "Account"), sidText("Эта запись уже сохранена.", "This item is already saved."), ids: [old.id]); return }
            proposedRecord = record; proposedReplacement = old; proposedOCR = false; return
        }
        save(record)
    }
    private func cloudSecrets(candidate: SpyderIDRecord? = nil) -> [String] {
        let items = store.records + (candidate.map { [$0] } ?? [])
        return items.flatMap { item in [item.password, item.username, item.sensitiveNote ? item.note : ""] }.filter { !$0.isEmpty }
    }
    private func sendCloud(input: String, original: String, candidate: SpyderIDRecord?, reviewed: Bool = false) {
        guard store.unlocked, store.passVerifiedModel != nil, phase == .active, !UIScreen.main.isCaptured, !processing else { return }
        let secrets = cloudSecrets(candidate: candidate)
        // Automatic requests may only use fixed public descriptions, never arbitrary record fields.
        let fixedCapture = ["Capture an API credential. Category: API key.", "Capture a private note. Category: Note."] + (["Account"] + PassChatCapture.services.map(\.title)).map { "Capture an account for public service " + $0 + ". Category: Account." }
        let approved = candidate != nil ? fixedCapture.contains(input) : (reviewed || publicSearchDescription(original) == input)
        guard approved, PassCloudPrivacy.permits(input, secrets: secrets) else {
            if let candidate { saveCandidate(candidate) }
            else if PassIntelligencePolicy.isRetrieval(original) { searchLocal(original); consumed() }
            else { openReview(original); reviewBlocked = true }
            return
        }
        guard let client = PassChatGPTRoute.current(), let model = UserDefaults.standard.string(forKey: "spyder.pass.chatgpt.selected.v1"), PassChatGPTStatus.validModel(model) else {
            if let candidate { saveCandidate(candidate) } else if PassIntelligencePolicy.isRetrieval(original) { searchLocal(original); consumed() } else { add(sidText("ChatGPT", "ChatGPT"), sidText("Подключи и проверь модель ChatGPT в настройках.", "Connect and verify your ChatGPT model in settings.")); settings = true }; return
        }
        let context = candidate == nil ? PassCloudPrivacy.priorInputs(turns.suffix(4).compactMap(\.cloudInput), secrets: secrets) : []
        let prompt: String
        let previousIDs = candidate == nil ? (turns.last?.records ?? []) : []
        do { prompt = try PassChatPlan.prompt(input: input, context: context, capture: candidate != nil, previousResults: !previousIDs.isEmpty) }
        catch { add("ChatGPT", sidText("Запрос слишком длинный. Сократи текст для ChatGPT.", "Request too long. Shorten the reviewed text.")); return }
        let session = store.passSession; let job = UUID(); jobID = job
        processing = true; focused = false; cloudClient = client; pendingDisplay = candidate == nil ? input : sidText("Сохранить защищённую запись", "Save protected item")
        captureJob = Task { @MainActor in
            defer { if jobID == job { processing = false; captureJob = nil; cloudOperation = nil; cloudClient = nil; pendingDisplay = nil } }
            do {
                var status = try await client.request(.status)
                let deadline = ContinuousClock().now.advanced(by: .seconds(120))
                if status.state == "error" && ["USAGE_LIMIT", "NETWORK_FAILURE", "CLI_FAILED", "INVALID_MODEL_RESPONSE", "STATE_BUSY"].contains(status.code) {
                    let op = UUID(); cloudOperation = op; status = try await client.request(.inspect, operation: op)
                    status = try await client.awaitCompletion(status, operation: op, deadline: deadline)
                }
                if status.state == "unknown" || status.state == "unverified" {
                    if status.state == "unknown" {
                        let op = UUID(); cloudOperation = op; status = try await client.request(.inspect, operation: op)
                        status = try await client.awaitCompletion(status, operation: op, deadline: deadline)
                    }
                    if status.state == "unverified" && status.models.contains(model) {
                        let op = UUID(); cloudOperation = op; status = try await client.request(.test, model: model, operation: op)
                        status = try await client.awaitCompletion(status, operation: op, deadline: deadline)
                    }
                }
                guard status.verified, status.model == model else { throw PassChatGPTError(code: status.working ? "STATE_BUSY" : status.code) }
                try Task.checkCancellation()
                guard jobID == job, store.unlocked, store.passSession == session, phase == .active, !UIScreen.main.isCaptured,
                      PassCloudPrivacy.permits(input, secrets: cloudSecrets(candidate: candidate)),
                      context.allSatisfy({ PassCloudPrivacy.permits($0, secrets: cloudSecrets(candidate: candidate)) }) else { throw PassChatGPTError(code: "PRIVACY_BLOCKED") }
                let operation = UUID(); cloudOperation = operation
                status = try await client.startAsk(model: model, operation: operation, prompt: prompt)
                status = try await client.awaitCompletion(status, operation: operation, deadline: deadline)
                guard !Task.isCancelled, jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                guard status.verified, let raw = status.reply else { throw PassChatGPTError(code: status.code) }
                // Acknowledge the scoped response; the bridge drops it from memory.
                Task { _ = try? await client.request(.cancel, operation: operation) }
                let plan = try PassChatPlan.decode(raw)
                if var record = candidate {
                    guard plan.action == .save else { throw PassChatGPTError(code: "INVALID_MODEL_RESPONSE") }
                    // The model can categorize; it cannot change the local credential, service or identity.
                    if record.kind == .notes, record.categoryLabel == "Note", let category = plan.category, [.note, .quote, .project].contains(category) { record.categoryLabel = category.rawValue }
                    saveCandidate(record)
                } else {
                    // An explicit retrieval request cannot become a save operation or
                    // an unverified answer simply because the model picked the wrong action.
                    if PassIntelligencePolicy.isRetrieval(original), plan.action != .search {
                        searchLocal(original); consumed(); return
                    }
                    switch plan.action {
                    case .chat: add(input, plan.reply ?? sidText("Чем помочь?", "How can I help?"), cloudInput: input, cloudReply: plan.reply, card: plan.card); consumed()
                    case .search:
                        let query = plan.query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let reviewed = input == original
                        // The model may propose a reference into the previous local list,
                        // never an arbitrary record ID. Auto-sanitized queries keep vault scope.
                        if reviewed, plan.scope == .previous {
                            if let position = plan.position { resolveFollowUp(.position(position)); return }
                            guard !previousIDs.isEmpty, !query.isEmpty else {
                                add(input, sidText("Уточни запись из предыдущего списка.", "Specify an item in the previous list.")); consumed(); return
                            }
                        }
                        let pool = reviewed && plan.scope == .previous ? PassContextSearch.scopedRecords(store.records, previous: previousIDs) : store.records
                        let result = PassContextSearch.search(pool, original: original, rewrite: query, allowRewrite: reviewed, semantic: { PassNeuralSearch.results($0, query: $1) })
                        add(input, searchReply(result), ids: result.ids, presentation: plan.presentation); consumed()
                    case .save:
                        // Unclassified text is never saved merely because a model says so.
                        var record = SpyderIDRecord(kind: .notes); record.title = plan.category?.rawValue ?? "Note"; record.note = original; record.privateNote = true; record.categoryLabel = plan.category?.rawValue ?? "Note"
                        proposedRecord = record; proposedOCR = false
                    }
                }
            } catch {
                guard !Task.isCancelled, jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                if let op = cloudOperation { _ = try? await client.request(.cancel, operation: op) }
                guard !Task.isCancelled, jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                if candidate == nil, PassIntelligencePolicy.isRetrieval(original) {
                    let result = PassContextSearch.search(store.records, original: original)
                    add(sidText("Поиск в сейфе", "Search vault"), sidText("ChatGPT недоступен. Выполнен локальный поиск. ", "ChatGPT unavailable. Searched on device. ") + searchReply(result), ids: result.ids); consumed(); return
                }
                let code = (error as? PassChatGPTError)?.code ?? "NETWORK_FAILURE"
                add("ChatGPT", sidText("Не удалось получить ответ. Запись не сохранена. Повтори запрос или сохрани локально.", "Could not get a response. Nothing was saved. Retry or save locally.") + " (" + code + ")")
                if let candidate { proposedRecord = candidate; proposedOCR = false; proposedReplacement = matchingAccount(candidate) }
            }
        }
    }
    private func processNote(_ text: String) {
        guard !PassChatCapture.trim(text).isEmpty, text.count <= 200000 else { return }
        var record = SpyderIDRecord(kind: .notes)
        record.title = sidText("Личная заметка", "Personal note"); record.note = text; record.privateNote = true
        record.categoryLabel = "Note"
        record.searchDescription = PassIntelligencePolicy.projectHint(text)
        save(record)
    }
    private var mediaProposalView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(sidText("Проверь распознанные данные", "Review extracted data"), systemImage: "checkmark.shield").font(.headline)
            Text(sidText("Оригиналы сохраняются локально. Проверь символы, отключи ненужные записи. Совпадающие записи не дублируются; изменённые пароли сохраняются отдельно, без перезаписи.", "Originals stay local. Check characters and deselect unwanted items. Identical records are reused; changed passwords are saved separately, never overwritten.")).font(.footnote)
            if mediaPartial > 0 { Text(sidText("Часть файлов распознана не полностью. Оригиналы сохраняются целиком.", "Some files were only partially analyzed. Originals are preserved in full.")).font(.footnote).foregroundStyle(WalletTheme.secondary) }
            ForEach($mediaDrafts) { $item in
                if item.extracted {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $item.selected) { Label(item.record.title, systemImage: item.record.kind.symbol) }.tint(WalletTheme.accent)
                        if item.selected {
                            Text(sidText("Вложение", "Attachment") + " \(item.sourceIndex + 1)").font(.caption).foregroundStyle(WalletTheme.secondary)
                            if item.record.kind == .passwords {
                                NativePrivateField(sidText("Логин или email", "Username or email"), text: $item.record.username).privacySensitive()
                                mediaSecretField($item.record.password, id: item.id)
                            } else { mediaSecretField($item.record.note, id: item.id) }
                        }
                    }.padding(12).background(WalletTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Label(sidText("Оригинал", "Original") + " \(item.sourceIndex + 1) · " + item.record.title, systemImage: "doc.fill").font(.subheadline)
                }
            }
            Button(sidText("Сохранить выбранное", "Save selected")) { commitMediaBatch() }
                .buttonStyle(SpyderActionButtonStyle(.primary)).disabled(!mediaDrafts.allSatisfy(\.valid))
            Button(sidText("Отмена", "Cancel")) { clearMediaProposal() }.font(.subheadline)
        }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }
    private func mediaSecretField(_ value: Binding<String>, id: UUID) -> some View {
        HStack {
            if mediaVisible.contains(id) { NativePrivateField(sidText("Секрет", "Secret"), text: value).privacySensitive() }
            else { SecureField(sidText("Секрет", "Secret"), text: value).autocorrectionDisabled().textInputAutocapitalization(.never).privacySensitive() }
            Button { if mediaVisible.contains(id) { mediaVisible.remove(id) } else { mediaVisible.insert(id) } } label: {
                Image(systemName: mediaVisible.contains(id) ? "eye.slash" : "eye").frame(width: 44, height: 44)
            }.accessibilityLabel(sidText("Показать или скрыть ввод", "Show or hide entry"))
        }
    }
    private func clearMediaProposal() { mediaDrafts = []; mediaPartial = 0; mediaVisible = []; mediaProgress = nil }
    private func processMedia(_ files: [ComposerAttachment], caption: String) {
        processing = true; focused = false
        let session = store.passSession; let job = UUID(); jobID = job
        captureJob = Task { @MainActor in
            defer { if jobID == job { processing = false; captureJob = nil; mediaProgress = nil } }
            var drafts: [PassMediaBatch.Draft] = []; var partial = 0
            do {
                for (index, file) in files.enumerated() {
                    try Task.checkCancellation()
                    guard jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                    mediaProgress = sidText("Обрабатываю вложение", "Processing attachment") + " \(index + 1)/\(files.count)"
                    let evidence: PassMediaBatch.Evidence
                    do { evidence = try await PassMediaIntelligence.inspect(data: file.data, name: file.name, locale: locale) }
                    catch {
                        try Task.checkCancellation()
                        // Keep the original even when a decoder or OCR fails, without guessing content.
                        evidence = .init(kind: "Document", text: "", name: PassMediaBatch.safeOriginalName(file.name), partial: true)
                    }
                    try Task.checkCancellation()
                    guard jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                    let result = PassMediaBatch.build(data: file.data, evidence: evidence, caption: caption, sourceIndex: index)
                    drafts.append(contentsOf: result.drafts); if result.partial { partial += 1 }
                }
                try Task.checkCancellation()
                guard jobID == job, store.unlocked, store.passSession == session, phase == .active else { return }
                mediaDrafts = drafts; mediaPartial = partial
                // Non-secret attachments can be saved immediately; recognized secrets require review.
                if !drafts.contains(where: \.extracted) { commitMediaBatch() }
            } catch { return }
        }
    }
    private func commitMediaBatch() {
        guard store.unlocked, phase == .active, !mediaDrafts.isEmpty, mediaDrafts.allSatisfy(\.valid) else { return }
        do {
            let selected = mediaDrafts.filter(\.selected).map(\.record)
            let ids = try store.savePassMediaBatch(selected)
            let count = mediaDrafts.filter { !$0.extracted }.count
            let wasPartial = mediaPartial > 0
            clearMediaProposal(); consumed()
            let reply = sidText("Вложений сохранено или уже в сейфе: ", "Attachments saved or already in vault: ") + String(count) + sidText(". Записей: ", ". Items: ") + String(ids.count) + (wasPartial ? sidText(". Анализ части файлов неполный; оригиналы сохранены.", ". Some files were partially analyzed; originals retained.") : ".")
            add(sidText("Сохранить вложения", "Save attachments"), reply, ids: ids, presentation: .collection)
        } catch {
            add(sidText("Вложения", "Attachments"), sidText("Не удалось сохранить пакет. Сейф не изменён. Проверь свободное место и лимит сейфа (30 МБ); можно отменить и уменьшить пакет.", "Batch could not be saved. Vault unchanged. Check free space and the 30 MB vault limit; cancel and reduce the batch."))
        }
    }
    private func matchingAccount(_ record: SpyderIDRecord) -> SpyderIDRecord? {
        guard !record.website.isEmpty, !record.username.isEmpty else { return nil }
        let matches = store.records.filter { $0.kind == .passwords && $0.passkey == nil && $0.website == record.website && $0.username == record.username }
        return matches.count == 1 ? matches.first : nil
    }
    private func save(_ record: SpyderIDRecord, replacingExisting: Bool = false, partial: Bool = false) {
        do {
            if replacingExisting { try store.save(record, replacingExisting: true) } else { try store.save(record) }
            pending = nil; pendingProject = nil; clearProposal(); consumed()
            let reply = partial ? sidText("Оригинал сохранён. Выполнен частичный анализ файла.", "Original saved. File analysis was partial.") : sidText("Сохранено в Spider Pass.", "Saved in Spider Pass.")
            add(sidText("Сохранить защищённую запись", "Save protected item"), reply, ids: [record.id])
        } catch {
            add(sidText("Сохранение", "Save"), sidText("Не удалось сохранить запись. Введённые данные ещё в поле. Проверь и повтори.", "Could not save. Your input is still in the composer. Check and retry."))
        }
    }
    private func clearTransient() {
        voiceJob?.cancel(); voiceJob = nil
        stopJob(); clearProposal(); clearMediaProposal()
        voice.cancel(); draft = ""; attachments = []; pending = nil; pendingProject = nil; focused = false
    }
    private func clear() { store.cancelPassLogoDownloads(); clearTransient(); turns = []; threads = []; historyReady = false; historyShown = false; reviewShown = false; reviewText = ""; reviewOriginal = ""; settings = false; localLibraryShown = false; showQuickCapture = false; protectedEntry = false; restrictedPrompt = false }
}

@MainActor private struct PassProtectedSecretEntry: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var title = "Recovery key"
    @State private var value = ""
    @State private var failed = false
    let save: (String, String) throws -> Void
    var body: some View {
        SIDPage {
            Text(sidText("Защищённый ключ", "Protected key")).font(.largeTitle.bold())
            NativePrivateField(sidText("Название (без секрета)", "Title (no secret)"), text: $title)
            SecureField(sidText("Секрет", "Secret"), text: $value).autocorrectionDisabled().textInputAutocapitalization(.never).padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 20))
            Button(sidText("Сохранить", "Save")) {
                guard store.unlocked, phase == .active else { return }
                do { try save(title, value); value = ""; dismiss() } catch { failed = true }
            }.buttonStyle(SpyderActionButtonStyle(.primary)).disabled(value.isEmpty || title.isEmpty || !store.unlocked)
            if failed { Text(sidText("Не удалось сохранить запись.", "Could not save the record.")).foregroundStyle(WalletTheme.secondary) }
        }.navigationTitle("Spider Pass").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Отмена", "Cancel")) { dismiss() } } }
        .onChange(of: phase) { _, value in if value == .background { self.value = ""; dismiss() } }
        .onChange(of: store.unlocked) { _, open in if !open { value = ""; dismiss() } }
        .onDisappear { value = "" }.privacySensitive().modifier(SIDPrivacyShield())
    }
}

/// The exact same composer and save pipeline in the quick modal, not a second editor.
struct PassQuickCaptureSheet: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SpyderVaultChatView(initialMode: .capture)
                .environmentObject(store)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Закрыть", "Close")) { dismiss() } } }
                .navigationDestination(for: SIDVaultRoute.self) { route in
                    if case .record(let id) = route { SIDRecordView(id: id).environmentObject(store) }
                }
        }.onChange(of: store.unlocked) { _, open in if !open { dismiss() } }
    }
}

/// Stable text-only subtree: unrelated composer, logo and progress updates do not reparse Markdown.
private struct PassStableReplyText: View, Equatable {
    let source: String
    var body: some View {
        Text((try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source))
    }
}
