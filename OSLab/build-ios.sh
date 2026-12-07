#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null
command -v rustup >/dev/null
rustup target add aarch64-apple-ios
bash OSLab/build-framework.sh
xcodegen generate --spec project.yml
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootIOS -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$PWD/OSLab/build-ios/RootDerived" CODE_SIGNING_ALLOWED=NO build
