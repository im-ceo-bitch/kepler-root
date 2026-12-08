#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]]
: "${RUNNER_TEMP:?}"
version="${SPYDER_QT_VERSION:-6.10.2}"
# Same Rust compiler that successfully built host and ARM64 in run 129742823409.
toolchain="${SPYDER_RUST_TOOLCHAIN:-1.100.1}"
# The same release job invokes verification before tests and again before archive.
# Reuse only a framework built by this job, for this exact commit and SDK version.
revision="$(git rev-parse --verify HEAD)"
marker="$RUNNER_TEMP/spyder-lab-prepared"
framework="OSLab/Generated/SpyderLabKit.framework/SpyderLabKit"
key="$revision:$version:$toolchain:${QT_IOS_DIR:-automatic}:${QT_HOST_PATH:-automatic}:$(xcodebuild -version | tr '\n' ':'):$(xcrun --sdk iphoneos --show-sdk-path)"
if [[ -f "$marker" && -f "$framework" && -f OSLab/Generated/SpyderLabKit.framework.dSYM/Contents/Resources/DWARF/SpyderLabKit && "$(cat "$marker")" == "$key" ]]; then
  xcrun lipo "$framework" -verify_arch arm64
  python3 ci/verify_lab_binary.py "$framework"
  python3 ci/verify_ios_package.py framework OSLab/Generated/SpyderLabKit.framework
  python3 ci/verify_ios_package.py symbols "$framework" OSLab/Generated/SpyderLabKit.framework.dSYM
  exit 0
fi
rm -f "$marker"
rm -rf OSLab/Generated/SpyderLabKit.framework
command -v cmake >/dev/null || brew install cmake
if ! command -v rustup >/dev/null; then
  brew install rustup
fi
rustup toolchain install "$toolchain" --profile minimal
export RUSTUP_TOOLCHAIN="$toolchain"
export PATH="$HOME/.cargo/bin:$PATH"
# Homebrew rustup may not install cargo/rustc proxy symlinks.
export PATH="$(dirname "$(rustup which cargo)"):$PATH"
# Defer SDK downloads until Rust tests and ARM64 compilation pass.
export SPYDER_LAB_AUTO_QT=1
bash OSLab/build-ios.sh --framework-only
printf '%s\n' "$key" > "$marker"
