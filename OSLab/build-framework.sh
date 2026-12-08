#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo 'macOS + Xcode required'; exit 1; }
if [[ -n "${QT_IOS_DIR:-}" ]]; then
  [[ -x "$QT_IOS_DIR/bin/qt-cmake" ]] || { echo '::error::Qt iOS SDK unavailable'; exit 1; }
elif [[ "${SPYDER_LAB_AUTO_QT:-0}" != 1 ]]; then
  echo 'Set QT_IOS_DIR to an installed distribution-compatible Qt 6 iOS kit' >&2
  exit 1
fi
command -v cargo >/dev/null
command -v cmake >/dev/null
command -v rustup >/dev/null
rustup target add aarch64-apple-ios
python3 OSLab/verify.py
out="$PWD/OSLab/build-ios"
mkdir -p "$out"
# Explicitly remove any previously generated binary before rebuilding.
rm -rf OSLab/Generated/SpyderLabKit.framework OSLab/Generated/SpyderLabKit.framework.dSYM
# Reconfigure in a fresh Qt tree to prevent stale architecture/plugin paths.
rm -rf "$out/qt"
cargo test --manifest-path OSLab/identity/Cargo.toml --target-dir "$out/rust-host"
SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)" IPHONEOS_DEPLOYMENT_TARGET=17.0 cargo build --release --locked --target aarch64-apple-ios --manifest-path OSLab/identity/Cargo.toml --target-dir "$out/rust-ios"
identity="$out/rust-ios/aarch64-apple-ios/release/libspyder_os_identity.a"
test -s "$identity"
xcrun lipo "$identity" -verify_arch arm64
# Only fetch the large Qt SDK after the real Rust host tests and iOS build succeed.
if [[ -z "${QT_IOS_DIR:-}" ]]; then
  : "${RUNNER_TEMP:?}"
  version="${SPYDER_QT_VERSION:-6.10.2}"
  python3 -m venv "$RUNNER_TEMP/oslab-aqt"
  "$RUNNER_TEMP/oslab-aqt/bin/python" -m pip install 'aqtinstall==3.3.0'
  "$RUNNER_TEMP/oslab-aqt/bin/aqt" install-qt mac ios "$version" ios --autodesktop -O "$RUNNER_TEMP/spyder-qt"
  export QT_IOS_DIR="$RUNNER_TEMP/spyder-qt/$version/ios"
  # aqt installs the desktop host kit alongside iOS. Pass its location to CMake
  # explicitly; both historical clang_64 and current macos layouts are supported.
  if [[ -z "${QT_HOST_PATH:-}" ]]; then
    for candidate in "$RUNNER_TEMP/spyder-qt/$version/macos" "$RUNNER_TEMP/spyder-qt/$version/clang_64"; do
      if [[ -x "$candidate/libexec/qmlimportscanner" || -x "$candidate/bin/qmlimportscanner" ]]; then
        export QT_HOST_PATH="$candidate"
        break
      fi
    done
  fi
fi
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]] || { echo '::error::Qt iOS SDK unavailable'; exit 1; }
# Bash 3.2 with nounset treats an empty array as unset. The explicit branch
# keeps local builds without a QT_HOST_PATH override working on macOS.
set --
if [[ -n "${QT_HOST_PATH:-}" ]]; then set -- "-DQT_HOST_PATH=$QT_HOST_PATH"; fi
"$QT_IOS_DIR/bin/qt-cmake" -S OSLab -B "$out/qt" -G Xcode -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO -DSPYDER_IDENTITY_LIBRARY="$identity" "$@" 2>&1 | tee "$out/qml-configure.log"
# Qt import scanner may emit syntax errors while CMake exits successfully.
python3 ci/verify_qml_scan.py "$out/qml-configure.log"
# A successful parse is not proof that the QML types can be instantiated.
bash OSLab/smoke-qml.sh
cmake --build "$out/qt" --config Release --target SpyderLabKit -- -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
framework=""
while IFS= read -r candidate; do
  if [[ -f "$candidate/SpyderLabKit" ]]; then
    if [[ -n "$framework" ]]; then echo 'Ambiguous Qt framework build output' >&2; exit 1; fi
    framework="$candidate"
  fi
done < <(find "$out/qt" -type d -name SpyderLabKit.framework -not -path '*/CMakeFiles/*' -prune)
[[ -n "$framework" ]] || { echo '::error::Qt framework was not produced'; exit 1; }
xcrun lipo "$framework/SpyderLabKit" -verify_arch arm64
nm -gU "$framework/SpyderLabKit" > "$out/lab-exports.txt"
grep -Eq '[[:space:]]_SpyderLabPresent$' "$out/lab-exports.txt"
grep -Eq '[[:space:]]_SpyderLabPresentWithoutAnimation$' "$out/lab-exports.txt"
# Qt for iOS is linked into the framework; reject external Qt dylibs rather
# than silently publishing an app that crashes when the loader starts.
otool -L "$framework/SpyderLabKit" > "$out/lab-dependencies.txt"
if tail -n +2 "$out/lab-dependencies.txt" | grep -E '(@rpath/Qt|/Qt[^ /]*\.framework|/libQt[56])'; then
  echo '::error::Unexpected dynamic Qt dependency; use an iOS static Qt kit' >&2; exit 1
fi
mkdir -p OSLab/Generated
ditto "$framework" OSLab/Generated/SpyderLabKit.framework
python3 ci/verify_lab_binary.py OSLab/Generated/SpyderLabKit.framework/SpyderLabKit
# Use the SDK-produced dSYM, or generate it from the unstripped original while
# the debug object files are still available. Never synthesize dummy symbols.
dsym="${framework}.dSYM"
if [[ ! -f "$dsym/Contents/Resources/DWARF/SpyderLabKit" ]]; then
  xcrun dsymutil "$framework/SpyderLabKit" -o "$dsym"
fi
ditto "$dsym" OSLab/Generated/SpyderLabKit.framework.dSYM
python3 ci/verify_ios_package.py stamp OSLab/Generated/SpyderLabKit.framework --build 1
python3 ci/verify_ios_package.py symbols OSLab/Generated/SpyderLabKit.framework/SpyderLabKit OSLab/Generated/SpyderLabKit.framework.dSYM
printf '%s\n' 'Native ARM64 Qt/Rust framework prepared for XcodeGen.'
