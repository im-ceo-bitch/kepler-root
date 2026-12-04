// swift-tools-version: 5.10
// Headless harness: runs the app's XCTest suites without a GUI test host
// (works with a locked screen / over SSH). Sources are symlinks to App/ and Tests/;
// SpyderRootApp.swift (@main SwiftUI entry) is excluded.
import PackageDescription
let package = Package(
    name: "SpyderRootHarness",
    platforms: [.macOS("15.0")],
    dependencies: [.package(url: "https://github.com/devdasx/bip39-mnemonic-kit.git", exact: "2.0.1")],
    targets: [
        .target(name: "SpyderRoot", dependencies: [.product(name: "BIP39MnemonicKit", package: "bip39-mnemonic-kit")], path: "Sources/SpyderRoot"),
        .testTarget(name: "SpyderRootTests", dependencies: ["SpyderRoot"], path: "Tests/SpyderRootTests"),
    ]
)
