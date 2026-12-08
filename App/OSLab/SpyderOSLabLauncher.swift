#if os(iOS) && SPYDER_OS_LAB
import UIKit
// Only a host bridge; all OS Lab UI is original Qt/QML + C++.
@_silgen_name("SpyderLabPresent") private func SpyderLabPresent(_ parent: UnsafeMutableRawPointer)
@_silgen_name("SpyderLabPresentWithoutAnimation") private func SpyderLabPresentWithoutAnimation(_ parent: UnsafeMutableRawPointer)
@MainActor enum SpyderOSLabLauncher {
    @discardableResult static func present(animated: Bool = true) -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController,
              root.viewIfLoaded?.window != nil, root.presentedViewController == nil else { return false }
        let pointer = Unmanaged.passUnretained(root).toOpaque()
        if animated { SpyderLabPresent(pointer) } else { SpyderLabPresentWithoutAnimation(pointer) }
        return true
    }
}
#endif
