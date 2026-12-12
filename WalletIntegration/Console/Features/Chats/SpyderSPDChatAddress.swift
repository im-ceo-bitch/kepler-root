import SwiftUI

/// Signed chat identity is not proof of address ownership. Explicit confirmation is required.
struct SpyderSPDChatAddress: Codable, Equatable, Identifiable {
    static let prefix = "spyder:spd-address:v1:"
    let address: String
    let genesis: String
    var id: String { genesis + ":" + address }
    var valid: Bool { WalletSpiderDevnetSigner.isValidAddress(address) && genesis.utf8.count == 64 && genesis.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    var payload: String? { guard valid, let data = try? JSONEncoder().encode(self), let text = String(data: data, encoding: .utf8) else { return nil }; return Self.prefix + text }
    static func decode(_ text: String) -> Self? {
        guard text.hasPrefix(prefix), text.utf8.count < 512, let item = try? JSONDecoder().decode(Self.self, from: Data(text.dropFirst(prefix.count).utf8)), item.valid else { return nil }; return item
    }
}
struct SpyderSPDChatShare: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @EnvironmentObject private var spider: SpiderDevnetStore
    @EnvironmentObject private var access: WalletAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let peer: String
    @State private var owner: String?
    @State private var server = ""
    @State private var confirm = false
    @State private var busy = false
    private var value: SpyderSPDChatAddress? {
        guard access.unlocked, spider.walletID == access.activeWalletID, let address = spider.address, let genesis = spider.configuration?.genesisHash else { return nil }
        let item = SpyderSPDChatAddress(address: address, genesis: genesis.lowercased()); return item.valid ? item : nil
    }
    var body: some View {
        NavigationStack {
            List {
                Section { Text("Тестовые SPD · Devnet").font(.headline)
                    if let value { Text(value.address).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Передать адрес собеседнику") { confirm = true }.disabled(busy || phase != .active)
                    } else { Button("Открыть адрес кошелька") { spider.selectAccount(access.activeWalletID); spider.deriveAddress() }.disabled(!access.unlocked || !spider.hasConfiguration || spider.busy) }
                } footer: { Text("Адрес публичный. Собеседник сможет связать его с вашей личностью чата. Это не перевод средств.") }
                if busy { ProgressView() }
            }.navigationTitle("Адрес SPD").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .onAppear { owner = chat.activePersonaID; server = chat.serverAddress }
            .onChange(of: chat.activePersonaID) { _, _ in dismiss() }
            .onChange(of: chat.serverAddress) { _, _ in dismiss() }
            .onChange(of: phase) { _, phase in if phase == .background { confirm = false; dismiss() } }
            .confirmationDialog("Поделиться публичным адресом SPD?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Отправить адрес") { guard owner != nil, owner == chat.activePersonaID, server == chat.serverAddress, phase == .active, let payload = value?.payload else { return }
                    busy = true; Task { let ok = await chat.sendMessage(to: peer, text: payload); busy = false; if ok { dismiss() } }
                }
            }
        }
    }
}
