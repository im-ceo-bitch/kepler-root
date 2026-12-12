import SwiftUI
import UIKit

/// Pay-only personalization; never modifies the Wallet brand or semantic error colors.
enum SpyderPayAccent: String, CaseIterable, Identifiable {
    case red, orange, amber, green, teal, cyan, blue, indigo, violet, graphite
    var id: String { rawValue }
    var title: String {
        switch self {
        case .red: return "Красный"
        case .orange: return "Оранжевый"
        case .amber: return "Янтарный"
        case .green: return "Зелёный"
        case .teal: return "Бирюзовый"
        case .cyan: return "Голубой"
        case .blue: return "Синий"
        case .indigo: return "Индиго"
        case .violet: return "Фиолетовый"
        case .graphite: return "Графитовый"
        }
    }
    func title(in language: SpyderPayLanguage) -> String {
        switch self {
        case .red: return language.text(title, "Qizil", "Red")
        case .orange: return language.text(title, "To‘q sariq", "Orange")
        case .amber: return language.text(title, "Qahrabo", "Amber")
        case .green: return language.text(title, "Yashil", "Green")
        case .teal: return language.text(title, "Feruza", "Teal")
        case .cyan: return language.text(title, "Havorang", "Cyan")
        case .blue: return language.text(title, "Ko‘k", "Blue")
        case .indigo: return language.text(title, "Indigo", "Indigo")
        case .violet: return language.text(title, "Binafsha", "Violet")
        case .graphite: return language.text(title, "Grafit", "Graphite")
        }
    }
    private var hex: UInt32 {
        switch self {
        case .red: return 0xC71925
        case .orange: return 0xAD410A
        case .amber: return 0x886000
        case .green: return 0x167443
        case .teal: return 0x006F6A
        case .cyan: return 0x006D94
        case .blue: return 0x1958C5
        case .indigo: return 0x4845B5
        case .violet: return 0x813BA7
        case .graphite: return 0x454545
        }
    }
    var fill: Color { Color(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255) }
    var tint: Color {
        let h = hex
        return Color(uiColor: UIColor { traits in
            let blend: CGFloat = traits.userInterfaceStyle == .dark ? 0.55 : 0
            func channel(_ shift: UInt32) -> CGFloat { CGFloat((h >> shift) & 255)/255 * (1-blend) + blend }
            return UIColor(red: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        })
    }
}
private struct PayAccentKey: EnvironmentKey { static let defaultValue = SpyderPayAccent.red }
extension EnvironmentValues {
    var spyderPayAccent: SpyderPayAccent { get { self[PayAccentKey.self] } set { self[PayAccentKey.self] = newValue } }
}

struct SpyderPayActionStyle: ButtonStyle {
    @Environment(\.spyderPayAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    let primary: Bool
    init(_ primary: Bool = true) { self.primary = primary }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .frame(maxWidth: .infinity).padding(.horizontal, 16).frame(minHeight: 52)
            .foregroundStyle(primary ? Color.white : WalletTheme.ink)
            .background(primary ? accent.fill : WalletTheme.surface, in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

/// Material-only Spider Blur; no Liquid Glass refraction. Used by Pay navigation.
struct SpyderPayBlur: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        content.background {
            if reduceTransparency { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(WalletTheme.surface) }
            else { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.regularMaterial) }
        }
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(WalletTheme.divider, lineWidth: 1))
    }
}

struct SpyderPayAccentPicker: View {
    @Binding var selection: String
    @Environment(\.spyderPayLanguage) private var language
    private let columns = [GridItem(.adaptive(minimum: 52), spacing: 10)]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("Цвет акцента", "Aksent rangi", "Accent color")).font(.title3.bold())
            Text(language.text("Применяется только в Spider Pay", "Faqat Spider Pay uchun", "Applies only to Spider Pay")).font(.subheadline).foregroundStyle(WalletTheme.secondary)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(SpyderPayAccent.allCases) { item in
                    Button {
                        selection = item.rawValue
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        ZStack {
                            Circle().fill(item.fill).frame(width: 40, height: 40)
                            if selection == item.rawValue { Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(.white) }
                        }.frame(minWidth: 44, minHeight: 44)
                    }.buttonStyle(.plain).accessibilityLabel(item.title(in: language))
                        .accessibilityAddTraits(selection == item.rawValue ? .isSelected : [])
                }
            }
            Text((SpyderPayAccent(rawValue: selection) ?? .red).title(in: language)).font(.subheadline.weight(.medium))
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
