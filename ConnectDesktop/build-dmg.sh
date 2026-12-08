#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]]
arch=$(uname -m)
[[ "$arch" == x86_64 || "$arch" == arm64 ]]
export MACOSX_DEPLOYMENT_TARGET=15.0
work=$(mktemp -d "${TMPDIR:-/tmp}/spider-connect.XXXXXXXX")
trap 'rm -rf "$work"; rm -f ConnectTools/spu-crypto' EXIT
app="$work/dmg/Spider Connect.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Engine" "$work/frozen" dist-connect
cp ConnectDesktop/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${GITHUB_RUN_NUMBER:-17}" "$app/Contents/Info.plist"
xcrun swiftc -target "$arch-apple-macos15.0" -swift-version 5 -parse-as-library -O ConnectDesktop/SpiderConnectApp.swift -o "$app/Contents/MacOS/SpiderConnect"
xcrun swiftc -target "$arch-apple-macos15.0" -swift-version 5 -O ConnectTools/CryptoMain.swift -o ConnectTools/spu-crypto
codesign --force --sign - ConnectTools/spu-crypto
python3 -B ConnectTools/tests/test_spu.py ConnectTools/spu.py
python3 -B ConnectTools/tests/test_install.py ConnectTools/install.py
PYTHONPATH=ConnectTools python3 -B -m unittest discover -s ConnectTools/tests -p test_desktop017.py
python3 -m PyInstaller --noconfirm --clean --onefile --name connect-engine --target-arch "$arch" \
  --distpath "$work/frozen" --workpath "$work/pybuild" --specpath "$work" \
  --paths ConnectTools --add-data "$PWD/ConnectTools/desktop:desktop" \
  --add-binary "$PWD/ConnectTools/spu-crypto:." ConnectTools/desktop_engine.py
cp "$work/frozen/connect-engine" "$app/Contents/Resources/Engine/connect-engine"
"$app/Contents/Resources/Engine/connect-engine" self-test
codesign --force --sign - "$app/Contents/Resources/Engine/connect-engine"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$work/dmg/Applications"
output="$PWD/dist-connect/Spider-Connect-${arch}.dmg"
rm -f "$output"
hdiutil create -volname 'Spider Connect' -srcfolder "$work/dmg" -format UDZO "$output"
hdiutil verify "$output"
(cd dist-connect; shasum -a 256 "Spider-Connect-${arch}.dmg" > "Spider-Connect-${arch}.dmg.sha256")
