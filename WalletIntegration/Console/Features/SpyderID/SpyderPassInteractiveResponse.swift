import SwiftUI
import Charts
import UIKit

/// Reusable display-only renderer adapted from Kelvin. No URLs or model-controlled callbacks.
struct PassInteractiveResponseCard: View {
    let card: PassResponseCard
    @State private var selections: [String: Bool] = [:]
    @State private var selectedLabel: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(card.title).font(.headline).accessibilityAddTraits(.isHeader)
            switch card.kind {
            case .checklist:
                ForEach(card.items, id: \.label) { item in
                    Button { selections[item.label] = !(selections[item.label] ?? item.checked ?? false) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: (selections[item.label] ?? item.checked ?? false) ? "checkmark.circle.fill" : "circle")
                            Text(item.label).strikethrough(selections[item.label] ?? item.checked ?? false)
                            Spacer(minLength: 0)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue((selections[item.label] ?? item.checked ?? false) ? sidText("Отмечено", "Checked") : sidText("Не отмечено", "Not checked"))
                }
                Text(sidText("Отметки действуют только на экране.", "Selections are local to this view.")).font(.caption).foregroundStyle(WalletTheme.secondary)
            case .table:
                ForEach(card.items, id: \.label) { item in
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top) { Text(item.label).fontWeight(.medium); Spacer(minLength: 16); Text(item.text ?? "").multilineTextAlignment(.trailing) }
                        VStack(alignment: .leading, spacing: 4) { Text(item.label).fontWeight(.medium); Text(item.text ?? "") }
                    }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    if item.label != card.items.last?.label { Divider() }
                }
            case .metrics:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), alignment: .leading)], alignment: .leading, spacing: 12) {
                    ForEach(card.items, id: \.label) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.label).font(.caption).foregroundStyle(WalletTheme.secondary)
                            Text(display(item)).font(.title2.weight(.semibold)).monospacedDigit()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            case .bar, .line:
                Chart(card.items, id: \.label) { item in
                    if card.kind == .bar {
                        BarMark(x: .value("Label", item.label), y: .value("Value", item.value ?? 0)).foregroundStyle(WalletTheme.ink.opacity(selectedLabel == nil || selectedLabel == item.label ? 0.85 : 0.25))
                    } else {
                        LineMark(x: .value("Label", item.label), y: .value("Value", item.value ?? 0)).foregroundStyle(WalletTheme.ink)
                        PointMark(x: .value("Label", item.label), y: .value("Value", item.value ?? 0)).foregroundStyle(WalletTheme.ink)
                    }
                }.chartXSelection(value: $selectedLabel).frame(height: 170)
                if let item = card.items.first(where: { $0.label == selectedLabel }) { Text(item.label + ": " + display(item)).font(.subheadline.monospacedDigit()) }
                DisclosureGroup(sidText("Значения", "Values")) {
                    ForEach(card.items, id: \.label) { item in HStack { Text(item.label); Spacer(); Text(display(item)).monospacedDigit() }.font(.caption) }
                }
            }
            Text(sidText("Ответ ChatGPT, не данные сейфа.", "ChatGPT response, not vault data.")).font(.caption).foregroundStyle(WalletTheme.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(WalletTheme.ink)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }
    private func display(_ item: PassResponseCard.Item) -> String {
        (item.value ?? 0).formatted(.number.precision(.fractionLength(0...3))) + (item.unit.map { " " + $0 } ?? "")
    }
}

@MainActor struct PassBrandIcon: View {
    @EnvironmentObject private var store: SpyderIDStore
    let brand: PassBrand?
    let symbol: String
    var size: CGFloat = 48
    var body: some View {
        Group {
            if let brand, let data = store.passLogos[brand.id], let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().padding(9)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: symbol).font(.title2).foregroundStyle(WalletTheme.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WalletTheme.canvas, in: RoundedRectangle(cornerRadius: 12))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
            .task { store.preparePassLogos() }
    }
}

/// Every action resolves the existing local record, never an AI-supplied credential or link.
@MainActor struct PassVaultResponseCard: View {
    @EnvironmentObject private var store: SpyderIDStore
    @Environment(\.scenePhase) private var phase
    let id: UUID
    var compact = false
    @State private var message: String?
    @State private var authorizing = false
    @State private var revealed = false
    @State private var accessTask: Task<Void, Never>?
    private var record: SpyderIDRecord? { store.unlocked ? store.records.first { $0.id == id } : nil }
    private func symbol(_ item: SpyderIDRecord) -> String {
        if item.passkey != nil { return "person.badge.key.fill" }
        switch item.categoryLabel {
        case "Crypto recovery": return "key.horizontal.fill"
        case "API key": return "terminal"
        case "Quote": return "quote.bubble"
        case "Project": return "folder"
        case "Media": return "photo"
        default: return item.kind.symbol
        }
    }
    var body: some View {
        if let item = record {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink(value: SIDVaultRoute.record(id)) {
                    HStack(spacing: 12) {
                        PassBrandIcon(brand: PassBrand.resolve(website: item.website, category: item.categoryLabel, title: item.title), symbol: symbol(item))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Text(item.categoryLabel ?? item.kind.title).font(.caption).foregroundStyle(WalletTheme.secondary)
                            if !compact, let project = item.searchDescription, !project.isEmpty { Text(project).font(.caption).foregroundStyle(WalletTheme.secondary).lineLimit(2) }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(WalletTheme.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint(sidText("Открыть защищённую запись", "Open protected item"))
                if !compact {
                    if item.kind == .passwords && item.passkey == nil {
                        Divider()
                        if !item.username.isEmpty {
                            HStack(alignment: .center) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(sidText("Логин", "Username")).font(.caption).foregroundStyle(WalletTheme.secondary)
                                    Text(item.username).font(.body).textSelection(.disabled).privacySensitive()
                                }
                                Spacer(minLength: 4)
                                Button { copyUsername() } label: { Image(systemName: "doc.on.doc").frame(width: 44, height: 44) }
                                    .buttonStyle(.plain).accessibilityLabel(sidText("Копировать логин", "Copy username"))
                            }
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(sidText("Пароль", "Password")).font(.caption).foregroundStyle(WalletTheme.secondary)
                                if revealed {
                                    Text(item.password).font(.body.monospaced()).textSelection(.disabled).privacySensitive()
                                } else {
                                    Text("••••••••••••").font(.body.monospaced()).accessibilityLabel(sidText("Пароль скрыт", "Password hidden"))
                                }
                            }
                            Spacer(minLength: 4)
                            Button { if revealed { revealed = false } else { authorize(.reveal) } } label: { Image(systemName: revealed ? "eye.slash" : "eye").frame(width: 44, height: 44) }
                                .buttonStyle(.plain).accessibilityLabel(revealed ? sidText("Скрыть пароль", "Hide password") : sidText("Показать пароль", "Reveal password")).disabled(authorizing)
                            Button { authorize(.password) } label: { Image(systemName: "doc.on.doc").frame(width: 44, height: 44) }
                                .buttonStyle(.plain).accessibilityLabel(sidText("Копировать пароль", "Copy password")).disabled(authorizing)
                        }
                    } else if item.kind == .notes && !item.note.isEmpty {
                        Divider()
                        if item.sensitiveNote {
                            Text(revealed ? item.note : "••••••••••••").font(.body).textSelection(.disabled).privacySensitive()
                            HStack {
                                Button { if revealed { revealed = false } else { authorize(.reveal) } } label: {
                                    Label(revealed ? sidText("Скрыть", "Hide") : sidText("Показать", "Reveal"), systemImage: revealed ? "eye.slash" : "eye").frame(minHeight: 44)
                                }.buttonStyle(.plain).disabled(authorizing)
                                Spacer(minLength: 4)
                                Button { authorize(.note) } label: { Image(systemName: "doc.on.doc").frame(width: 44, height: 44) }
                                    .buttonStyle(.plain).accessibilityLabel(sidText("Копировать защищённый текст", "Copy protected text")).disabled(authorizing)
                            }
                        } else {
                            Text(item.note).font(.body).lineLimit(6).privacySensitive()
                        }
                        if item.fileData != nil { Label(sidText("Локальное вложение", "Local attachment"), systemImage: "paperclip").font(.caption).foregroundStyle(WalletTheme.secondary) }
                    } else {
                        if item.passkey != nil { Label("Passkey", systemImage: "person.badge.key.fill").font(.subheadline) }
                        if item.sensitiveNote { Label(sidText("Защищённые данные", "Protected data"), systemImage: "lock").font(.subheadline).foregroundStyle(WalletTheme.secondary) }
                        if item.fileData != nil { Label(sidText("Локальное вложение", "Local attachment"), systemImage: "paperclip").font(.caption).foregroundStyle(WalletTheme.secondary) }
                    }
                    NavigationLink(value: SIDVaultRoute.record(id)) {
                        Label(sidText("Открыть / изменить", "Open / edit"), systemImage: "lock.open").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                            .background(WalletTheme.canvas, in: Capsule())
                    }.buttonStyle(.plain)
                    if authorizing { ProgressView() }
                    if let message { Text(message).font(.caption).foregroundStyle(WalletTheme.secondary).accessibilityAddTraits(.updatesFrequently) }
                }
            }.padding(compact ? 4 : 16).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(WalletTheme.ink)
                .background { if !compact { RoundedRectangle(cornerRadius: WalletTheme.cornerRadius).fill(WalletTheme.surface) } }
                .privacySensitive()
                .onChange(of: phase) { _, value in if value == .background { reset() } }
                .onChange(of: store.unlocked) { _, open in if !open { reset() } }
                .onChange(of: item.modified) { _, _ in reset() }
                .onDisappear { reset() }
                .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in if UIScreen.main.isCaptured { reset() } }
                .task(id: revealed) {
                    guard revealed else { return }
                    do { try await Task.sleep(for: .seconds(30)); try Task.checkCancellation(); revealed = false } catch { }
                }
        } else {
            Text(sidText("Запись недоступна", "Item unavailable")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }
    }
    private enum SecretAction { case reveal, password, note }
    private func copyUsername() {
        guard let item = record, item.kind == .passwords, item.passkey == nil, phase == .active, !UIScreen.main.isCaptured, !authorizing else { return }
        putOnClipboard(item.username)
    }
    private func authorize(_ action: SecretAction) {
        guard let item = record, item.passkey == nil, phase == .active, !UIScreen.main.isCaptured, !authorizing else { return }
        switch action {
        case .password: guard item.kind == .passwords else { return }
        case .note: guard item.kind == .notes && item.sensitiveNote else { return }
        case .reveal: guard item.kind == .passwords || (item.kind == .notes && item.sensitiveNote) else { return }
        }
        let expected = item.modified, session = store.passSession
        authorizing = true; message = nil
        accessTask = Task { @MainActor in
            defer { authorizing = false }
            do {
                try await store.authorizeSensitiveAccess()
                guard !Task.isCancelled, store.unlocked, store.passSession == session, phase != .background, !UIScreen.main.isCaptured,
                      let current = record, current.modified == expected, current.passkey == nil else { return }
                switch action {
                case .reveal: revealed = true
                case .password: putOnClipboard(current.password)
                case .note: putOnClipboard(current.note)
                }
            } catch { if !Task.isCancelled { message = sidText("Доступ не подтверждён.", "Access not confirmed.") } }
        }
    }
    private func putOnClipboard(_ text: String) {
        guard store.unlocked, phase == .active, !UIScreen.main.isCaptured, !text.isEmpty else { return }
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(30)])
        message = sidText("Скопировано на 30 секунд.", "Copied for 30 seconds.")
    }
    private func reset() { accessTask?.cancel(); accessTask = nil; authorizing = false; revealed = false; message = nil }
}
