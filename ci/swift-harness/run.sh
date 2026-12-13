#!/bin/sh
# Usage: ci/swift-harness/run.sh   (needs Xcode; set DEVELOPER_DIR if xcode-select points to CLT)
set -eu
cd "$(dirname "$0")"
export SPYDER_ROOT_INFO_PLIST="$(cd ../.. && pwd)/Config/macOS-Info.plist"
# Keep the Foundation-only harness aligned with App/ without shipping symlinks in update ZIPs.
for name in RootNodeHistory RootTreasuryHistory RootMessengerModels RootDashboardPolicy; do
    link="Sources/SpyderRoot/$name.swift"
    target="../../../../App/$name.swift"
    if [ -L "$link" ]; then
        [ "$(readlink "$link")" = "$target" ] || { echo "Unexpected link: $link" >&2; exit 1; }
    elif [ -e "$link" ]; then
        echo "Unexpected existing file: $link" >&2; exit 1
    else
        ln -s "$target" "$link"
    fi
done
exec swift test --jobs 2 --scratch-path "${SPYDER_HARNESS_BUILD:-/tmp/spyder-root-harness}"
