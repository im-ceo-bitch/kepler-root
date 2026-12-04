#!/bin/sh
# Usage: ci/swift-harness/run.sh   (needs Xcode; set DEVELOPER_DIR if xcode-select points to CLT)
set -eu
cd "$(dirname "$0")"
export SPYDER_ROOT_INFO_PLIST="$(cd ../.. && pwd)/Config/macOS-Info.plist"
exec swift test --jobs 2 --scratch-path "${SPYDER_HARNESS_BUILD:-/tmp/spyder-root-harness}"
