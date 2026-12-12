import SwiftUI
import UIKit

/// Peer metadata comes from Chat v3; fingerprints remain independent E2EE trust data.
/// Neither fabricated presence nor unimplemented media galleries are displayed.
struct SpyderContactProfilePage: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @AppStorage(SpyderMotionKeys.accent) private var accentValue = SpyderSignalAccent.blue.rawValue
    let contact: WalletContact
    let onOpenChat: () -> Void
    let onBlocked: () -> Void
    var onStartPayment: (() -> Void)? = nil
    @State private var confirmBlock = false
    @State private var changingMute = false

    private var peer: SpyderChatPerson? { chat.contacts.first(where: { $0.id == contact.id }) }
    private var accent: Color {
        (SpyderSignalAccent(rawValue: accentValue) ?? .blue).color
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    SpyderProfileAvatarView(motion: peer?.avatar?.motion ?? .quiet,
                        accent: peer?.avatar?.color ?? .blue, diameter: 116,
                        seed: peer?.avatar?.seed ?? "")
                    Text(contact.name)
                        .font(.title.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(contact.handle.isEmpty ? "Username не опубликован" : contact.handle)
                        .font(.subheadline)
                        .foregroundStyle(WalletTheme.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)

                HStack(spacing: 12) {
                    profileAction("Написать", symbol: "message", action: onOpenChat)
                    if let onStartPayment { profileAction("Перевод", symbol: "arrow.up.right", action: onStartPayment) }
                }
                if let preferences = chat.contactPreferences[contact.id] {
                    Button {
                        changingMute = true
                        Task {
                            await chat.setContactPreferences(peer: contact.id, muted: !preferences.muted, hidden: preferences.hidden)
                            changingMute = false
                        }
                    } label: {
                        Label(preferences.muted ? "Включить уведомления" : "Выключить уведомления",
                              systemImage: preferences.muted ? "bell" : "bell.slash")
                            .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                    }.buttonStyle(.plain).disabled(changingMute)
                }

                VStack(alignment: .leading, spacing: 13) {
                    Label("Spyder Network", systemImage: "person.crop.circle")
                        .font(.headline)
                    infoRow("Отображаемое имя", text: contact.name)
                    Divider()
                    infoRow("Username", text: contact.handle.isEmpty ? "Не указан" : contact.handle)
                }
                .padding(19)
                .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))

                if let bio = peer?.bio, !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("О себе", systemImage: "text.alignleft").font(.headline)
                        Text(bio).font(.subheadline)
                    }
                    .padding(19)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))
                }
                if let status = peer?.status, !status.isEmpty {
                    Text(status).font(.subheadline).foregroundStyle(WalletTheme.secondary)
                }
                VStack(alignment: .leading, spacing: 15) {
                    Label("Безопасность переписки", systemImage: "lock.shield")
                        .font(.headline)
                    if let fingerprint = chat.peerFingerprints[contact.id] {
                        Text("Отпечаток криптографического ключа")
                            .font(.footnote).foregroundStyle(WalletTheme.secondary)
                        Text(fingerprint)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                    } else {
                        Text("Отпечаток пока не загружен. Открой чат для получения ключей и сравни отпечаток с собеседником лично.")
                            .font(.subheadline).foregroundStyle(WalletTheme.secondary)
                    }
                    Text("Шифрование само по себе не подтверждает личность человека.")
                        .font(.footnote).foregroundStyle(WalletTheme.secondary)
                }
                .padding(19)
                .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))

                Button(role: .destructive) { confirmBlock = true } label: {
                    Label("Заблокировать контакт", systemImage: "hand.raised")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))
                }
            }
            .padding(20)
        }
        .foregroundStyle(WalletTheme.ink)
        .background(WalletTheme.canvas.ignoresSafeArea())
        .navigationTitle("Профиль контакта")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Spyder", isPresented: Binding(get: { chat.errorMessage != nil }, set: { if !$0 { chat.errorMessage = nil } })) {
            Button("Закрыть", role: .cancel) { chat.errorMessage = nil }
        } message: { Text(chat.errorMessage ?? "") }
        .confirmationDialog("Заблокировать контакт?", isPresented: $confirmBlock) {
            Button("Заблокировать", role: .destructive) {
                Task { if await chat.block(contact.id) { onBlocked() } }
            }
        } message: {
            Text("Контакт будет удалён из доступных переписок. Криптографические ключи кошелька не изменятся.")
        }
    }

    private func profileAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title3.weight(.medium))
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity).frame(minHeight: 62).padding(.vertical, 5)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).spyderControlGlass()
    }

    private func infoRow(_ title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title).foregroundStyle(WalletTheme.secondary)
            Spacer(minLength: 8)
            Text(text).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.subheadline)
    }
}
