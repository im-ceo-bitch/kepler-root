import SwiftUI
import NativeSplashKit

private struct SpyderMenuActionKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}
extension EnvironmentValues {
    var spyderOpenMenu: (() -> Void)? {
        get { self[SpyderMenuActionKey.self] }
        set { self[SpyderMenuActionKey.self] = newValue }
    }
}

struct SpyderRootMark: View {
    @Environment(\.spyderOpenMenu) private var openMenu
    var dockTarget = false
    var body: some View {
        if let openMenu {
            Button(action: openMenu) { mark }
                .buttonStyle(.plain)
                .accessibilityLabel("Открыть меню")
        } else { mark.accessibilityLabel("Spyder") }
    }
    private var mark: some View {
        Group {
            if dockTarget { SpyderSpiderLogo().frame(width: 32, height: 32).signatureHeaderDockTarget() }
            else { SpyderSpiderLogo().frame(width: 32, height: 32) }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// Left title, independent right-hand brand/menu action.
struct SpyderRootHeader: View {
    let title: String
    var body: some View {
        Text(verbatim: title)
            .font(.largeTitle.bold())
            .foregroundStyle(WalletTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SpyderRootInlineHeader: View {
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            SpyderRootHeader(title: title)
            Spacer(minLength: 8)
            SpyderRootMark()
        }
        .frame(maxWidth: .infinity)
    }
}

struct SpyderSpiderLogo: View {
    var body: some View {
        Image("SpyderLaunchLogo").resizable().renderingMode(.template).scaledToFit()
            .foregroundStyle(WalletTheme.accent)
            .accessibilityHidden(true)
    }
}
