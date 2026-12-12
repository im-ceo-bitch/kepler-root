import SwiftUI

/// One candidate navigation root shared by Wallet and identity-only mode.
/// The legacy chat setup, invite codes and financial actions are not mounted.
@MainActor struct SpyderCandidateChatsRoot: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.scenePhase) private var phase
    let isActive: Bool
    var onRootAvailability: ((Bool) -> Void)? = nil
    @State private var path: [WalletContact] = []
    @State private var directory = false
    @State private var routeOwner: String?
    @State private var pending: WalletContact?
    @State private var query = ""

    private var ready: Bool {
        chat.candidateReady && access.unlocked && access.sessionReady && access.identityTicket?.identityID == chat.activePersonaID
    }
    private var contacts: [SpyderChatPerson] {
        chat.contacts.filter { person in
            query.isEmpty || person.name.localizedCaseInsensitiveContains(query) || (person.username ?? "").localizedCaseInsensitiveContains(query)
        }.sorted { left, right in
            let l = chat.conversations.first(where: { $0.id == left.id })?.lastTimestamp ?? ""
            let r = chat.conversations.first(where: { $0.id == right.id })?.lastTimestamp ?? ""
            return l == r ? left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending : l > r
        }
    }
    private func permits(_ peer: String) -> Bool {
        SpyderMessengerSessionPolicy.permits(candidate: chat.usesCandidateEvents, ready: ready,
            active: isActive && phase == .active, owner: routeOwner, current: chat.activePersonaID,
            peer: peer, knownPeers: Set(chat.contacts.map(\.id)))
    }
    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if ready { inbox }
                else { unavailable }
            }
            .background(WalletTheme.canvas)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SpyderRootHeader(title: "Чаты") }
                if ready {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { routeOwner = chat.activePersonaID; directory = true } label: {
                            Image(systemName: "square.and.pencil").frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel("Новый чат")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { SpyderRootMark() }
            }
            .navigationDestination(for: WalletContact.self) { contact in
                if permits(contact.id) {
                    ChatDetailView(contact: contact, onBack: { if !path.isEmpty { path.removeLast() } }, onAction: { _ in }, onOpenActivity: {})
                        .environment(\.spyderChatSectionActive, isActive && !directory)
                        .toolbar(.hidden, for: .tabBar)
                } else {
                    ContentUnavailableView("Чат недоступен", systemImage: "lock.shield")
                }
            }
        }
        .sheet(isPresented: $directory, onDismiss: openPending) {
            SpyderCandidateDirectoryView(owner: routeOwner) { person in
                guard permits(person.id) else { return }
                pending = contact(person); directory = false
            }
        }
        .task(id: "\(isActive)-\(phase == .active)-\(ready)-\(chat.activePersonaID ?? "")-\(path.isEmpty)") {
            guard isActive, phase == .active, ready, path.isEmpty else { return }
            for await _ in chat.candidateChanges() {
                guard !Task.isCancelled, isActive, phase == .active, ready, path.isEmpty else { break }
                await chat.refresh()
            }
        }
        .onAppear { onRootAvailability?(path.isEmpty && !directory) }
        .onChange(of: path.isEmpty) { _, empty in onRootAvailability?(empty && !directory) }
        .onChange(of: directory) { _, shown in onRootAvailability?(path.isEmpty && !shown) }
        .onChange(of: chat.activePersonaID) { _, _ in reset() }
        .onChange(of: ready) { _, value in if !value { reset() } }
        .onChange(of: phase) { _, value in if value != .active { reset() } }
        .onChange(of: isActive) { _, value in if !value { reset() } }
        .onDisappear { reset(); onRootAvailability?(false) }
    }
    private var inbox: some View {
        List {
            if contacts.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(query.isEmpty ? "Пока нет переписок" : "Переписки не найдены").font(.headline)
                    Text("Найди собеседника по имени .spyder.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    if query.isEmpty {
                        Button("Новый чат") { routeOwner = chat.activePersonaID; directory = true }
                            .buttonStyle(SpyderActionButtonStyle(.secondary))
                    }
                }.padding(.vertical, 16).listRowBackground(Color.clear)
            }
            ForEach(contacts) { person in
                Button {
                    routeOwner = chat.activePersonaID
                    guard permits(person.id) else { return }
                    path.append(contact(person))
                } label: {
                    HStack(spacing: 12) {
                        SpyderProfileAvatarView(motion: person.avatar?.motion ?? .quiet, accent: person.avatar?.color ?? .blue, diameter: 48, animate: false, seed: person.avatar?.seed ?? person.id)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(person.username ?? person.name).font(.headline).foregroundStyle(WalletTheme.ink)
                            Text(chat.conversationPreviews[person.id] ?? "Начать переписку")
                                .font(.subheadline).foregroundStyle(WalletTheme.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let summary = chat.conversations.first(where: { $0.id == person.id }), summary.unread_count > 0 {
                            Text("\(summary.unread_count)").font(.caption.weight(.semibold))
                                .foregroundStyle(WalletTheme.onInk).padding(8).background(WalletTheme.ink, in: Capsule())
                        }
                    }.frame(minHeight: 54).contentShape(Rectangle())
                }.buttonStyle(.plain).listRowBackground(Color.clear)
            }
        }.listStyle(.plain).scrollContentBackground(.hidden)
            .searchable(text: $query, prompt: "Поиск в чатах")
            .refreshable { await chat.refresh() }
    }
    private var unavailable: some View {
        SIDPage {
            Label("Spider Messenger", systemImage: "message").font(.title2.bold())
            if !SpyderMessengerCutoverPolicy.nativeLinked {
                Text(SpyderMessengerCutoverPolicy.Failure.nativeNotLinked.localizedDescription)
                    .foregroundStyle(WalletTheme.secondary)
                Text("Старый сервер сообщений отключён. Нужна сборка с Rust-движком.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            } else if Bundle.main.url(forResource: "SpyderMessengerNetwork", withExtension: "json") == nil {
                Text("Сетевой профиль Spyder Messenger не включён в сборку.")
                    .foregroundStyle(WalletTheme.secondary)
                Text("Для подключения необходима проверенная конфигурация сети Spyder.")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            } else if chat.candidateStarting { ProgressView("Проверяем Spyder ID и подключаем движок…") }
            else {
                Text(chat.serverStatus ?? "Для подключения нужен зарегистрированный Spyder ID, доверенное устройство и подтверждённое имя .spyder.")
                    .foregroundStyle(WalletTheme.secondary)
                if access.identityTicket != nil {
                    Button("Повторить подключение") { chat.requestCandidateRestart() }
                        .buttonStyle(SpyderActionButtonStyle())
                } else { Text("Проверьте настройки аккаунта во вкладке Spyder ID.").font(.footnote).foregroundStyle(WalletTheme.secondary) }
            }
        }
    }
    private func contact(_ person: SpyderChatPerson) -> WalletContact {
        WalletContact(id: person.id, name: person.username ?? person.name, handle: person.username ?? "", letter: String(person.name.prefix(1)), preview: "", time: "")
    }
    private func openPending() {
        guard let next = pending else { return }; pending = nil
        if permits(next.id) { path = [next] }
    }
    private func reset() { pending = nil; routeOwner = nil; path = []; directory = false; query = "" }
}

/// Only verified name resolution is offered. No legacy invite, QR, nearby
/// connection or server account registration is exposed in the candidate.
@MainActor private struct SpyderCandidateDirectoryView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let owner: String?
    let onOpen: (SpyderChatPerson) -> Void
    @State private var query = ""
    @State private var busy = false
    @State private var notice: String?
    @State private var connection: Task<Void, Never>?
    private var current: Bool { phase == .active && chat.candidateReady && owner != nil && owner == chat.activePersonaID }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Имя .spyder", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                    if chat.searching { ProgressView("Проверяем реестр…") }
                    if busy { ProgressView("Устанавливаем защищённую сессию…") }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(WalletTheme.secondary) }
                    ForEach(chat.searchResults) { person in
                        Button { connect(person) } label: {
                            HStack {
                                Text(person.username ?? person.name).foregroundStyle(WalletTheme.ink)
                                Spacer(); Image(systemName: "message")
                            }.frame(minHeight: 44)
                        }.disabled(busy || !current)
                    }
                    if !chat.searching && !busy && notice == nil && query.count >= 2 && chat.searchResults.isEmpty {
                        Text("Нет результатов в проверенном состоянии реестра. Уточните имя или повторите поиск.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                } footer: { Text("Поиск выполняется по имени, подтверждённому сетью Spyder. Регистрация имени доступна во вкладке Spyder ID.") }
            }
            .navigationTitle("Новый чат").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .task(id: query) {
                guard current else { return }; notice = nil
                // Clear old results immediately, then debounce the new lookup.
                chat.clearCandidateSearch()
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard current, !Task.isCancelled else { return }
                await chat.searchUsers(query)
                if current, !Task.isCancelled, let error = chat.errorMessage { notice = error; chat.errorMessage = nil }
            }
            .onChange(of: current) { _, value in if !value { dismiss() } }
            .onDisappear { connection?.cancel(); chat.clearCandidateSearch() }
        }.spyderNativeSheetChrome()
    }
    private func connect(_ person: SpyderChatPerson) {
        guard current, !busy, let name = person.username else { return }
        if let existing = chat.contacts.first(where: { $0.id == person.id }) { onOpen(existing); return }
        busy = true; notice = nil
        connection = Task {
            defer { busy = false }
            let ok = await chat.inviteUsername(name, expectedIdentity: person.id)
            guard current, !Task.isCancelled else { return }
            if ok, let connected = chat.contacts.first(where: { $0.id == person.id }) { onOpen(connected) }
            else { notice = chat.errorMessage ?? "Не удалось установить защищённую сессию."; chat.errorMessage = nil }
        }
    }
}
