#!/bin/bash
# Build inputs for the existing TestFlight workflow. No signing or upload here.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || { echo '::error::OS Lab requires macOS and Xcode'; exit 1; }
command -v xcrun >/dev/null
xcrun --sdk iphoneos --show-sdk-path >/dev/null
python3 OSLab/verify.py
work="${RUNNER_TEMP:-$PWD/OSLab/build-ios}/spyder-oslab-sdk"
mkdir -p "$work"
if ! command -v cmake >/dev/null; then brew install cmake; fi
export PATH="$HOME/.cargo/bin:$PATH"
if ! command -v rustup >/dev/null; then
  brew install rustup
fi
export RUSTUP_TOOLCHAIN="${SPYDER_RUST_TOOLCHAIN:-stable}"
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
rustup target add --toolchain "$RUSTUP_TOOLCHAIN" aarch64-apple-ios
if [[ -z "${QT_IOS_DIR:-}" ]]; then
  qt_version="${SPYDER_QT_VERSION:-6.10.2}"
  qt_home="$work/Qt"
  if [[ ! -x "$qt_home/$qt_version/ios/bin/qt-cmake" || ( ! -d "$qt_home/$qt_version/macos" && ! -d "$qt_home/$qt_version/clang_64" ) ]]; then
    # Keep SDK installation isolated from runner Python 3.14.
    if command -v python3.12 >/dev/null; then py=python3.12; else brew install python@3.12; py="$(brew --prefix python@3.12)/bin/python3.12"; fi
    "$py" -m venv "$work/aqt"
    "$work/aqt/bin/python" -m pip install 'aqtinstall==3.3.0'
    # Qt cross-compilation requires the corresponding host desktop kit.
    "$work/aqt/bin/aqt" install-qt mac desktop "$qt_version" clang_64 --outputdir "$qt_home"
    "$work/aqt/bin/aqt" install-qt mac ios "$qt_version" ios --outputdir "$qt_home"
  fi
  export QT_IOS_DIR="$qt_home/$qt_version/ios"
  if [[ -z "${QT_HOST_PATH:-}" ]]; then
    for host in "$qt_home/$qt_version/macos" "$qt_home/$qt_version/clang_64"; do
      if [[ -d "$host/lib/cmake/Qt6" ]]; then export QT_HOST_PATH="$host"; break; fi
    done
  fi
fi
: "${QT_IOS_DIR:?Missing Qt iOS kit}"
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]] || { echo "::error::Qt iOS qt-cmake missing: $QT_IOS_DIR"; exit 1; }
# Separate build from XcodeGen so the existing workflow retains exact schemes,
# shared build numbering, signing and the native macOS archive.
bash OSLab/build-framework.sh
