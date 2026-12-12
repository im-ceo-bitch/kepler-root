import SwiftUI
import UIKit

/// Independent platform shell. The host owns only the mode switch and the session lifetime.
@MainActor
struct SpyderPayRootView: View {
    @ObservedObject var model: SpyderPayModel
    let onMenu: () -> Void
    @AppStorage("spyder.pay.accent.v1") private var accentID = SpyderPayAccent.red.rawValue
    @AppStorage("spyder.pay.language.v1") private var languageID = SpyderPayLanguage.ru.rawValue
    private var language: SpyderPayLanguage { SpyderPayLanguage(rawValue: languageID) ?? .ru }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var accent: SpyderPayAccent { SpyderPayAccent(rawValue: accentID) ?? .red }
    private var selected: SpyderPayTab { SpyderPayTab(page: model.page) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(selected.title(in: language)).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(action: onMenu) {
                    Image("SpyderLaunchLogo").resizable().renderingMode(.template).scaledToFit()
                        .foregroundStyle(accent.tint).frame(width: 32, height: 32).frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(language.text("Открыть меню платформ", "Platformalar menyusini ochish", "Open platform menu")).disabled(model.busy)
            }.padding(.horizontal, WalletTheme.pageInset).padding(.vertical, 6)
            if selected == .profile {
                profile
            } else {
                SpyderPayHomeView(model: model).id(model.sessionGeneration)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        .foregroundStyle(WalletTheme.ink)
        .background(WalletTheme.canvas.ignoresSafeArea())
        .environment(\.spyderPayAccent, accent)
        .environment(\.spyderPayLanguage, language)
        .environment(\.locale, language.locale)
        .tint(accent.tint)
    }
    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(SpyderPayTab.allCases) { tab in
                Button {
                    guard selected != tab || model.page == .card else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) { model.open(tab.page) }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.symbol).font(.system(size: 21, weight: selected == tab ? .semibold : .regular))
                        if !dynamicTypeSize.isAccessibilitySize || selected == tab {
                            Text(tab.title(in: language)).font(.caption2.weight(selected == tab ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(selected == tab ? accent.tint : WalletTheme.secondary)
                        .background(selected == tab ? accent.tint.opacity(0.12) : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(model.busy || (model.merchantMode && tab != .profile))
                    .accessibilityLabel(tab.title(in: language)).accessibilityAddTraits(selected == tab ? .isSelected : [])
            }
        }.padding(5).modifier(SpyderPayBlur()).padding(.horizontal, 12).padding(.bottom, 4)
    }
    private var profile: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label(language.text("Тестовая среда · UZS", "Sinov muhiti · UZS", "Test environment · UZS"), systemImage: "shield.lefthalf.filled").font(.subheadline).foregroundStyle(WalletTheme.secondary)
                if model.merchantMode { SpyderPayBusinessView(model: model).id(model.sessionGeneration) }
                SpyderPaySecurityView(model: model)
                SpyderPaySandboxView(model: model)
                SpyderPayAccentPicker(selection: $accentID)
                VStack(alignment: .leading, spacing: 10) {
                    Text(language.text("Язык приложения", "Ilova tili", "App language")).font(.title3.bold())
                    Picker(language.text("Язык", "Til", "Language"), selection: $languageID) {
                        ForEach(SpyderPayLanguage.allCases) { item in Text(item.title).tag(item.rawValue) }
                    }.pickerStyle(.segmented)
                    Text(language.text("Навигация, история, безопасность и Sandbox переведены. Остальные банковские формы пока на русском.", "Navigatsiya, tarix, xavfsizlik va Sandbox tarjima qilingan. Boshqa bank shakllari hozircha rus tilida.", "Navigation, history, security and Sandbox are translated. Other banking forms are currently in Russian.")).font(.caption).foregroundStyle(WalletTheme.secondary)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            }.padding(WalletTheme.pageInset).frame(maxWidth: 700).frame(maxWidth: .infinity)
        }.scrollIndicators(.hidden)
    }
}
