import SwiftUI

/// Native port of the approved site's motion.js, without WebView or external assets.
struct SpiderWaveView: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.rootViewportHeight) private var viewportHeight
    @State private var visible = false
    @State private var displayed = false
    private var paused: Bool { reducedMotion || phase != .active || !visible || !displayed }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: paused)) { timeline in
            Canvas { context, size in
                let seconds = reducedMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12)
                let t = CGFloat(seconds * 2 * Double.pi / 12)
                let w = size.width, h = size.height
                guard w > 0 && h > 0 else { return }
                let pinch = 0.67 + 0.048 * sin(t)
                let mid = 0.64 + 0.035 * sin(t + 0.6)
                let bounds = Path(CGRect(origin: .zero, size: size))
                let glow = Gradient(colors: [Color(red: 0.71, green: 0.085, blue: 0.085).opacity(0.30), .clear])
                context.fill(bounds, with: .radialGradient(glow, center: CGPoint(x: w * 0.53, y: h * 0.60), startRadius: 0, endRadius: w * 0.52))
                let line = Gradient(stops: [
                    .init(color: Color(red: 0.92, green: 0.20, blue: 0.20).opacity(0.36), location: 0),
                    .init(color: Color(red: 0.95, green: 0.17, blue: 0.17).opacity(0.24), location: 0.30),
                    .init(color: Color(red: 1, green: 0.28, blue: 0.28).opacity(0.43), location: pinch),
                    .init(color: Color(red: 0.92, green: 0.20, blue: 0.20).opacity(0.28), location: 1)
                ])
                for i in 0..<24 {
                    let q = CGFloat(i) / 23 - 0.5
                    let sy = h * (0.58 + q * 0.69 + 0.045 * sin(t + 0.35))
                    let ey = h * (0.50 + q * 0.50 + 0.075 * sin(t + 1.4))
                    let py = h * (mid + q * 0.013)
                    var path = Path()
                    path.move(to: CGPoint(x: -w * 0.06, y: sy))
                    path.addCurve(to: CGPoint(x: w * pinch, y: py), control1: CGPoint(x: w * 0.18, y: h * (0.13 + q * 0.82 + 0.075 * sin(t))), control2: CGPoint(x: w * (pinch - 0.18), y: py))
                    path.addCurve(to: CGPoint(x: w * 1.06, y: ey), control1: CGPoint(x: w * (pinch + 0.18), y: py), control2: CGPoint(x: w * 0.93, y: h * (0.66 + q * 0.45 + 0.08 * sin(t + 0.8))))
                    context.stroke(path, with: .linearGradient(line, startPoint: .zero, endPoint: CGPoint(x: w, y: 0)), lineWidth: 1)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            let frame = proxy.frame(in: .named("RootPageViewport"))
            return frame.height > 0 && frame.maxY > 0 && frame.minY < viewportHeight
        } action: { visible = $0 }
        .onAppear { displayed = true }
        .onDisappear { displayed = false }
        .background(Color(red: 0.035, green: 0.035, blue: 0.035))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct RootViewportHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var rootViewportHeight: CGFloat {
        get { self[RootViewportHeightKey.self] }
        set { self[RootViewportHeightKey.self] = newValue }
    }
}
