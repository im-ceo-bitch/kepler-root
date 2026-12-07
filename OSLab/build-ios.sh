#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'macOS + Xcode required'; exit 1; }
: "${QT_IOS_DIR:?Set QT_IOS_DIR to an installed Qt 6 iOS kit (commercial or distribution-compatible license)}"
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]]
# Qt's iOS kit requires the matching macOS host tools (moc, rcc, qml tools).
# aqt --autodesktop installs that kit next to the iOS kit.
QT_HOST_PATH="${QT_HOST_PATH:-$(dirname "$QT_IOS_DIR")/macos}"
[[ -f "$QT_HOST_PATH/lib/cmake/Qt6/Qt6Config.cmake" ]] || {
  echo "::error::Matching Qt macOS host kit not found: $QT_HOST_PATH" >&2
  exit 1
}
export QT_HOST_PATH
printf 'Qt iOS kit: %s\nQt macOS host kit: %s\n' "$QT_IOS_DIR" "$QT_HOST_PATH"
python3 OSLab/verify.py
out="$PWD/OSLab/build-ios"
mode="${1:-local}"
[[ "$mode" == local || "$mode" == --framework-only ]]
"$QT_IOS_DIR/bin/qt-cmake" -S OSLab -B "$out" -G Xcode "-DQT_HOST_PATH:PATH=$QT_HOST_PATH" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
cmake --build "$out" --config Release --target SpyderLabKit -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO
framework=$(find "$out" -type d -name SpyderLabKit.framework -not -path '*/CMakeFiles/*' -print -quit)
[[ -n "$framework" && -f "$framework/SpyderLabKit" ]]
lipo -verify_arch arm64 "$framework/SpyderLabKit"
nm -gU "$framework/SpyderLabKit" > "$out/exported-symbols.txt"
grep -Eq '[[:space:]]_SpyderLabPresent$' "$out/exported-symbols.txt"
mkdir -p OSLab/Generated
rm -rf OSLab/Generated/SpyderLabKit.framework
ditto "$framework" OSLab/Generated/SpyderLabKit.framework
if [[ "$mode" == --framework-only ]]; then exit 0; fi
command -v xcodegen >/dev/null
# XcodeGen optional spec; standard project remains available for local tools.
xcodegen generate --spec project-lab.yml
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$out/RootDerived" CODE_SIGNING_ALLOWED=NO build
