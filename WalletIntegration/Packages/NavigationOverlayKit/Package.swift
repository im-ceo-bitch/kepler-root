// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NavigationOverlayKit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "NavigationOverlayKit", targets: ["NavigationOverlayKit"])],
    targets: [
        .target(name: "NavigationOverlayKit"),
        .testTarget(name: "NavigationOverlayKitTests", dependencies: ["NavigationOverlayKit"])
    ]
)
