#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'macOS + Xcode required'; exit 1; }
: "${QT_IOS_DIR:?Set QT_IOS_DIR to an installed Qt 6 iOS kit (commercial or distribution-compatible license)}"
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]]
command -v xcodegen >/dev/null
python3 OSLab/verify.py
out="$PWD/OSLab/build-ios"
"$QT_IOS_DIR/bin/qt-cmake" -S OSLab -B "$out" -G Xcode -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
cmake --build "$out" --config Release --target SpyderLabKit -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO
framework=$(find "$out" -type d -name SpyderLabKit.framework -not -path '*/CMakeFiles/*' | head -1)
[[ -n "$framework" && -f "$framework/SpyderLabKit" ]]
lipo -verify_arch arm64 "$framework/SpyderLabKit"
mkdir -p OSLab/Generated
rm -rf OSLab/Generated/SpyderLabKit.framework
ditto "$framework" OSLab/Generated/SpyderLabKit.framework
# XcodeGen optional spec; normal project.yml and release CI remain intact.
xcodegen generate --spec project-lab.yml
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$out/RootDerived" CODE_SIGNING_ALLOWED=NO build
