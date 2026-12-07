#!/bin/bash
# Build the local engineering edition of the EXISTING SpyderRoot macOS target.
set -euo pipefail
cd "$(dirname "$0")"
trap 'rc=$?; echo "Exit: $rc"; if [[ -t 0 ]]; then read -r -p "Press Enter to close." _ || true; fi' EXIT
[[ "$(uname -s)" == Darwin ]] || { echo 'Requires macOS 15+ and full Xcode.'; exit 1; }
xcodebuild -version
if ! command -v xcodegen >/dev/null; then
  echo 'Install XcodeGen (brew install xcodegen), then run again.'; exit 1
fi
/usr/bin/python3 --version
# The existing TestFlight target and entitlements are unchanged on disk.
# This local-only build uses a different bundle identifier, so it never replaces the signed Root.
# Do not import administrative/treasury secrets into this engineering build.
xcodegen generate
mkdir -p build
stage=$(mktemp -d "$PWD/build/connect.XXXXXX")
trap 'rc=$?; rm -rf "$stage"; echo "Exit: $rc"; if [[ -t 0 ]]; then read -r -p "Press Enter to close." _ || true; fi' EXIT
xcodebuild -project SpyderRoot.xcodeproj -scheme SpyderRootMac -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$stage/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ENABLE_APP_SANDBOX=NO \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) SPIDER_CONNECT_LOCAL' \
  PRODUCT_BUNDLE_IDENTIFIER=com.spyder.root.connect.local build
app="$stage/DerivedData/Build/Products/Release/SpyderRoot.app"
[[ -d "$app" ]] || { echo 'Expected SpyderRoot.app not found'; exit 1; }
resources="$app/Contents/Resources/SpiderConnect"
mkdir -p "$resources"
cp ConnectTools/{spu,install,install_guard,contract016,prepare_install,preflight_011,recovery_backup,prepare_012}.py "$resources/"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos15.0" -O ConnectTools/CryptoMain.swift -o "$resources/spu-crypto"
/usr/bin/python3 -E -s -B ConnectTools/tests/test_spu.py "$resources/spu.py"
/usr/bin/python3 -E -s -B ConnectTools/tests/test_install.py "$resources/install.py"
/usr/bin/codesign --force --sign - "$resources/spu-crypto"
/usr/bin/codesign --force --sign - --options runtime "$app"
/usr/bin/codesign --verify --deep --strict "$app"
# Install only after successful build/sign/test. Preserve official Root app.
dest="$HOME/Applications/Spyder Root (Connect Local).app"
mkdir -p "$HOME/Applications"
if [[ -d "$dest" ]]; then
  backup="$HOME/Applications/Spyder Root (Connect Local).backup-$(date +%Y%m%d-%H%M%S).app"
  mv "$dest" "$backup"
fi
if ! /usr/bin/ditto "$app" "$dest"; then
  echo 'Copy failed. Restore prior local app from backup if necessary.'; exit 1
fi
/usr/bin/open "$dest"
echo "Installed: $dest"
