#if os(iOS)
import SwiftUI
import UIKit

private struct DockTargetKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if value == nil { value = nextValue() }
    }
}
private struct DockHiddenKey: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var dockHidesTarget: Bool {
        get { self[DockHiddenKey.self] }
        set { self[DockHiddenKey.self] = newValue }
    }
}
private struct DockTargetModifier: ViewModifier {
    @Environment(\.dockHidesTarget) private var hidden
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1)
            .accessibilityHidden(hidden)
            .anchorPreference(key: DockTargetKey.self, value: .bounds) { $0 }
            .animation(nil, value: hidden)
    }
}
public extension View {
    /// Mark exactly one visible logo, after applying its final size, not the entire header.
    /// The host temporarily hides this view without removing it from layout.
    func signatureHeaderDockTarget() -> some View { modifier(DockTargetModifier()) }
}

/// The same six original layers, composited as one brand mark; usable in the header and overlay.
public struct SignatureDockLogo: View {
    private let artwork: SplashArtwork
    private let tint: Color
    public init(artwork: SplashArtwork = .business, tint: Color = .primary) {
        self.artwork = artwork; self.tint = tint
    }
    public var body: some View {
        ZStack {
            ForEach(artwork.layers.indices, id: \.self) { i in
                artwork.layers[i].renderingMode(.template).resizable().scaledToFit().foregroundStyle(tint)
            }
        }
    }
}

/// Opt-in second launch mode. Mount at a stable root, outside NavigationStack.
/// The host owns neither authentication nor routing. `ready` means the safe route is resolved.
public struct SignatureHeaderDockHost<Logo: View, Content: View>: View {
    private enum Phase: Equatable { case initial, revealed, docking, fading, finished }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .initial
    @State private var started: ContinuousClock.Instant?
    @State private var target: CGRect?
    @State private var flightTarget: CGRect?
    private let ready: Bool
    private let aspectRatio: CGFloat
    private let background: Color
    private let maximumMarkWidth: CGFloat?
    private let label: String
    private let logo: Logo
    private let content: Content

    public init(ready: Bool, aspectRatio: CGFloat = HeaderDockTiming.businessAspectRatio,
                background: Color = Color(uiColor: .systemBackground), accessibilityLabel: String = "Application",
                maximumMarkWidth: CGFloat? = nil,
                @ViewBuilder logo: () -> Logo, @ViewBuilder content: () -> Content) {
        self.ready = ready; self.aspectRatio = aspectRatio; self.background = background
        self.maximumMarkWidth = maximumMarkWidth
        self.label = accessibilityLabel; self.logo = logo(); self.content = content()
    }
    private var finished: Bool { ready && phase == .finished }
    private var uncovering: Bool { ready && (phase == .docking || phase == .fading || phase == .finished) }
    public var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.dockHidesTarget, !finished)
            .allowsHitTesting(finished)
            .accessibilityHidden(!finished)
            .opacity(ready ? 1 : 0)
            .overlayPreferenceValue(DockTargetKey.self) { anchor in
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    let measured = anchor.map { proxy[$0] }.flatMap { HeaderDockTiming.validTarget($0, in: bounds) ? $0 : nil }
                    let center = HeaderDockTiming.launchFrame(in: bounds, aspectRatio: aspectRatio, maximumWidth: maximumMarkWidth ?? 360)
                    let destination = phase == .docking && ready ? (flightTarget ?? center) : center
                    ZStack {
                        if !finished {
                            background.ignoresSafeArea().opacity(uncovering ? 0 : 1)
                            logo
                                .frame(width: destination.width, height: destination.height)
                                .scaleEffect(phase == .initial && !reduceMotion ? 0.94 : 1)
                                .blur(radius: phase == .initial && !reduceMotion ? 8 : 0)
                                .opacity((phase == .initial && !reduceMotion) || (phase == .fading && ready) ? 0 : 1)
                                .position(x: destination.midX, y: destination.midY)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(label))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .allowsHitTesting(!finished)
                    .accessibilityHidden(finished)
                    .onChange(of: measured, initial: true) { _, value in target = value }
                }
            }
            .task(id: ready) { await runLaunch() }
    }

    @MainActor private func runLaunch() async {
        let clock = ContinuousClock()
        if started == nil { started = clock.now }
        if !ready && (phase == .docking || phase == .fading || phase == .finished) {
            withoutAnimation { phase = .revealed; flightTarget = nil }
        }
        if phase == .initial {
            withAnimation(reduceMotion ? nil : .easeOut(duration: HeaderDockTiming.revealDuration)) { phase = .revealed }
        }
        guard ready, phase != .finished, let started else { return }
        if reduceMotion { withoutAnimation { phase = .finished }; return }
        let elapsed = started.duration(to: clock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        do {
            try await Task.sleep(for: .seconds(SplashTiming.remaining(elapsed: seconds, minimum: HeaderDockTiming.minimumDuration)))
            try Task.checkCancellation()
            if let target {
                flightTarget = target
                withAnimation(.timingCurve(0.22, 0.80, 0.22, 1, duration: HeaderDockTiming.flightDuration)) { phase = .docking }
                try await Task.sleep(for: .seconds(HeaderDockTiming.flightDuration))
            } else {
                withAnimation(.easeInOut(duration: HeaderDockTiming.fallbackDuration)) { phase = .fading }
                try await Task.sleep(for: .seconds(HeaderDockTiming.fallbackDuration))
            }
            try Task.checkCancellation()
            withoutAnimation { phase = .finished; flightTarget = nil }
        } catch { return }
    }
    @MainActor private func withoutAnimation(_ changes: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, changes)
    }
}
#endif
