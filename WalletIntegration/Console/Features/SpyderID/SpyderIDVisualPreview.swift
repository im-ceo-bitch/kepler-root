import SwiftUI
import NativeComposerKit
import UIKit
import UniformTypeIdentifiers
import PDFKit
import AuthenticationServices
import PhotosUI
import VisionKit

// Kept source-compatible with the stage-one WalletHomeView entry point.
struct SpyderIDPreviewEntry: View {
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("spyder pass").font(.title2.weight(.semibold))
                    Spacer()
                    Image(systemName: "lock").accessibilityHidden(true)
                }
                Text(sidText("Пароли, документы и заметки", "Passwords, documents and notes")).font(.subheadline)
                HStack {
                    Text(sidText("Открыть сейф", "Open vault"))
                    Spacer()
                    Image(systemName: "arrow.up.right").accessibilityHidden(true)
                }.font(.footnote.weight(.medium))
            }
            .padding(20).foregroundStyle(WalletTheme.onInk)
            .background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
        }.buttonStyle(.plain)
    }
}

struct SIDPrivacyShield: ViewModifier {
    @State private var recording = false
    private var obscured: Bool { recording }
    func body(content: Content) -> some View {
        content
            .accessibilityHidden(obscured)
            .allowsHitTesting(!obscured)
            .overlay {
                if obscured {
                    WalletTheme.canvas.ignoresSafeArea()
                        .overlay(Image(systemName: "lock.fill").font(.largeTitle))
                }
            }
            .onAppear { recording = UIScreen.main.isCaptured }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in recording = UIScreen.main.isCaptured }
    }
}

struct SIDPage<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24, content: content)
                .padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(WalletTheme.canvas).foregroundStyle(WalletTheme.ink)
    }
}

enum SIDVaultRoute: Hashable {
#if SPY_EXPERIMENTAL
    case spyFiles
#endif
    case library, catalog(SpyderIDKind?), passkeys, record(UUID), chat, capture, smart(PassSmartCategory), collections, collection(String), data, backup, security, cloud, drive
}

struct SpyderIDVisualPreview: View {
    @EnvironmentObject private var wallet: WalletAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var store: SpyderIDStore
    let openChat: Bool
    let tabRoot: Bool
    let quickRequest: PassQuickRouter.Request?
    let onRootAvailability: ((Bool) -> Void)?
    init(openChat: Bool = false, tabRoot: Bool = false, quickRequest: PassQuickRouter.Request? = nil, onRootAvailability: ((Bool) -> Void)? = nil, store: SpyderIDStore) {
        self.store = store
        self.openChat = openChat; self.tabRoot = tabRoot; self.quickRequest = quickRequest; self.onRootAvailability = onRootAvailability
    }
    @State private var handledQuickID: UUID?
    @State private var chatOpened = false
    @State private var quickSheet = false
    @State private var unlockJob: Task<Void, Never>?
    @State private var connectShown = false
    @State private var openAfterConnection = false
    @State private var openLibraryAfterUnlock = false
    @State private var query = ""
    @State private var path: [SIDVaultRoute] = []
    @State private var editor: SpyderIDRecord?
    private var matches: [SpyderIDRecord] { SIDVaultCatalog.match(store.records, category: nil, query: query) }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var menuRootAvailable: Bool { tabRoot && path.isEmpty && editor == nil && !quickSheet && !store.busy && !connectShown }
    var body: some View {
        // A concrete container owns lifecycle. Group would distribute onDisappear
        // to the locked/unlocked branches and can relock during their replacement.
        ZStack {
            if store.unlocked {
                NavigationStack(path: $path) {
                    SpyderVaultChatView(root: tabRoot, onLock: reset)
                        .environmentObject(store)
                        .onAppear { SpyderPassUnlockTrace.mark("home-mounted") }
                        .navigationTitle(tabRoot ? "" : "Spider Pass").navigationBarTitleDisplayMode(.inline)
                        .toolbar(tabRoot ? .hidden : .visible, for: .navigationBar)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                if !tabRoot { Button(sidText("Закрыть", "Close")) { reset(); dismiss() } }
                            }
                            ToolbarItem(placement: .topBarTrailing) { if !tabRoot { passActions } }
                        }
                        .navigationDestination(for: SIDVaultRoute.self) { route in
                            Group {
                                switch route {
                                case .library: SIDPage { vault }.navigationTitle(sidText("Библиотека", "Library")).environmentObject(store)
                                case .catalog(let kind): SIDCatalogPage(category: kind).environmentObject(store)
                                case .passkeys: SIDCatalogPage(category: nil, passkeysOnly: true).environmentObject(store)
                                case .record(let id): SIDRecordView(id: id).environmentObject(store)
                                case .chat: SpyderVaultChatView().environmentObject(store)
                                case .capture: SpyderVaultChatView(initialMode: .capture).environmentObject(store)
                                case .smart(let smart): SIDCatalogPage(category: nil, smart: smart).environmentObject(store)
                                case .collections: SIDPassCollectionsView().environmentObject(store)
                                case .collection(let label): SIDCatalogPage(category: nil, collection: label).environmentObject(store)
                                case .data: SpyderPassDataView().environmentObject(store)
                                case .backup: PassTransferView().environmentObject(store)
                                case .cloud: PassCloudView().environmentObject(store)
                                case .drive: PassDriveView().environmentObject(store)
                                case .security: SIDSettingsView().environmentObject(store).environmentObject(wallet)
#if SPY_EXPERIMENTAL
                                case .spyFiles: SpyFileView().environmentObject(wallet)
#endif
                                }
                            }.toolbar(.hidden, for: .tabBar).toolbar(.visible, for: .navigationBar)
                        }
                }
            } else {
                // Locked shell is never a destination host. Face ID cannot mutate a live
                // navigation tree containing secret-bearing destinations or editors.
                SIDPage {
                    if tabRoot {
                        SpyderRootInlineHeader(title: "Сейф")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !tabRoot { Button(sidText("Закрыть", "Close")) { reset(); dismiss() }.frame(minHeight: 44) }
                    if store.passVerifiedModel == nil && !store.busy {
                        PassProviderCards(checking: store.passConnectionChecking, connect: { connectShown = true }, library: { openVault(library: true) })
                        if let error = store.error { Text(error).foregroundStyle(.red).font(.footnote) }
                    } else {
                        locked
                    }
                }
            }
        }
        .tint(WalletTheme.ink)
        .onChange(of: menuRootAvailable, initial: true) { _, available in onRootAvailability?(available) }
        .onDisappear { onRootAvailability?(false) }
        .privacySensitive().modifier(SIDPrivacyShield())
        .sheet(isPresented: $connectShown, onDismiss: {
            if store.passVerifiedModel != nil && !store.unlocked {
                if scenePhase == .active { openVault() } else { openAfterConnection = true }
            }
        }) { NavigationStack { PassChatGPTSettingsView(connectionOnly: true).environmentObject(store) }.spyderNativeSheetChrome() }
        .task(id: scenePhase) {
            guard scenePhase == .active, !connectShown else { return }
            await store.refreshPassConnection()
        }
        .sheet(isPresented: $quickSheet) { PassQuickCaptureSheet().environmentObject(store).spyderNativeSheetChrome() }
        .sheet(item: $editor) { value in SIDEditView(initial: value).environmentObject(store).environmentObject(wallet).spyderNativeSheetChrome() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { reset() }
            if phase == .active && openAfterConnection && !connectShown {
                openAfterConnection = false
                if store.passVerifiedModel != nil && !store.unlocked { openVault() }
            }
            // Do not synchronously reread/decrypt the vault as Face ID returns to active.
            // Extension writes are reconciled by the next authenticated open.
        }
        .onChange(of: store.unlocked) { _, unlocked in
            if !unlocked { path = []; editor = nil; query = ""; chatOpened = false; quickSheet = false }
            else if openLibraryAfterUnlock {
                openLibraryAfterUnlock = false
                if let request = quickRequest, request.mode == .library { handledQuickID = request.id }
                path = [.library]
            }
            else if let request = quickRequest, request.id != handledQuickID, Date().timeIntervalSince(request.date) < 120 {
                Task { @MainActor in await Task.yield(); routeQuick(request) }
            }
            else if openChat && !chatOpened && !tabRoot {
                chatOpened = true
                Task { @MainActor in
                    await Task.yield()
                    if store.unlocked && chatOpened { path = [] }
                }
            }
        }
        .onChange(of: quickRequest) { _, request in if let request { routeQuick(request) } }
        .onDisappear {
            unlockJob?.cancel(); unlockJob = nil
            if !tabRoot || !store.unlocked { store.lock() }
        }
        .onAppear { if let request = quickRequest { routeQuick(request) } }
        .onChange(of: wallet.unlocked) { _, open in if !open { reset() } }
        .onChange(of: wallet.identityBinding) { _, binding in
            if store.unlocked && store.binding != binding { reset() }
        }
    }
    private func openVault(library: Bool = false) {
        guard !store.busy, !store.unlocked, scenePhase == .active else { return }
        openLibraryAfterUnlock = library
        let ticket: SpyderPassOpenTicket
        do { ticket = try wallet.passOpenTicket() }
        catch { store.error = error.localizedDescription; return }
        unlockJob?.cancel(); unlockJob = Task {
            await store.unlock(accounts: ticket.accounts) { binding in
                wallet.canPublishPass(ticket, binding: binding, foreground: scenePhase != .background)
            }
            if store.unlocked { wallet.refreshIdentityBinding() }
        }
    }
    private func routeQuick(_ request: PassQuickRouter.Request) {
        guard handledQuickID != request.id, Date().timeIntervalSince(request.date) < 120 else { return }
        if !store.unlocked {
            if request.mode == .library { openVault(library: true) }
            return
        }
        guard store.unlocked, handledQuickID != request.id else { return }
        handledQuickID = request.id; editor = nil; query = ""; path = request.mode == .library ? [.library] : []; quickSheet = request.mode == .capture
    }
    private func reset() { unlockJob?.cancel(); unlockJob = nil; editor = nil; path = []; query = ""; chatOpened = false; quickSheet = false; store.lock() }
    private var passActions: some View {
        HStack(spacing: 12) {
            Button { path.append(.capture) } label: {
                Label(sidText("Добавить", "Add"), systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(SpyderActionButtonStyle(.primary)).accessibilityLabel(sidText("Добавить запись", "Add item"))
            Button { reset() } label: { Image(systemName: "lock").frame(width: 48, height: 48).spyderControlGlass() }
                .buttonStyle(.plain).accessibilityLabel(sidText("Заблокировать сейф", "Lock vault"))
        }
    }
    private var locked: some View {
        Group {
            VStack(spacing: 20) {
                Image(systemName: "lock.shield").font(.system(size: 56)).accessibilityHidden(true)
                if store.passVerifiedModel != nil { Text("ChatGPT").font(.title2.bold()) }
                if !tabRoot { Text("Spider Pass").font(.largeTitle.bold()) }
                Text(sidText("Подтвердите доступ к зашифрованным данным. Это не блокировка приложения.", "Confirm access to encrypted data. This is not an app lock."))
                    .foregroundStyle(WalletTheme.secondary)
                Button {
                    openVault(library: openLibraryAfterUnlock)
                } label: {
                    if store.busy { ProgressView().tint(WalletTheme.contrast) }
                    else { Text(sidText("Открыть локальные данные", "Open local data")) }
                }.buttonStyle(SpyderActionButtonStyle()).disabled(store.busy)
                if let error = store.error { Text(error).foregroundStyle(.red).font(.footnote) }
            }.multilineTextAlignment(.center).padding(.vertical, 24)
            Label(sidText("Сейф принадлежит вашему Spyder ID. Для восстановления на другом устройстве сохраните зашифрованную копию.", "Your vault belongs to your Spyder ID. Save an encrypted backup to recover on another device."), systemImage: "iphone")
                .font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private var vault: some View {
        Group {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "lock.shield.fill").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
                Text(sidText("Твоё личное пространство.", "Your private space.")).font(.largeTitle.weight(.semibold))
                Label(store.binding == nil ? sidText("Локальный сейф · без Spyder ID", "Local vault · no Spyder ID") : sidText("Защищено вашим Spyder ID", "Protected by your Spyder ID"), systemImage: "checkmark.shield")
                    .font(.subheadline)
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(WalletTheme.onInk)
                .background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            SpyderVaultSearchField(query: $query, prompt: sidText("Поиск в хранилище", "Search vault"),
                    clearAccessibilityLabel: sidText("Очистить поиск", "Clear search"))
            if !searching {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                    ForEach(SpyderIDKind.allCases) { kind in
                        NavigationLink(value: SIDVaultRoute.catalog(kind)) {
                            categoryTile(kind.title, symbol: kind.symbol, count: store.records.filter { $0.kind == kind && $0.passkey == nil }.count)
                        }.buttonStyle(.plain)
                    }
                    ForEach(PassSmartCategory.allCases) { kind in
                        NavigationLink(value: SIDVaultRoute.smart(kind)) { categoryTile(kind.title, symbol: kind.symbol, count: store.records.filter { kind.contains($0) }.count) }.buttonStyle(.plain)
                    }
                    NavigationLink(value: SIDVaultRoute.passkeys) {
                        categoryTile("Passkeys", symbol: "person.badge.key.fill", count: store.records.filter { $0.passkey != nil }.count)
                    }.buttonStyle(.plain)
                    NavigationLink(value: SIDVaultRoute.catalog(nil)) {
                        categoryTile(sidText("Все записи", "All items"), symbol: "square.grid.2x2", count: store.records.count)
                    }.buttonStyle(.plain)
                }
            }
            NavigationLink(value: SIDVaultRoute.chat) {
                HStack(spacing: 14) {
                    Image(systemName: "lock.bubble.fill").font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pass Intelligence").font(.headline)
                        Text(sidText("Поиск и сохранение данных", "Search and save data")).font(.caption)
                    }
                    Spacer(); Image(systemName: "chevron.right").font(.caption)
                }.foregroundStyle(WalletTheme.onInk).padding(18)
                    .background(WalletTheme.ink, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))
            }.buttonStyle(.plain)
            NavigationLink(value: SIDVaultRoute.collections) {
                HStack { Label(sidText("Коллекции и проекты", "Collections and projects"), systemImage: "folder"); Spacer(); Image(systemName: "chevron.right") }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            }.buttonStyle(.plain)
            NavigationLink(value: SIDVaultRoute.capture) {
                HStack { Label(sidText("Быстро сохранить", "Quick capture"), systemImage: "plus.circle.fill"); Spacer(); Image(systemName: "chevron.right") }.padding(16).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            }.buttonStyle(.plain)
            HStack {
                Text(!searching ? sidText("Недавние", "Recent") : sidText("Результаты", "Results")).font(.title3.weight(.semibold))
                Spacer()
                NavigationLink(value: SIDVaultRoute.catalog(nil)) { Text(sidText("Все", "All")).font(.subheadline).foregroundStyle(WalletTheme.accentText) }
            }
            SIDRecordList(items: searching ? matches : Array(matches.prefix(5)))
            if let error = store.error { Text(error).font(.footnote).foregroundStyle(.red) }
            Divider()
#if SPY_EXPERIMENTAL
            NavigationLink(value: SIDVaultRoute.spyFiles) {
                HStack { Label(sidText("SPY-файлы", "SPY files"), systemImage: "doc.badge.lock"); Spacer(); Image(systemName: "chevron.right").font(.caption) }.frame(minHeight: 52)
            }.buttonStyle(.plain)
#endif
            NavigationLink(value: SIDVaultRoute.data) {
                HStack { Label(sidText("Данные и резервные копии", "Data and backups"), systemImage: "externaldrive"); Spacer(); Image(systemName: "chevron.right").font(.caption) }.frame(minHeight: 52)
            }.buttonStyle(.plain)
            NavigationLink(value: SIDVaultRoute.security) {
                HStack { Label(sidText("Безопасность", "Security"), systemImage: "shield"); Spacer(); Image(systemName: "chevron.right").font(.caption) }.frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }
    private func categoryTile(_ title: String, symbol: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: symbol).font(.title2).foregroundStyle(WalletTheme.accentText)
                Spacer(); Text(String(count)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            Text(title).font(.headline)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
            .accessibilityElement(children: .combine)
    }
}

private struct SIDVaultCatalog {
    static func match(_ records: [SpyderIDRecord], category: SpyderIDKind?, query: String, passkeysOnly: Bool = false) -> [SpyderIDRecord] {
        let scoped = records.filter { item in
            passkeysOnly ? item.passkey != nil : (category == nil || (item.kind == category && item.passkey == nil))
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return scoped.sorted { $0.modified > $1.modified } }
        return PassSearch.results(scoped, query: query)
    }
}

struct SIDCatalogPage: View {
    @EnvironmentObject private var store: SpyderIDStore
    let category: SpyderIDKind?
    var passkeysOnly = false
    var smart: PassSmartCategory? = nil
    var collection: String? = nil
    init(category: SpyderIDKind?, passkeysOnly: Bool = false, smart: PassSmartCategory? = nil, collection: String? = nil) {
        self.category = category; self.passkeysOnly = passkeysOnly; self.smart = smart; self.collection = collection
    }
    private var scopedRecords: [SpyderIDRecord] {
        store.records.filter { item in
            if let smart { return smart.contains(item) }
            if let collection { return item.categoryLabel?.trimmingCharacters(in: .whitespacesAndNewlines) == collection }
            return true
        }
    }
    @State private var query = ""
    @State private var editor: SpyderIDRecord?
    var body: some View {
        SIDPage {
            if store.unlocked {
                SpyderVaultSearchField(query: $query, prompt: sidText("Поиск в хранилище", "Search vault"),
                    clearAccessibilityLabel: sidText("Очистить поиск", "Clear search"))
                if passkeysOnly {
                    Label(PassSystemExtensions.autoFillInstalled ? sidText("Создавайте ключи через системное автозаполнение.", "Create passkeys through system AutoFill.") : sidText("Существующие ключи. Создание через системное расширение пока недоступно.", "Existing keys. Creation through the system extension is currently unavailable."), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                SIDRecordList(items: SIDVaultCatalog.match(scopedRecords, category: category, query: query, passkeysOnly: passkeysOnly),
                              emptyDescription: passkeysOnly ? sidText("Нет сохранённых ключей, соответствующих поиску.", "No saved keys match this search.") : sidText("Добавьте запись или измените поиск.", "Add an item or change your search."))
            }
        }.navigationTitle(passkeysOnly ? "Passkeys" : smart?.title ?? collection ?? category?.title ?? sidText("Все записи", "All items"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if store.unlocked && !passkeysOnly {
                        Button { editor = SpyderIDRecord(kind: category ?? .notes) } label: { Image(systemName: "plus").foregroundStyle(WalletTheme.ink).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel(sidText("Добавить запись", "Add item"))
                    }
                }
            }
            .sheet(item: $editor) { SIDEditView(initial: $0).environmentObject(store).spyderNativeSheetChrome() }
            .onChange(of: store.unlocked) { _, open in if !open { query = ""; editor = nil } }
            .privacySensitive().modifier(SIDPrivacyShield())
    }
}

private struct SIDPassCollectionsView: View {
    @EnvironmentObject private var store: SpyderIDStore
    private var labels: [String] {
        Set(store.records.compactMap { $0.categoryLabel?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    var body: some View {
        SIDPage {
            Text(sidText("Коллекции и проекты", "Collections and projects")).font(.largeTitle.bold())
            Text(sidText("Назначьте записи категорию или название проекта в редакторе. Коллекции объединяют записи без копирования файлов.", "Assign a category or project name in the editor. Collections group items without copying files.")).foregroundStyle(WalletTheme.secondary)
            if labels.isEmpty { ContentUnavailableView(sidText("Нет коллекций", "No collections"), systemImage: "folder") }
            ForEach(labels, id: \.self) { label in
                NavigationLink(value: SIDVaultRoute.collection(label)) {
                    HStack { Image(systemName: "folder.fill").foregroundStyle(WalletTheme.accentText); Text(label).font(.headline); Spacer(); Text(String(store.records.filter { $0.categoryLabel?.trimmingCharacters(in: .whitespacesAndNewlines) == label }.count)).foregroundStyle(WalletTheme.secondary); Image(systemName: "chevron.right") }
                        .padding(16).frame(minHeight: 64).background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                }.buttonStyle(.plain)
            }
        }.navigationTitle(sidText("Коллекции", "Collections")).navigationBarTitleDisplayMode(.inline).privacySensitive().modifier(SIDPrivacyShield())
    }
}

private struct SIDRecordList: View {
    let items: [SpyderIDRecord]
    var emptyDescription = sidText("Добавьте запись или измените поиск.", "Add an item or change your search.")
    var body: some View {
        if items.isEmpty {
            ContentUnavailableView(sidText("Нет записей", "No items"), systemImage: "lock", description: Text(emptyDescription))
        } else {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    NavigationLink(value: SIDVaultRoute.record(item.id)) {
                        HStack(spacing: 12) {
                            PassBrandIcon(brand: PassBrand.resolve(website: item.website, category: item.categoryLabel, title: item.title), symbol: item.passkey == nil ? item.kind.symbol : "person.badge.key.fill", size: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title + (item.isDraft == true ? " · Draft" : "")).font(.headline)
                                Text(item.kind == .passwords ? item.username : (item.fileName ?? item.kind.title)).font(.caption).foregroundStyle(WalletTheme.secondary)
                            }
                            Spacer(minLength: 4); Image(systemName: "chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary)
                        }.padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
            }
        }
    }
}

struct SIDEditView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    @State private var value: SpyderIDRecord
    @State private var importer = false
    @State private var error: String?
    @State private var processing = false
    @State private var ocrTask: Task<Void, Never>?
    @State private var mediaTask: Task<Void, Never>?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var scanning = false
    @State private var scanSession: UUID?
    @State private var importingPhoto = false
    private let replacingExisting: Bool
    init(initial: SpyderIDRecord, replacingExisting: Bool = false) { _value = State(initialValue: initial); self.replacingExisting = replacingExisting }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NativePrivateField(sidText("Название", "Title"), text: $value.title)
                    NativePrivateField(sidText("Описание для поиска (без секретов)", "Search description (no secrets)"), text: Binding(get: { value.searchDescription ?? "" }, set: { value.searchDescription = $0 }), singleLine: false)
                    if value.kind != .documents { NativePrivateField(sidText("Категория или проект", "Category or project"), text: Binding(get: { value.categoryLabel ?? "" }, set: { value.categoryLabel = $0 })) }
                    if let passkey = value.passkey {
                        Label("Passkey", systemImage: "person.badge.key.fill")
                        Text(passkey.relyingParty)
                        Text(value.username)
                        Text(sidText("Ключ и привязку к сайту нельзя изменять вручную.", "The key and website binding cannot be edited manually.")).font(.footnote)
                    } else if value.kind == .passwords {
                        NativePrivateField(sidText("Сайт", "Website"), text: $value.website, keyboardType: .URL)
                        NativePrivateField(sidText("Логин", "Username"), text: $value.username)
                        SecureField(sidText("Пароль", "Password"), text: $value.password).textContentType(.newPassword)
                        Button(sidText("Создать надёжный пароль", "Generate a strong password")) {
                            do { value.password = try SpyderIDCodec.password() } catch { self.error = error.localizedDescription }
                        }
                    } else if value.kind == .documents {
                        if let name = value.fileName { Label(name, systemImage: "doc") }
                        NativePrivateField(sidText("Категория", "Category"), text: Binding(get: { value.categoryLabel ?? "" }, set: { value.categoryLabel = $0 }))
                        Button(sidText("Выбрать PDF или изображение", "Choose PDF or image")) { importer = true }.disabled(processing || importingPhoto)
                        PhotosPicker(selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current) { Label(sidText("Выбрать фото", "Choose photo"), systemImage: "photo") }.disabled(processing || importingPhoto)
                        if VNDocumentCameraViewController.isSupported {
                            Button { scanSession = store.passSession; scanning = true } label: { Label(sidText("Сканировать документ", "Scan document"), systemImage: "doc.viewfinder") }.disabled(processing || importingPhoto)
                        }
                        if importingPhoto { ProgressView() }
                        Text(sidText("Не больше 10 МБ. Файл будет зашифрован внутри сейфа.", "Up to 10 MB. The file will be encrypted inside the vault."))
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                }
                Section(sidText("Заметка", "Note")) {
                    if value.kind == .notes {
                        Toggle(sidText("Секретная запись", "Secret record"), isOn: Binding(get: { value.sensitiveNote }, set: { value.privateNote = $0 }))
                        Text(sidText("Обычные заметки доступны локальному поиску. Секретные — только по названию и описанию.", "Regular notes are included in local search. Secret notes are searchable only by title and description.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                    if value.sensitiveNote {
                        SecureField(sidText("Секретный текст", "Secret text"), text: $value.note).autocorrectionDisabled().textInputAutocapitalization(.never)
                    } else {
                        NativePrivateField(sidText("Текст заметки", "Note text"), text: $value.note, minimumHeight: 120, maximumHeight: 220, singleLine: false)
                    }
                }
                if value.kind == .documents {
                    Section(sidText("Помощник", "Assistant")) {
                        Button(sidText("Распознать текст на устройстве", "Recognize text on device")) {
                            guard let data = value.fileData else { return }; processing = true
                            let session = store.passSession
                            ocrTask?.cancel()
                            ocrTask = Task { @MainActor in
                                defer { processing = false }
                                do {
                                    let text = try await SIDAssistant.extract(data)
                                    guard store.unlocked, store.passSession == session, !Task.isCancelled, value.fileData == data else { return }
                                    if text.isEmpty { error = sidText("Текст не найден. Документ можно сохранить без распознавания.", "No text found. You can save the document without recognition.") }
                                    else { value.recognizedText = text }
                                } catch { if !Task.isCancelled, store.unlocked, store.passSession == session { self.error = error.localizedDescription } }
                            }
                        }.disabled(processing || importingPhoto || value.fileData == nil)
                        if processing { ProgressView() }
                        if let text = value.recognizedText { Text(sidText("Распознано символов", "Recognized characters") + ": " + String(text.count)); Button(sidText("Удалить распознанный текст", "Remove recognized text")) { value.recognizedText = nil } }
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section {
                    Button(sidText("Сохранить", "Save")) {
                        do { try store.save(value, replacingExisting: replacingExisting); dismiss() } catch { self.error = error.localizedDescription }
                    }.disabled(!store.unlocked || processing || importingPhoto)
                }
            }
            .navigationTitle(value.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sidText("Отмена", "Cancel")) { dismiss() } } }
        }.tint(WalletTheme.ink).privacySensitive().modifier(SIDPrivacyShield())
        .fileImporter(isPresented: $importer, allowedContentTypes: [.pdf, .image]) { result in
            guard store.unlocked else { return }
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 10 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 10 * 1024 * 1024 + 1) ?? Data()
                guard data.count <= 10 * 1024 * 1024 else { throw SpyderIDFailure.tooLarge }
                guard PDFDocument(data: data) != nil || UIImage(data: data) != nil else { throw SpyderIDFailure.invalidRecord }
                value.fileData = data; value.fileName = url.lastPathComponent; value.recognizedText = nil
                if value.title.isEmpty { value.title = url.deletingPathExtension().lastPathComponent }
                error = nil
            } catch { self.error = error.localizedDescription }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item, store.unlocked else { return }
            let session = store.passSession; mediaTask?.cancel(); importingPhoto = true
            mediaTask = Task { @MainActor in
                defer { importingPhoto = false; selectedPhoto = nil }
                do {
                    guard let photo = try await item.loadTransferable(type: PassPhotoImport.self) else { throw SpyderIDFailure.invalidRecord }
                    guard store.unlocked, store.passSession == session, !Task.isCancelled else { return }
                    try attach(photo.data, name: photo.name)
                } catch { if !Task.isCancelled, store.unlocked, store.passSession == session { self.error = error.localizedDescription } }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            PassDocumentScanner { result in
                scanning = false
                guard store.unlocked, scanSession == store.passSession, let result else { scanSession = nil; return }; scanSession = nil
                do { try attach(result.get(), name: "Scan.pdf") } catch { self.error = error.localizedDescription }
            }.ignoresSafeArea()
        }
        .onChange(of: store.unlocked) { _, unlocked in if !unlocked { ocrTask?.cancel(); mediaTask?.cancel(); scanning = false; value = SpyderIDRecord(kind: value.kind); dismiss() } }
        .onDisappear { ocrTask?.cancel(); mediaTask?.cancel() }
    }
    private func attach(_ data: Data, name: String) throws {
        guard store.unlocked, data.count <= 10 * 1024 * 1024, (PDFDocument(data: data) != nil || UIImage(data: data) != nil) else { throw SpyderIDFailure.invalidRecord }
        value.fileData = data; value.fileName = name; value.recognizedText = nil
        if value.title.isEmpty { value.title = String(name.prefix(500)) }; error = nil
    }
}

struct SIDRecordView: View {
    let id: UUID
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    @State private var reveal = false
    @State private var authorizing = false
    @State private var accessTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase
    @State private var editing: SpyderIDRecord?
    @State private var deleting = false
    @State private var message: String?
    @State private var exportDocument: SIDTransferDocument?
    @State private var exporting = false
    private var record: SpyderIDRecord? { store.records.first { $0.id == id } }
    var body: some View {
        SIDPage {
            if let record {
                VStack(spacing: 10) {
                    PassBrandIcon(brand: PassBrand.resolve(website: record.website, category: record.categoryLabel, title: record.title), symbol: record.passkey == nil ? record.kind.symbol : "person.badge.key.fill", size: 64)
                    Text(record.title).font(.title.weight(.semibold))
                    Text(record.kind.title).font(.subheadline).foregroundStyle(WalletTheme.secondary)
                }.frame(maxWidth: .infinity)
                if let passkey = record.passkey {
                    WalletCard {
                        VStack(alignment: .leading, spacing: 18) {
                            Label("Passkey", systemImage: "person.badge.key.fill")
                            detail(sidText("Сайт", "Website"), passkey.relyingParty)
                            detail(sidText("Аккаунт", "Account"), record.username)
                            Text(PassSystemExtensions.autoFillInstalled ? sidText("Ключ сохранён. Включите AutoFill в настройках iOS.", "Key stored. Enable AutoFill in iOS Settings.") : sidText("Ключ сохранён. Системное расширение входа пока недоступно.", "Key is stored. The system sign-in extension is not currently available."))
                            Text(passkey.backedUp ? sidText("Ключ включён в экспортированную или восстановленную копию.", "This key was exported or restored in an encrypted backup.") : sidText("Создайте зашифрованную резервную копию, чтобы не потерять доступ при смене телефона.", "Create an encrypted backup to preserve access when changing phones."))
                                .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        }
                    }
                } else if record.kind == .passwords {
                    WalletCard {
                        VStack(alignment: .leading, spacing: 18) {
                            if !record.website.isEmpty { detail(sidText("Сайт", "Website"), record.website); Divider() }
                            if !record.username.isEmpty { detail(sidText("Логин", "Username"), record.username); Divider() }
                            HStack {
                                detail(sidText("Пароль", "Password"), reveal ? record.password : "••••••••••••")
                                Spacer()
                                Button { if reveal { reveal = false } else { authorize(.reveal) } } label: {
                                    Image(systemName: reveal ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44)
                                }.accessibilityLabel(sidText("Показать или скрыть пароль", "Show or hide password")).disabled(authorizing)
                            }
                        }
                    }
                    Button(sidText("Копировать пароль", "Copy password")) { authorize(.copy) }
                        .buttonStyle(SpyderActionButtonStyle()).disabled(authorizing)
                    if !record.username.isEmpty {
                        Button(sidText("Копировать логин", "Copy username")) { copy(record.username) }
                            .buttonStyle(SpyderActionButtonStyle(.secondary))
                    }
                }
                if record.isDraft == true {
                    Text(sidText("Этот пароль создан в Safari. Убедитесь, что регистрация завершена, затем подтвердите сохранение.", "This password was created in Safari. Check that registration completed, then confirm saving."))
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    Button(sidText("Подтвердить сохранение", "Confirm saving")) {
                        var confirmed = record; confirmed.isDraft = false
                        do { try store.save(confirmed, replacingExisting: true) } catch { message = error.localizedDescription }
                    }.buttonStyle(SpyderActionButtonStyle(.secondary))
                }
                if record.fileData != nil && record.sensitiveNote && !reveal {
                    Button(sidText("Открыть вложение", "Unlock attachment")) { authorize(.reveal) }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(authorizing)
                }
                if let data = record.fileData, !record.sensitiveNote || reveal {
                    if PDFDocument(data: data) != nil {
                        SIDPDFView(data: data).frame(height: 420).clipShape(RoundedRectangle(cornerRadius: 16))
                    } else if let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(record.title)
                    } else if PassVideoPreview.supports(record.fileName) {
                        PassVideoPreview(data: data, name: record.fileName ?? "Original.mov")
                    }
                    Text(record.fileName ?? "").font(.footnote).foregroundStyle(WalletTheme.secondary)
                    Button(sidText("Экспортировать документ", "Export document")) {
                        exportDocument = SIDTransferDocument(data: data); exporting = true
                    }.buttonStyle(SpyderActionButtonStyle(.secondary))
                    Text(sidText("Экспортируемая копия не зашифрована сейфом. Вы сами выбираете место сохранения.", "The exported copy is not vault-encrypted. You choose its destination."))
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                if !record.note.isEmpty {
                    if record.sensitiveNote {
                        WalletCard { VStack(alignment: .leading, spacing: 12) {
                            Text(reveal ? record.note : "••••••••••••")
                            Button(reveal ? sidText("Скрыть", "Hide") : sidText("Показать секрет", "Reveal secret")) { if reveal { reveal = false } else { authorize(.reveal) } }.disabled(authorizing)
                            Button(sidText("Копировать секретный текст", "Copy secret text")) { authorize(.copyNote) }.disabled(authorizing)
                        } }
                    } else { WalletCard { Text(record.note).frame(maxWidth: .infinity, alignment: .leading) } }
                }
                if let text = record.recognizedText, !text.isEmpty, !record.sensitiveNote || reveal { DisclosureGroup(sidText("Распознанный текст", "Recognized text")) { Text(text).font(.footnote) } }
                if let message { Text(message).font(.footnote).foregroundStyle(WalletTheme.secondary).accessibilityAddTraits(.updatesFrequently) }
                Button(sidText("Изменить", "Edit")) { if record.sensitiveNote { authorize(.edit) } else { editing = record } }.buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(authorizing)
                Button(sidText("Удалить запись", "Delete item"), role: .destructive) { deleting = true }
                    .frame(minHeight: 44)
            } else {
                ContentUnavailableView(sidText("Запись недоступна", "Item unavailable"), systemImage: "lock", description: Text(sidText("Запись удалена или сейф заблокирован.", "The item was deleted or the vault is locked.")))
            }
        }.navigationTitle(sidText("Запись", "Item")).navigationBarTitleDisplayMode(.inline)
        .privacySensitive().modifier(SIDPrivacyShield())
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .data, defaultFilename: record?.fileName ?? "document") { result in
            exportDocument = nil
            if case .failure(let error) = result { message = error.localizedDescription }
        }
        .sheet(item: $editing) { SIDEditView(initial: $0, replacingExisting: true).environmentObject(store).spyderNativeSheetChrome() }
        .confirmationDialog(sidText("Удалить без возможности восстановления?", "Delete permanently?"), isPresented: $deleting, titleVisibility: .visible) {
            Button(sidText("Удалить", "Delete"), role: .destructive) {
                do { try store.delete(id); dismiss() } catch { message = error.localizedDescription }
            }
            Button(sidText("Отмена", "Cancel"), role: .cancel) {}
        }
        .onChange(of: store.unlocked) { _, unlocked in if !unlocked { clearSensitiveState() } }
        .onChange(of: phase) { _, value in if value == .background { clearSensitiveState() } }
        .onDisappear { clearSensitiveState() }
        .onChange(of: record?.modified) { _, _ in reveal = false }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in if UIScreen.main.isCaptured { clearSensitiveState() } }
        .task(id: reveal) {
            guard reveal else { return }
            do { try await Task.sleep(for: .seconds(30)); try Task.checkCancellation(); reveal = false } catch { }
        }
    }
    private enum SecretAction { case reveal, copy, copyNote, edit }
    private func authorize(_ action: SecretAction) {
        guard !authorizing, let record, store.unlocked, phase == .active, !UIScreen.main.isCaptured else { return }
        authorizing = true
        let expected = record.modified; let session = store.passSession
        accessTask = Task { @MainActor in
            defer { authorizing = false }
            do {
                try await store.authorizeSensitiveAccess()
                guard !Task.isCancelled, store.unlocked, store.passSession == session, phase != .background, !UIScreen.main.isCaptured,
                      let current = self.record, current.modified == expected else { return }
                switch action {
                case .reveal: reveal = true
                case .copy: copy(current.password)
                case .copyNote: copy(current.note)
                case .edit: editing = current
                }
            } catch {
                if !Task.isCancelled { message = sidText("Подтверждение доступа не выполнено.", "Access was not confirmed.") }
            }
        }
    }
    private func clearSensitiveState() {
        accessTask?.cancel(); accessTask = nil; reveal = false; editing = nil; deleting = false; exportDocument = nil; exporting = false; message = nil

    }
    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote).foregroundStyle(WalletTheme.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func copy(_ text: String) {
        guard store.unlocked, phase == .active, !UIScreen.main.isCaptured else { return }
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(30)])
        message = sidText("Скопировано на 30 секунд. Передача на другие устройства отключена.", "Copied for 30 seconds. Cross-device clipboard is disabled.")
    }
}

private struct SIDPDFView: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView(); view.autoScales = true; view.document = PDFDocument(data: data)
        return view
    }
    final class Coordinator { var data: Data? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func updateUIView(_ uiView: PDFView, context: Context) {
        if context.coordinator.data != data {
            context.coordinator.data = data
            uiView.document = PDFDocument(data: data)
        }
    }
    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        uiView.document = nil; coordinator.data = nil
    }
}

struct SIDSettingsView: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Group {
            SIDPage {
                Text(sidText("Защита и доступ", "Protection and access")).font(.largeTitle.weight(.semibold))
                WalletCard {
                    VStack(alignment: .leading, spacing: 16) {
                        Label(sidText("Face ID / код-пароль устройства", "Face ID / device passcode"), systemImage: "faceid")
                        Divider()
                        Label(sidText("Блокировка при уходе в фон", "Lock when app enters background"), systemImage: "lock")
                        Divider()
                        Label(sidText("Зашифрованное хранение на устройстве", "Encrypted on-device storage"), systemImage: "iphone")
                    }
                }
                if store.binding != nil {
                    NavigationLink(sidText("Восстановление через Spyder ID", "Spyder ID recovery")) { SpyderSeedBackupView().environmentObject(store) }
                        .frame(minHeight: 44)
                }
                NavigationLink(sidText("Резервная копия и восстановление", "Backup and restore")) { PassTransferView().environmentObject(store) }
                    .frame(minHeight: 44)
                Label(sidText("Интеллект работает локально", "Intelligence runs on device"), systemImage: "wifi.slash")
                    .frame(minHeight: 44)
                WalletCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(sidText("Расширения iOS", "iOS extensions")).font(.headline)
                        Text(PassSystemExtensions.autoFillInstalled ? sidText("AutoFill: включите Spyder Pass в системных настройках паролей. Названия сайтов и логины могут появляться в системных подсказках.", "AutoFill: enable Spyder Pass in system password settings. Websites and usernames can appear in system suggestions.") : sidText("AutoFill не встроен в текущую сборку. Требуется подписанная сборка с расширениями.", "AutoFill is not embedded in this build. A signed extensions build is required."))
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        Text(PassSystemExtensions.shareInstalled ? sidText("В меню «Поделиться» выберите Spyder Pass.", "Choose Spyder Pass in the system Share sheet.") : sidText("Share Extension не встроен в текущую сборку.", "Share Extension is not embedded in this build."))
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                    }
                }
                NavigationLink { PassQuickSetupView() } label: { Label(sidText("Быстрый доступ", "Quick access"), systemImage: "hand.tap") }.frame(minHeight: 44)
                Button(sidText("Заблокировать сейф", "Lock vault")) { store.lock() }
                    .buttonStyle(SpyderActionButtonStyle())
            }.navigationTitle(sidText("Настройки", "Settings"))

        }.tint(WalletTheme.ink).privacySensitive().modifier(SIDPrivacyShield())
    }
}
