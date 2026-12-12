import SwiftUI

// Check the actual embedded bundle, not an aspirational setting or a hardcoded demo status.
enum PassSystemExtensions {
    static var autoFillInstalled: Bool { installed("com.spyder.wallet.id.autofill") }
    static var shareInstalled: Bool { installed("com.spyder.wallet.id.share") }
    private static func installed(_ id: String) -> Bool {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return false }
        return files.contains { $0.pathExtension == "appex" && Bundle(url: $0)?.bundleIdentifier == id }
    }
}
struct PassQuickSetupView: View {
    var body: some View {
        SIDPage {
            Image(systemName: "hand.tap").font(.largeTitle).foregroundStyle(WalletTheme.accentText)
            Text(sidText("Быстрый доступ", "Instant access")).font(.largeTitle.bold())
            Text(sidText("Команды открывают защищённый экран Spyder Pass. Они не передают секреты Siri или Shortcuts.", "Shortcuts open the protected Spyder Pass screen. They do not send secrets to Siri or Shortcuts."))
            WalletCard { VStack(alignment: .leading, spacing: 14) {
                Label(sidText("Двойное касание", "Double tap"), systemImage: "iphone") .font(.headline)
                Text(sidText("В «Командах» создайте команду с действием Save in Spyder Pass. В Настройки → Универсальный доступ → Касание → Касание задней панели назначьте её на двойное касание.", "In Shortcuts create a shortcut with Save in Spyder Pass. In Settings → Accessibility → Touch → Back Tap assign it to Double Tap."))
                Divider()
                Label(sidText("Тройное касание", "Triple tap"), systemImage: "magnifyingglass").font(.headline)
                Text(sidText("Назначьте команду Find in Spyder Pass на тройное касание.", "Assign Find in Spyder Pass to Triple Tap."))
            }.font(.subheadline) }
            if #available(iOS 18.0, *) {
                WalletCard { VStack(alignment: .leading, spacing: 10) {
                    Label(sidText("Пункт управления", "Control Center"), systemImage: "slider.horizontal.3").font(.headline)
                    Text(sidText("Добавьте системный элемент «Команда» и выберите созданную команду.", "Add the system Shortcut control and select your saved shortcut.")).font(.subheadline)
                } }
            }
            Text(sidText("iOS не позволяет Spyder Pass рисовать произвольное окно поверх другого приложения. При запуске команды откроется приложение; для сохранения прямо из другого приложения используйте меню «Поделиться» в сборке с расширениями.", "iOS does not allow an arbitrary overlay over another app. A shortcut opens the app; use Share in an extensions-enabled build to save from another app.")).font(.footnote).foregroundStyle(WalletTheme.secondary)
        }.navigationTitle("Instant Access").navigationBarTitleDisplayMode(.inline)
    }
}
