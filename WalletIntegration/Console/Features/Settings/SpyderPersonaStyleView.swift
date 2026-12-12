import SwiftUI

/// Avatar customization stays separate from the fixed financial interface.
struct SpyderPersonaStyleView: View {
    @EnvironmentObject private var chat: SpyderChatStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var accent = SpyderSignalAccent.blue
    @State private var motion = SpyderAvatarMotion.quiet
    @State private var style = SpyderPersonaStylePreferences()
    @State private var saving = false
    @State private var notice: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    Text("LIVE PREVIEW").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(.white.opacity(0.7))
                    SpyderProfileAvatarView(motion: motion, accent: accent, diameter: 142,
                        animate: !reduceMotion, seed: chat.myAvatar?.seed ?? "", ringStyle: style.ring)
                    Text(chat.myName.isEmpty ? "Spyder ID" : chat.myName).font(.title2.bold()).foregroundStyle(.white)
                    Text(motion.title + " · " + accent.title).font(.caption).foregroundStyle(.white.opacity(0.75))
                }.padding(20).frame(maxWidth: .infinity).background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
                Text("Анимация").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(SpyderAvatarMotion.allCases) { item in
                        Button { motion = item } label: {
                            VStack(spacing: 8) {
                                SpyderProfileAvatarView(motion: item, accent: accent, diameter: 52, animate: false, seed: chat.myAvatar?.seed ?? "", ringStyle: style.ring)
                                Text(item.title).font(.caption).lineLimit(2)
                            }.frame(maxWidth: .infinity, minHeight: 95).padding(6)
                        }.buttonStyle(SpyderChoiceButtonStyle(selected: motion == item))
                            .accessibilityAddTraits(motion == item ? .isSelected : [])
                    }
                }
                HStack { Text("Цвет аватара").font(.title3.bold()); Spacer(); Text(accent.title).font(.caption).foregroundStyle(WalletTheme.secondary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                    ForEach(SpyderSignalAccent.allCases) { item in
                        Button { accent = item } label: {
                            Circle().fill(item.color).frame(width: 32, height: 32)
                                .overlay { if accent == item { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black).padding(4).background(.white, in: Circle()) } }
                                .frame(minWidth: 44, minHeight: 44)
                        }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityAddTraits(accent == item ? .isSelected : [])
                    }
                }
                Text("Кольцо").font(.title3.bold())
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(SpyderPersonaRingStyle.allCases) { item in
                        Button { style.ring = item } label: { Text(item.title).font(.subheadline).frame(maxWidth: .infinity, minHeight: 48) }
                            .buttonStyle(SpyderChoiceButtonStyle(selected: style.ring == item)).accessibilityAddTraits(style.ring == item ? .isSelected : [])
                    }
                }
                Text("Цвет относится только к аватару. Интерфейс и сообщения остаются нейтральными.").font(.footnote).foregroundStyle(WalletTheme.secondary)
                Button(saving ? "Сохраняем…" : "Сохранить аватар") {
                    saving = true
                    Task {
                        let saved = await chat.savePersonaStyle(style, motion: motion, accent: accent)
                        notice = saved ? "Аватар сохранён" : (chat.errorMessage ?? "Не удалось сохранить")
                        saving = false
                    }
                }.buttonStyle(SpyderActionButtonStyle()).disabled(saving || !chat.hasIdentity)
                if let notice { Text(notice).font(.footnote) }
            }.padding(WalletTheme.pageInset).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(WalletTheme.canvas).foregroundStyle(WalletTheme.ink)
        .navigationTitle("Аватар")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { load() }
        .onChange(of: chat.activePersonaID) { _, _ in load() }
    }
    private func load() {
        accent = chat.myAvatar?.color ?? .blue
        motion = chat.myAvatar?.motion ?? .quiet
        style = chat.personaStyle
        notice = nil
    }
}
