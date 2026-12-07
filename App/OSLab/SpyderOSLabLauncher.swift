#if os(iOS) && SPYDER_OS_LAB
import UIKit
// Only a host bridge; all OS Lab UI is original Qt/QML + C++.
@_silgen_name("SpyderLabPresent") private func SpyderLabPresent(_ parent: UnsafeMutableRawPointer)
@MainActor enum SpyderOSLabLauncher {
    static func present() -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
              root.presentedViewController == nil else { return false }
        SpyderLabPresent(Unmanaged.passUnretained(root).toOpaque())
        return true
    }
}
#endif
