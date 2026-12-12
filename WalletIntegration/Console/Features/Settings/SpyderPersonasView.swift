import SwiftUI

/// Only the active persona owns its contacts, decrypted messages and E2EE keys.
/// The server must not be given a shared device-wide persona identifier.
struct SpyderPersonasView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var showCreate = false
    @State private var newName = ""
    @State private var creating = false
    @State private var previewID: String?
    @State private var switching = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Разные стороны тебя").font(.title.bold())
                Text("Каждая личность имеет отдельный аккаунт, контакты, историю и E2EE-ключи. Переключение не переносит существующие переписки.").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                SpyderPreviewCarousel(previewID: $previewID) {
                        ForEach(chat.personaIDs, id: \.self) { id in
                            if let item = chat.personaSummary(id) {
                                Button { previewID = id } label: {
                                    VStack(spacing: 12) {
                                        SpyderProfileAvatarView(motion: item.avatar?.motion ?? .quiet, accent: item.avatar?.color ?? .blue, diameter: 92, animate: false, seed: item.avatar?.seed ?? "", ringStyle: item.style.ring)
                                        Text(item.name).font(.title2.bold()).lineLimit(2)
                                        Label(item.privacy.title, systemImage: item.privacy.symbol).font(.subheadline)
                                        Text(item.username.isEmpty ? "По приглашению" : "@" + item.username).font(.footnote).foregroundStyle(WalletTheme.secondary)
                                        if id == chat.activePersonaID { Label("Активная личность", systemImage: "checkmark.circle").font(.caption.weight(.semibold)) }
                                        else { Text("Независимая личность").font(.caption).foregroundStyle(WalletTheme.secondary) }
                                    }.padding(20).frame(maxWidth: .infinity)
                                }.buttonStyle(SpyderChoiceButtonStyle(selected: previewID == id))
                                    .modifier(SpyderPreviewCardWidth()).id(id)
                                    .accessibilityAddTraits(chat.activePersonaID == id ? .isSelected : [])
                            }
                        }
                }
                if let id = previewID, id != chat.activePersonaID, chat.personaIDs.contains(id) {
                    Button(switching ? "Переключаем…" : "Переключиться на личность") {
                        switching = true
                        Task {
                            await chat.activatePersona(id)
                            switching = false
                            if chat.activePersonaID == id { dismiss() }
                        }
                    }.buttonStyle(SpyderActionButtonStyle()).disabled(switching || chat.working)
                }
                Button { showCreate = true } label: { Label("Создать приватную личность", systemImage: "plus.circle") }
                    .buttonStyle(SpyderActionButtonStyle(.secondary)).disabled(chat.working || switching || creating || chat.personaIDs.count >= 8)
                Text("Новая личность создаётся в Private; видимость можно изменить в её Spyder ID. Это НЕ гарантия анонимности перед сервером: IP и время запросов могут связывать профили. Push у таких личностей остаётся отключён.").font(.footnote).foregroundStyle(WalletTheme.secondary)
            }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(WalletTheme.canvas).foregroundStyle(WalletTheme.ink)
        .navigationTitle("Мои личности").navigationBarTitleDisplayMode(.inline)
        .onAppear { previewID = chat.activePersonaID }
        .onChange(of: chat.activePersonaID) { _, id in previewID = id }
        .alert("Новая приватная личность", isPresented: $showCreate) {
            TextField("Имя", text: $newName)
            Button("Отмена", role: .cancel) {}
            Button("Создать") {
                Task {
                    creating = true
                    if await chat.createPrivatePersona(name: newName) { dismiss() }
                    creating = false
                }
            }
        } message: { Text("Новый аккаунт получит собственные ключи и код приглашения. Старые сообщения останутся в исходной личности.") }
        .overlay { if creating { ProgressView("Создание личности...") } }
    }
}
