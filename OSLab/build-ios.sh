#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-}"
[[ $# -le 1 && ( -z "$mode" || "$mode" == --framework-only ) ]] || { echo 'Usage: build-ios.sh [--framework-only]' >&2; exit 2; }
if [[ "$mode" != --framework-only ]]; then command -v xcodegen >/dev/null; fi
# A single native build implementation for CI and local testing.
bash OSLab/build-framework.sh
if [[ "$mode" == --framework-only ]]; then exit 0; fi
xcodegen generate --spec project-lab.yml
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$PWD/OSLab/build-ios/RootDerived" CODE_SIGNING_ALLOWED=NO build
