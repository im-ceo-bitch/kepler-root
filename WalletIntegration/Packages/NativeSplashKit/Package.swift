// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "NativeSplashKit", platforms: [.iOS(.v17)], products: [.library(name: "NativeSplashKit", targets: ["NativeSplashKit"])], targets: [.target(name: "NativeSplashKit", resources: [.process("Resources")]), .testTarget(name: "NativeSplashKitTests", dependencies: ["NativeSplashKit"])])
