import SwiftUI
import UIKit

// Spyder 2.0 adaptive palette; QR codes and fixed brand artwork keep their own contrast.
enum WalletTheme {
    static let pageInset: CGFloat = 20
    static let cornerRadius: CGFloat = 28
    static let financialCardRadius: CGFloat = 18
    static let financialCardAspect: CGFloat = 85.60 / 53.98
    static let ink = adaptive(0x111111, 0xF5F5F5)
    static let secondary = adaptive(0x616161, 0xAAAAAA)
    static let canvas = adaptive(0xFFFFFF, 0x101010)
    static let surface = adaptive(0xF4F4F4, 0x232323)
    static let divider = adaptive(0x000000, 0xFFFFFF).opacity(0.10)
    static let accent = Color(red: 215.0 / 255, green: 25.0 / 255, blue: 32.0 / 255)
    // White text on red; onInk is reserved for a dynamic ink background.
    static let contrast = Color.white
    static let onInk = canvas
    static let accentText = adaptive(0xD71920, 0xFF686D)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                           green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

enum WalletAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var title: String {
        switch self {
        case .system: "Системная"
        case .light: "Светлая"
        case .dark: "Тёмная"
        }
    }
}

struct WalletCard<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SpyderCardSurface())
    }
}

struct SpyderCardSurface: ViewModifier {
    var radius: CGFloat = WalletTheme.cornerRadius
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.background(WalletTheme.surface, in: ConcentricRectangle(corners: .concentric(minimum: .fixed(radius)), isUniform: true))
                .containerShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content.background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

struct WalletDemoLabel: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "testtube.2")
            Text("DEMO · БЕЗ РЕАЛЬНЫХ СРЕДСТВ")
        }
        .font(.system(.footnote, design: .rounded, weight: .semibold))
        .tracking(0.3)
        .foregroundStyle(WalletTheme.secondary)
    }
}

// UX Stage 1: one action language and touch geometry across Wallet and Chats.
// Buttons do not promise success: business logic and enabled state stay at the call site.
enum SpyderActionKind {
    case primary, secondary, tertiary, destructive

    var foreground: Color {
        switch self {
        case .primary, .destructive: WalletTheme.contrast
        case .secondary, .tertiary: WalletTheme.ink
        }
    }
    var fill: Color {
        switch self {
        case .primary: WalletTheme.accent
        case .secondary: WalletTheme.surface
        case .tertiary: .clear
        case .destructive: .red
        }
    }
}

struct SpyderActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let kind: SpyderActionKind

    init(_ kind: SpyderActionKind = .primary) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .frame(minHeight: kind == .tertiary ? 44 : 52)
            .foregroundStyle(kind.foreground)
            .background(kind.fill, in: Capsule())
            .overlay(Capsule().strokeBorder(kind == .secondary ? WalletTheme.divider : .clear, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

/// A visual choice, not an on/off switch. A selected option stays readable.
struct SpyderChoiceButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(WalletTheme.ink)
            .background(selected ? WalletTheme.canvas : WalletTheme.surface,
                        in: RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: WalletTheme.cornerRadius, style: .continuous)
                .strokeBorder(selected ? WalletTheme.ink : WalletTheme.divider, lineWidth: selected ? 1.5 : 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: WalletTheme.cornerRadius))
    }
}

// Keep old call sites compatible while making their primary actions consistent.
extension View {
    func spyderPrimaryButton() -> some View {
        modifier(SpyderPrimaryButtonStyle())
    }
}

private struct SpyderPrimaryButtonStyle: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .font(.headline)
            .foregroundStyle(WalletTheme.contrast)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(WalletTheme.accent, in: Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// Root-only leading title; the system owns the actual navigation bar and safe areas.
struct SpyderRootTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View {
        Text(title).font(.title2.weight(.bold)).foregroundStyle(WalletTheme.ink)
            .lineLimit(1).minimumScaleFactor(0.75).accessibilityAddTraits(.isHeader)
    }
}

/// ID-1 geometry at standard text sizes; accessible text may grow vertically.
struct SpyderFinancialAspect: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize { content }
        else { content.aspectRatio(WalletTheme.financialCardAspect, contentMode: .fit) }
    }
}
