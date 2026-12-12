import SwiftUI
import UIKit

struct SpyderDevnetChatsHomeView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.scenePhase) private var scenePhase
    let onOpen: (WalletContact) -> Void
    let onAdd: () -> Void
    let onTouch: () -> Void
    let isActive: Bool
    var onRootAvailability: ((Bool) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var archiveRevealed = false
    @State private var archived = false
    @State private var showHidden = false
    @State private var pendingDelete: SpyderChatPerson?
    @State private var pendingBlock: SpyderChatPerson?
    @State private var search = ""
    @State private var filter: SpyderMessengerFilter = .all
    @State private var folders: [SpyderMessengerFolder] = []
    @State private var showingFolders = false
    @State private var folderScope: String?
    @State private var editingFolderScope: String?
    @State private var name = ""
    @State private var username = ""
    @State private var visibleInSearch = true
    @AppStorage(SpyderMotionKeys.enabled) private var motionEnabled = true

    private var visibleContacts: [SpyderChatPerson] {
        chat.contacts.filter { person in
            (showHidden || chat.contactPreferences[person.id]?.hidden != true) &&
            (search.isEmpty || person.name.localizedCaseInsensitiveContains(search) ||
             (person.username ?? "").localizedCaseInsensitiveContains(search))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var filtered: [SpyderConversationSummary] {
        chat.conversations.filter { item in
            (showHidden || !item.preferences.hidden) &&
            (item.preferences.archived == true) == archived &&
            (archived || !search.isEmpty || filter.includes(peer: item.id, unread: item.unread_count,
                pinned: item.preferences.pinned == true, folders: folders)) &&
            (search.isEmpty || item.peer.name.localizedCaseInsensitiveContains(search) ||
             (item.peer.username ?? "").localizedCaseInsensitiveContains(search))
        }.sorted { left, right in
            if (left.preferences.pinned == true) != (right.preferences.pinned == true) {
                return left.preferences.pinned == true
            }
            let l = left.lastTimestamp ?? "", r = right.lastTimestamp ?? ""
            return l == r ? left.peer.name.localizedCaseInsensitiveCompare(right.peer.name) == .orderedAscending : l > r
        }
    }

    var body: some View {
        inbox
        .navigationTitle(archived ? "Архив" : "")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Поиск")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if archived { Button("Все чаты") { archived = false; archiveRevealed = false; search = "" } }
                else { SpyderRootHeader(title: "Чаты") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if chat.hasIdentity && !archived {
                    Menu {
                        Button(action: onTouch) { Label("Spyder Touch", systemImage: "iphone.radiowaves.left.and.right") }
                        Button { archived = true; search = "" } label: { Label("Архив", systemImage: "archivebox") }
                        Button { openFolders() } label: { Label("Папки чатов", systemImage: "folder") }
                        if chat.contactPreferences.values.contains(where: { $0.hidden }) {
                            Button(showHidden ? "Скрыть скрытые" : "Показать скрытые") { showHidden.toggle() }
                        }
                    } label: { Image(systemName: "ellipsis").accessibilityLabel("Действия с чатами") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if chat.hasIdentity && !archived { Button(action: onAdd) { Image(systemName: "square.and.pencil") }.accessibilityLabel("Новый чат") }
            }
            ToolbarItem(placement: .topBarTrailing) { if !archived { SpyderRootMark() } }
        }
        .onAppear { reloadFolders(); onRootAvailability?(!archived) }
        .onChange(of: archived) { _, archived in onRootAvailability?(!archived) }
        .onDisappear { onRootAvailability?(false) }
        .onChange(of: chat.activePersonaID) { _, _ in reloadFolders() }
        .onChange(of: chat.serverAddress) { _, _ in reloadFolders() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { showingFolders = false; editingFolderScope = nil }
        }
        .sheet(isPresented: $showingFolders) {
            let expectedScope = editingFolderScope
            SpyderMessengerFolderEditor(contacts: chat.contacts.filter { chat.contactPreferences[$0.id]?.hidden != true },
                onSave: { saveFolders($0, expectedScope: expectedScope) }, folders: folders)
        }
        .task(id: "\(isActive)-\(scenePhase == .active)") {
            guard isActive, scenePhase == .active else { return }
            chat.resumeDecryption()
            await chat.updatePresence(active: true)
            await chat.refresh()
            if chat.usesCandidateEvents {
                for await _ in chat.candidateChanges() {
                    guard !Task.isCancelled, scenePhase == .active, isActive else { break }
                    await chat.refresh()
                }
                return
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(chat.connected ? 10 : 6)) }
                catch { break }
                guard !Task.isCancelled, scenePhase == .active, isActive else { break }
                await chat.updatePresence(active: true)
                await chat.refresh()
            }
        }
        .confirmationDialog("Удалить переписку у тебя?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            if let person = pendingDelete {
                Button("Удалить у меня", role: .destructive) {
                    Task { await chat.conversationAction(peer: person.id, action: "delete") }
                    pendingDelete = nil
                }
            }
            Button("Отмена", role: .cancel) { pendingDelete = nil }
        } message: { Text("История собеседника сохранится. Новое входящее сообщение вернёт чат в список.") }
        .confirmationDialog("Заблокировать контакт?", isPresented: Binding(
            get: { pendingBlock != nil }, set: { if !$0 { pendingBlock = nil } }
        ), titleVisibility: .visible) {
            if let person = pendingBlock {
                Button("Заблокировать " + person.name, role: .destructive) {
                    Task { _ = await chat.block(person.id) }
                    pendingBlock = nil
                }
            }
            Button("Отмена", role: .cancel) { pendingBlock = nil }
        }
        .alert("Spyder Chat", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("Понятно", role: .cancel) { chat.errorMessage = nil }
        } message: { Text(chat.errorMessage ?? "") }
    }

    @ViewBuilder
    private var inbox: some View {
        if #available(iOS 18.0, *) {
            inboxList.onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                guard !archived && search.isEmpty else { return }
                if offset < -72 && chat.conversations.contains(where: { $0.preferences.archived == true }) { archiveRevealed = true }
                else if offset > 24 { archiveRevealed = false }
            }
        } else { inboxList }
    }

    private var inboxList: some View {
        List {
            if !chat.hasIdentity { setup.listRowSeparator(.hidden).listRowBackground(Color.clear) }
            else {
                if !chat.connected {
                    Label("Нет соединения", systemImage: "wifi.slash").font(.footnote).foregroundStyle(WalletTheme.secondary)
                        .listRowSeparator(.hidden)
                }
                if let status = chat.serverStatus, !status.isEmpty {
                    HStack { Text(status).font(.footnote); Spacer(); Button("Повторить") { Task { await chat.refresh() } } }
                }
                if !archived && search.isEmpty {
                    folderBar.listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))
                        .listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
                if archiveRevealed && !archived && search.isEmpty {
                    Button { archived = true } label: { Label("Архив", systemImage: "archivebox") }
                }
                conversationsSection
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .background(WalletTheme.canvas)
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.always)
        .refreshable { await chat.refresh() }
    }

    private var conversationsSection: some View {
        Section {
            if filtered.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(!search.isEmpty ? "Переписки не найдены" : archived ? "Архив пуст" : filter != .all ? "В этой папке пока нет чатов" : "Пока нет переписок").font(.headline)
                    Text(!search.isEmpty ? "Попробуй другое имя или username." : archived ? "Здесь появятся архивированные чаты." : filter != .all ? "Выбери другую папку или измени её состав." : "Пригласи контакт, чтобы начать общение.")
                        .font(.caption).foregroundStyle(WalletTheme.secondary)
                    if !archived && search.isEmpty && filter == .all {
                        Button("Новый чат", action: onAdd)
                            .buttonStyle(SpyderActionButtonStyle(.secondary))
                    }
                }.padding(.vertical, 15).listRowBackground(Color.clear)
            }
            ForEach(filtered) { item in
                conversationRow(item)
                    .listRowInsets(EdgeInsets(top: 1, leading: 16, bottom: 1, trailing: 16))
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 65 }
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { pendingDelete = item.peer } label: {
                            Label("Удалить", systemImage: "trash")
                        }
                        Button {
                            Task { await chat.conversationAction(peer: item.id,
                                action: item.preferences.archived == true ? "unarchive" : "archive") }
                        } label: { Label(item.preferences.archived == true ? "Вернуть" : "Архив", systemImage: "archivebox") }
                            .tint(.gray)
                        Button { toggleMute(item) } label: {
                            Label(item.preferences.muted ? "Звук" : "Без звука", systemImage: "bell.slash")
                        }.tint(.orange)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            Task { await chat.conversationAction(peer: item.id,
                                action: item.preferences.pinned == true ? "unpin" : "pin") }
                        } label: { Label(item.preferences.pinned == true ? "Открепить" : "Закрепить", systemImage: "pin") }
                            .tint(.orange)
                        if item.unread_count > 0 {
                            Button { markConversationRead(item) } label: { Label("Прочитать", systemImage: "message") }.tint(.gray)
                        }
                    }
                    .contextMenu {
                        Button("Открыть и выбрать личность") { open(item.peer) }
                        Button(item.preferences.pinned == true ? "Открепить" : "Закрепить") {
                            Task { await chat.conversationAction(peer: item.id, action: item.preferences.pinned == true ? "unpin" : "pin") }
                        }
                        Button(item.preferences.archived == true ? "Вернуть из архива" : "В архив") {
                            Task { await chat.conversationAction(peer: item.id, action: item.preferences.archived == true ? "unarchive" : "archive") }
                        }
                        if item.unread_count > 0 { Button("Прочитать") { markConversationRead(item) } }
                        Button("Удалить у меня", role: .destructive) { pendingDelete = item.peer }
                        Button(item.preferences.muted ? "Включить уведомления" : "Выключить уведомления") { toggleMute(item) }
                        Button(item.preferences.hidden ? "Показать чат" : "Скрыть чат") {
                            Task { await chat.setContactPreferences(peer: item.id,
                                muted: item.preferences.muted, hidden: !item.preferences.hidden) }
                        }
                        Button("Заблокировать", role: .destructive) { pendingBlock = item.peer }
                    }
            }
        }
    }

    private var folderBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterButton("Все", .all)
                filterButton("Непрочитанные", .unread)
                filterButton("Закреплённые", .pinned)
                ForEach(folders) { folder in filterButton(folder.name, .folder(folder.id)) }
                Button { openFolders() } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }.buttonStyle(.plain).spyderControlGlass().disabled(folderScope == nil).accessibilityLabel("Управление папками")
            }.padding(.vertical, 4)
        }
    }

    private func filterButton(_ title: String, _ value: SpyderMessengerFilter) -> some View {
        Button { filter = value } label: {
            Text(title).font(.subheadline.weight(filter == value ? .semibold : .regular))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(filter == value ? WalletTheme.onInk : WalletTheme.ink)
                .background(filter == value ? WalletTheme.ink : WalletTheme.surface, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    private func openFolders() {
        guard let folderScope else { return }
        editingFolderScope = folderScope
        showingFolders = true
    }

    private func reloadFolders() {
        let nextScope = SpyderMessengerFolderStore.key(persona: chat.activePersonaID, server: chat.serverAddress)
        guard nextScope != folderScope else { return }
        showingFolders = false; editingFolderScope = nil
        filter = .all; search = ""; showHidden = false; archived = false; archiveRevealed = false
        pendingDelete = nil; pendingBlock = nil
        folderScope = nextScope
        folders = SpyderMessengerFolderStore.load(persona: chat.activePersonaID, server: chat.serverAddress)
    }

    private func saveFolders(_ value: [SpyderMessengerFolder], expectedScope: String?) -> Bool {
        guard scenePhase == .active, let folderScope, expectedScope == editingFolderScope, expectedScope == folderScope, folderScope == SpyderMessengerFolderStore.key(persona: chat.activePersonaID, server: chat.serverAddress),
              SpyderMessengerFolderStore.save(value, persona: chat.activePersonaID, server: chat.serverAddress) else { return false }
        folders = value
        if case .folder(let id) = filter, !value.contains(where: { $0.id == id }) { filter = .all }
        return true
    }

    private func open(_ person: SpyderChatPerson) {
        onOpen(WalletContact(id: person.id, name: person.name,
            handle: person.username.map { "@" + $0 } ?? "", letter: String(person.name.prefix(1)), preview: "", time: ""))
    }

    private func markConversationRead(_ item: SpyderConversationSummary) {
        let owner = chat.activePersonaID
        Task {
            await chat.loadMessages(peer: item.id)
            guard owner == chat.activePersonaID, scenePhase == .active, isActive else { return }
            let ids = (chat.messageByPeer[item.id] ?? []).filter { $0.verified && $0.recipient_id == owner && $0.read_at == nil }.map(\.id)
            // The existing server acknowledgement accepts at most 100 IDs.
            for start in stride(from: 0, to: ids.count, by: 100) {
                guard owner == chat.activePersonaID, scenePhase == .active, isActive else { return }
                await chat.markRead(peer: item.id, visibleIDs: Set(ids[start..<min(start + 100, ids.count)]))
            }
            await chat.refresh()
        }
    }

    private func toggleMute(_ item: SpyderConversationSummary) {
        Task { await chat.setContactPreferences(peer: item.id, muted: !item.preferences.muted, hidden: item.preferences.hidden) }
    }

    private func personaLabel(peer: String) -> String {
        guard let owner = chat.activePersonaID,
              let selected = UserDefaults.standard.string(forKey: SpyderChatStore.chatPersonaKey(owner: owner, peer: peer)),
              let person = chat.personaSummary(selected) else { return chat.myName }
        return person.name
    }

    private func conversationRow(_ item: SpyderConversationSummary) -> some View {
        Button { open(item.peer) } label: {
            HStack(spacing: 13) {
                SpyderProfileAvatarView(motion: item.peer.avatar?.motion ?? .quiet,
                    accent: item.peer.avatar?.color ?? .blue, diameter: 52,
                    animate: motionEnabled && !reduceMotion, seed: item.peer.avatar?.seed ?? item.id)
                    .overlay(alignment: .bottomTrailing) {
                        if item.online { Circle().fill(.green).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(WalletTheme.canvas, lineWidth: 2)) }
                    }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.peer.name).font(.headline).lineLimit(1)
                        Spacer()
                        if let timestamp = item.lastTimestamp {
                            Text(SpyderConversationClock.text(timestamp)).font(.caption).foregroundStyle(WalletTheme.secondary)
                        }
                    }
                    HStack {
                        if let message = item.nativeLastMessage, message.sender_id == chat.activePersonaID {
                            SpyderReceiptMark(state: SpyderMessageReceipt(deliveredAt: message.delivered_at, readAt: message.read_at, queued: message.queued == true), accent: WalletTheme.ink)
                        } else if let message = item.last_message, message.sender_id == chat.activePersonaID {
                            SpyderReceiptMark(state: SpyderMessageReceipt(deliveredAt: message.delivered_at,
                                readAt: message.read_at), accent: WalletTheme.ink)
                        }
                        Text(item.typing ? "печатает…" : (chat.conversationPreviews[item.id] ?? "Начать переписку"))
                            .font(.subheadline).foregroundStyle(item.typing ? WalletTheme.ink : WalletTheme.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 3)
                        if item.preferences.muted { Image(systemName: "bell.slash.fill").font(.caption) }
                        if item.preferences.pinned == true { Image(systemName: "pin.fill").font(.caption) }
                        if item.unread_count > 0 {
                            Text(item.unread_count > 99 ? "99+" : String(item.unread_count))
                                .font(.footnote.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 5)
                                .background(WalletTheme.accent, in: Capsule())
                                .accessibilityLabel("Непрочитанных сообщений: " + String(item.unread_count))
                        }
                    }
                    if chat.personaIDs.count > 1 {
                        Label(personaLabel(peer: item.id), systemImage: "person.crop.circle")
                            .font(.caption).foregroundStyle(WalletTheme.secondary).lineLimit(1)
                    }
                }
            }
            .foregroundStyle(WalletTheme.ink).padding(.vertical, 8).frame(minHeight: 64).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Создай свой Spyder ID")
                .font(.system(size: 25, weight: .bold)).foregroundStyle(WalletTheme.ink)
            Text("Одно имя и уникальный @username — чтобы тебя могли найти друзья. Адрес кошелька не нужен.")
                .font(.system(size: 14)).foregroundStyle(WalletTheme.secondary)
            if !chat.hasConfiguredServer {
                WalletCard {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Сервис сообщений пока не подключён", systemImage: "wifi.exclamationmark")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Spyder Chat станет доступен после активации сервера сети. Кошелёк и ключи работают независимо от чата.")
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }.foregroundStyle(WalletTheme.ink)
                }
            }
            WalletCard {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Имя для чата").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    TextField("Как тебя зовут?", text: $name).font(.system(size: 16))
                        .foregroundStyle(WalletTheme.ink)
                    Divider()
                    Text("Username · уникальный, публичный").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    TextField("your_username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(.system(size: 16)).foregroundStyle(WalletTheme.ink)
                    Text("3–20 символов: a–z, 0–9, _. Начинай с буквы.")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    Toggle("Показывать мой @username в поиске", isOn: $visibleInSearch)
                        .font(.system(size: 14))
                    Text("Если включено, другие пользователи Spyder смогут найти твой профиль и сразу начать переписку.")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
            }
            if let status = chat.serverStatus, chat.hasConfiguredServer {
                Label(status, systemImage: "network")
                    .font(.footnote).foregroundStyle(WalletTheme.secondary)
            }
            Button {
                Task { await chat.register(name: name, username: username, discoverable: visibleInSearch) }
            } label: {
                Text(chat.working ? "Подключаем…" : "Начать общение").spyderPrimaryButton()
            }.buttonStyle(.plain).disabled(!chat.hasConfiguredServer || chat.working || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || username.count < 3)
            Text("После создания профиля найди друга по @username. Чат появится сразу после подключения. Никогда не делись фразой восстановления.")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.spyderReveal(0.08)
    }

}
