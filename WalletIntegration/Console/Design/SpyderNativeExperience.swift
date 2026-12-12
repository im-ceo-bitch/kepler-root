import SwiftUI
import NativeComposerKit

/// The native tab bar is owned by the existing TabView. Do not replace the tab
/// hierarchy or add a UIAppearance override. Minimize only on the chat inbox:
/// financial and private workflows must keep their navigation discoverable.
struct SpyderNativeTabPolicy: ViewModifier {
    let allowsMinimization: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(allowsMinimization: Bool = false) { self.allowsMinimization = allowsMinimization }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabBarMinimizeBehavior(
                allowsMinimization && !reduceMotion && !dynamicTypeSize.isAccessibilitySize && horizontalSizeClass == .compact
                ? .onScrollDown : .never
            )
        } else {
            content
        }
    }
}

/// One system glass rendering container per group of neighboring controls.
/// Never apply this to financial data, message bubbles or scrollable content.
struct SpyderNativeControlGroup<Content: View>: View {
    let spacing: CGFloat
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder var body: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Native glass only on functional controls; a solid semantic surface is the
/// legacy/reduced-transparency fallback. No custom blur, shaders or private API.
struct SpyderControlGlass: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var isEnabled

    init(interactive: Bool) { self.interactive = interactive }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.interactive(interactive && isEnabled), in: .capsule)
        } else {
            content.background(WalletTheme.surface, in: Capsule())
        }
    }
}

/// Native bottom surface for a composer. Geometry, focus and callbacks remain
/// owned by the feature. Avoid a background covering the iOS 26 optical effect.
struct SpyderNativeComposer<Content: View>: View {
    let spacing: CGFloat
    let horizontalInset: CGFloat
    private let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(spacing: CGFloat = 10, horizontalInset: CGFloat = WalletTheme.pageInset,
         @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.horizontalInset = horizontalInset
        self.content = content()
    }

    @ViewBuilder var body: some View {
        if reduceTransparency {
            content.padding(.horizontal, horizontalInset).padding(.vertical, 8)
                .background(WalletTheme.canvas)
        } else if #available(iOS 26.0, *) {
            SpyderNativeControlGroup(spacing: spacing) { content }
                .padding(.horizontal, horizontalInset).padding(.vertical, 8)
        } else {
            content.padding(.horizontal, horizontalInset).padding(.vertical, 8)
                .background(.bar)
        }
    }
}

extension View {
    /// System presentation chrome, not a replacement for the feature's sheet
    /// detents, authentication, dismissal handling or transaction confirmation.
    func spyderNativeSheetChrome() -> some View {
        presentationDragIndicator(.visible)
    }

    func spyderControlGlass(interactive: Bool = true) -> some View {
        modifier(SpyderControlGlass(interactive: interactive))
    }
}


/// A single adaptive layout for existing identity and wallet previews. Scrolling
/// changes the preview only; the caller owns explicit authenticated selection.
struct SpyderPreviewCarousel<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var previewID: String?
    private let content: Content

    init(previewID: Binding<String?>, @ViewBuilder content: () -> Content) {
        _previewID = previewID
        self.content = content()
    }

    @ViewBuilder var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) { content }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) { content }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $previewID)
        }
    }
}

struct SpyderPreviewCardWidth: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ViewBuilder func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize { content.frame(maxWidth: .infinity) }
        else { content.containerRelativeFrame(.horizontal) { width, _ in width * 0.92 } }
    }
}

/// Search stays inside the unlocked content. Never replace the NavigationStack's
/// root with a conditional .searchable modifier during an authentication transition.
struct SpyderVaultSearchField: View {
    @Binding var query: String
    let prompt: String
    let clearAccessibilityLabel: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(WalletTheme.secondary)
            NativePrivateField(prompt, text: $query, maximumHeight: 96)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WalletTheme.secondary).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(.plain).accessibilityLabel(clearAccessibilityLabel)
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(WalletTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}
