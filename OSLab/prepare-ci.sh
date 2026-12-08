#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]]
: "${RUNNER_TEMP:?}"
version="${SPYDER_QT_VERSION:-6.10.2}"
# The same release job invokes verification before tests and again before archive.
# Reuse only a framework built by this job, for this exact commit and SDK version.
revision="$(git rev-parse --verify HEAD)"
marker="$RUNNER_TEMP/spyder-lab-prepared"
framework="OSLab/Generated/SpyderLabKit.framework/SpyderLabKit"
key="$revision:$version:${SPYDER_RUST_TOOLCHAIN:-stable}:${QT_IOS_DIR:-automatic}"
if [[ -f "$marker" && -f "$framework" && "$(cat "$marker")" == "$key" ]]; then
  lipo -verify_arch arm64 "$framework"
  python3 ci/verify_lab_binary.py "$framework"
  exit 0
fi
rm -f "$marker"
rm -rf OSLab/Generated/SpyderLabKit.framework
command -v cmake >/dev/null || brew install cmake
if ! command -v rustup >/dev/null; then
  brew install rustup
fi
rustup toolchain install "${SPYDER_RUST_TOOLCHAIN:-stable}" --profile minimal
export RUSTUP_TOOLCHAIN="${SPYDER_RUST_TOOLCHAIN:-stable}"
export PATH="$HOME/.cargo/bin:$PATH"
# Homebrew rustup may not install cargo/rustc proxy symlinks.
export PATH="$(dirname "$(rustup which cargo)"):$PATH"
if [[ -z "${QT_IOS_DIR:-}" ]]; then
  python3 -m venv "$RUNNER_TEMP/oslab-aqt"
  "$RUNNER_TEMP/oslab-aqt/bin/python" -m pip install 'aqtinstall==3.3.0'
  "$RUNNER_TEMP/oslab-aqt/bin/aqt" install-qt mac ios "$version" ios --autodesktop -O "$RUNNER_TEMP/spyder-qt"
  export QT_IOS_DIR="$RUNNER_TEMP/spyder-qt/$version/ios"
fi
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]] || { echo '::error::Qt iOS SDK unavailable'; exit 1; }
bash OSLab/build-ios.sh --framework-only
printf '%s\n' "$key" > "$marker"
