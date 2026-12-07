#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'macOS + Xcode required'; exit 1; }
: "${QT_IOS_DIR:?Set QT_IOS_DIR to an installed Qt 6 iOS kit (commercial or distribution-compatible license)}"
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]]
mode="${1:-}"
[[ $# -le 1 && ( -z "$mode" || "$mode" == --framework-only ) ]] || { echo 'Usage: build-ios.sh [--framework-only]' >&2; exit 2; }
if [[ "$mode" != --framework-only ]]; then command -v xcodegen >/dev/null; fi
command -v cargo >/dev/null
command -v rustup >/dev/null
rustup target add aarch64-apple-ios
python3 OSLab/verify.py
out="$PWD/OSLab/build-ios"
# Tests run on the Mac host first; compile the same crypto core for physical iPhone/iPad.
cargo test --manifest-path OSLab/identity/Cargo.toml --target-dir "$out/rust-host"
SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)" IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --target aarch64-apple-ios --manifest-path OSLab/identity/Cargo.toml --target-dir "$out/rust-ios"
identity="$out/rust-ios/aarch64-apple-ios/release/libspyder_os_identity.a"
lipo -verify_arch arm64 "$identity"
"$QT_IOS_DIR/bin/qt-cmake" -S OSLab -B "$out" -G Xcode -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DSPYDER_IDENTITY_LIBRARY="$identity"
cmake --build "$out" --config Release --target SpyderLabKit -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO
framework="$out/Release-iphoneos/SpyderLabKit.framework"
if [[ ! -d "$framework" ]]; then
  framework=$(find "$out" -type d -name SpyderLabKit.framework -path '*/Release-iphoneos/*' -print -quit)
fi
[[ -n "$framework" && -f "$framework/SpyderLabKit" ]]
lipo -verify_arch arm64 "$framework/SpyderLabKit"
python3 ci/verify_lab_binary.py "$framework/SpyderLabKit"
mkdir -p OSLab/Generated
rm -rf OSLab/Generated/SpyderLabKit.framework
ditto "$framework" OSLab/Generated/SpyderLabKit.framework
# Release CI only needs the framework; it generates and archives its own project.
if [[ "$mode" == --framework-only ]]; then exit 0; fi
# Local unsigned Debug build.
xcodegen generate --spec project-lab.yml
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$out/RootDerived" CODE_SIGNING_ALLOWED=NO build
