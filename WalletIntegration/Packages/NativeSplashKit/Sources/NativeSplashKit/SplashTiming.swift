import Foundation
public enum SplashTiming {
    public static let delays: [Double] = [0, 0.06, 0.12, 0.24, 0.38, 0.72]
    public static let minimumDuration: Double = 1.28
    public static let exitDuration: Double = 0.22
    public static func remaining(elapsed: Double, minimum: Double = minimumDuration) -> Double {
        guard elapsed.isFinite, minimum.isFinite else { return 0 }
        return max(0, max(0, minimum) - max(0, elapsed))
    }
}
