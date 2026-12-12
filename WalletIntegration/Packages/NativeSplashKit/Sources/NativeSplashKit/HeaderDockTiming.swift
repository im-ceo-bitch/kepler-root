import Foundation

/// Pure geometry and timing shared by the host and its tests.
public enum HeaderDockTiming {
    public static let revealDuration: Double = 0.46
    public static let minimumDuration: Double = 0.62
    public static let flightDuration: Double = 0.56
    public static let fallbackDuration: Double = 0.22
    public static let businessAspectRatio: CGFloat = 1568.0 / 425.0

    public static func validTarget(_ rect: CGRect, in bounds: CGRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite, !bounds.isNull, !bounds.isInfinite,
              [rect.minX, rect.minY, rect.width, rect.height, bounds.width, bounds.height].allSatisfy({ $0.isFinite }),
              rect.width >= 1, rect.height >= 1, bounds.width >= 1, bounds.height >= 1 else { return false }
        // Do not dock into an offscreen/mostly clipped header.
        let visible = rect.intersection(bounds)
        return !visible.isNull && visible.width * visible.height >= rect.width * rect.height * 0.95
    }

    public static func launchFrame(in bounds: CGRect, aspectRatio: CGFloat = businessAspectRatio, maximumWidth: CGFloat = 360) -> CGRect {
        guard !bounds.isNull, !bounds.isInfinite, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else { return .zero }
        let ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : businessAspectRatio
        let cap = maximumWidth.isFinite && maximumWidth > 0 ? maximumWidth : 360
        let width = min(cap, bounds.width * 0.78, bounds.height * 0.65 * ratio)
        let height = width / ratio
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}
