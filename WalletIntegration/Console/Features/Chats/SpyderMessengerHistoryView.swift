import SwiftUI
import UIKit

/// Search and shared links use only the current persona's verified, already-loaded history.
/// Queries and URLs never leave the device unless the user explicitly opens a link.
struct SpyderMessengerHistoryView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    let peerID: String
    let onSelect: (String) -> Void
    @State private var query = ""
    @State private var owner: String?
    @State private var server: String?
    @State private var mode: Mode = .messages
    @State private var pendingURL: URL?

    private enum Mode: Hashable { case messages, links }
    private struct SharedLink: Identifiable {
        let id: String
        let messageID: String
        let url: URL
    }
    private var currentScope: Bool {
        scenePhase == .active && owner != nil && owner == chat.activePersonaID && server == chat.serverAddress
    }
    private var history: [SpyderServerMessage] {
        guard currentScope else { return [] }
        return (chat.messageByPeer[peerID] ?? []).reversed().filter { $0.verified && (chat.usesCandidateEvents || !$0.text.hasPrefix(SpyderChatReaction.prefix)) }
    }
    private var results: [SpyderServerMessage] {
        history.filter { SpyderMessengerTimeline.matches(chat.usesCandidateEvents ? $0.text : Self.safePreview($0), query: query, verified: $0.verified) }
    }
    private var links: [SharedLink] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return history.flatMap { message -> [SharedLink] in
            guard !message.text.hasPrefix("spyder:") else { return [] }
            return detector.matches(in: message.text, range: NSRange(message.text.startIndex..., in: message.text)).enumerated().compactMap { index, match in
                guard let url = match.url, SpyderMessengerTimeline.isWebLink(url),
                      term.isEmpty || url.absoluteString.localizedCaseInsensitiveContains(term) else { return nil }
                return SharedLink(id: message.id + ":" + String(index), messageID: message.id, url: url)
            }
        }
    }
    static func safePreview(_ message: SpyderServerMessage) -> String {
        guard message.verified else { return "" }
        // A verified sender is not proof that a payment was actually settled.
        if message.text.hasPrefix(SpyderTransferEnvelope.prefix) { return "Перевод · данные требуют проверки" }
        return SpyderPaymentEnvelope.preview(message.text)
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Содержимое переписки", selection: $mode) {
                    Text("Сообщения").tag(Mode.messages)
                    Text("Ссылки").tag(Mode.links)
                }.pickerStyle(.segmented).listRowBackground(Color.clear)
                if mode == .links {
                    Section {
                        if links.isEmpty {
                            ContentUnavailableView("Нет ссылок", systemImage: "link", description: Text("Здесь появятся веб-ссылки из загруженных проверенных сообщений."))
                        }
                        ForEach(links) { link in
                            Button {
                                guard currentScope else { return }; pendingURL = link.url
                            } label: {
                                Label(link.url.absoluteString, systemImage: "link")
                                    .font(.subheadline).lineLimit(3).frame(minHeight: 44)
                            }.contextMenu {
                                Button("Показать сообщение") { select(link.messageID) }
                                Button("Скопировать ссылку") {
                                    guard currentScope else { return }
                                    UIPasteboard.general.setItems([["public.utf8-plain-text": link.url.absoluteString]],
                                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                                }
                            }
                        }
                    } footer: { Text("Ссылки не загружаются автоматически. Открытие внешнего сайта требует подтверждения.") }
                } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView("Поиск по переписке", systemImage: "magnifyingglass",
                        description: Text("Введите текст. Поиск выполняется только в загруженных проверенных сообщениях."))
                } else if results.isEmpty {
                    ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass",
                        description: Text("Попробуйте другой запрос. Более ранние сообщения могут отсутствовать на сервере."))
                } else {
                    ForEach(results) { message in
                        Button { select(message.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(chat.isOutgoing(message) ? "Вы" : "Собеседник").font(.caption.weight(.medium))
                                    Spacer()
                                    if let date = SpyderMessengerTimeline.date(message.created_at) {
                                        Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                    }
                                }.foregroundStyle(WalletTheme.secondary)
                                Text(chat.usesCandidateEvents ? message.text : Self.safePreview(message)).font(.body).lineLimit(3)
                                    .foregroundStyle(WalletTheme.ink)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Поиск в чате")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Сообщения и ссылки")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .alert("Открыть внешний сайт?", isPresented: Binding(get: { pendingURL != nil }, set: { if !$0 { pendingURL = nil } }), presenting: pendingURL) { url in
                Button("Открыть") { if currentScope && SpyderMessengerTimeline.isWebLink(url) { openURL(url) }; pendingURL = nil }
                Button("Отмена", role: .cancel) { pendingURL = nil }
            } message: { url in Text(url.absoluteString) }
            .onAppear { owner = chat.activePersonaID; server = chat.serverAddress }
            .onChange(of: chat.activePersonaID) { _, _ in close() }
            .onChange(of: chat.serverAddress) { _, _ in close() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { close() } }
        }.spyderNativeSheetChrome()
    }
    private func select(_ id: String) {
        guard currentScope, history.contains(where: { $0.id == id }) else { return }
        onSelect(id); close()
    }
    private func close() { query = ""; pendingURL = nil; dismiss() }
}
