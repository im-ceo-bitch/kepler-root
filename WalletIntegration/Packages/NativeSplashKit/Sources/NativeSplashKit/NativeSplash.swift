#if os(iOS)
import SwiftUI
import UIKit

/// Six-layer source artwork, or six caller-supplied images on identical transparent canvases.
public struct SplashArtwork {
    public let layers: [Image]
    public init?(layers: [Image]) {
        guard layers.count == SplashTiming.delays.count else { return nil }
        self.layers = layers
    }
    private init(business: Void) {
        layers = SplashTiming.delays.indices.map { Image("BusinessLaunchLayer\($0)", bundle: .module) }
    }
    public static var business: Self { Self(business: ()) }
}

/// Reproduction of BusinessLaunchMark, with injectable brand artwork and colors.
public struct NativeLaunchMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    private let artwork: SplashArtwork
    private let tint: Color
    private let background: Color
    private let label: String
    public init(artwork: SplashArtwork = .business, tint: Color = .primary,
                background: Color = Color(uiColor: .systemBackground), accessibilityLabel: String = "Business") {
        self.artwork = artwork; self.tint = tint; self.background = background; self.label = accessibilityLabel
    }
    public var body: some View {
        GeometryReader { proxy in
            let width = min(360, proxy.size.width * 0.78)
            ZStack {
                ForEach(SplashTiming.delays.indices, id: \.self) { i in
                    artwork.layers[i].renderingMode(.template).resizable().scaledToFit()
                        .frame(width: width)
                        .foregroundStyle(tint)
                        .scaleEffect(i < 4 && !revealed && !reduceMotion ? 0.86 : 1, anchor: UnitPoint(x: 0.13, y: 0.52))
                        .offset(y: i >= 4 && !revealed && !reduceMotion ? 12 : 0)
                        .blur(radius: revealed || reduceMotion ? 0 : 5)
                        .opacity(revealed || reduceMotion ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: i < 4 ? 0.42 : 0.5).delay(SplashTiming.delays[i]), value: revealed)
                }
            }.position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(background.ignoresSafeArea())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(label))
        .task { revealed = true }
    }
}

/// Place at the persistent application root. The host owns auth, routing and readiness.
/// Never use readiness to bypass authentication. A new root identity starts a new launch.
public struct NativeSplashHost<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showing = true
    @State private var started: ContinuousClock.Instant?
    private let ready: Bool
    private let artwork: SplashArtwork
    private let tint: Color
    private let background: Color
    private let label: String
    private let content: Content
    public init(ready: Bool, artwork: SplashArtwork = .business, tint: Color = .primary,
                background: Color = Color(uiColor: .systemBackground), accessibilityLabel: String = "Business",
                @ViewBuilder content: () -> Content) {
        self.ready = ready; self.artwork = artwork; self.tint = tint; self.background = background
        self.label = accessibilityLabel; self.content = content()
    }
    public var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(!showing && ready)
            .accessibilityHidden(showing || !ready)
            .overlay {
                if showing || !ready {
                    NativeLaunchMark(artwork: artwork, tint: tint, background: background, accessibilityLabel: label)
                        .transition(.opacity).zIndex(1)
                }
            }
            .task(id: ready) {
                let clock = ContinuousClock()
                if started == nil { started = clock.now }
                guard ready, showing, let started else { return }
                let elapsed = started.duration(to: clock.now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                if !reduceMotion {
                    do { try await Task.sleep(for: .seconds(SplashTiming.remaining(elapsed: seconds))) }
                    catch { return }
                }
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: SplashTiming.exitDuration)) { showing = false }
            }
    }
}
#endif
