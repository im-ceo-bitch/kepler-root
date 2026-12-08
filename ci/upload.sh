#!/bin/bash
set -euo pipefail
python3 - <<'PY'
import os,plistlib
from pathlib import Path
options={'method':'app-store-connect','destination':'upload','signingStyle':'automatic',
 'teamID':os.environ['APPLE_TEAM_ID'],'manageAppVersionAndBuildNumber':False,'uploadSymbols':True}
(Path(os.environ['RUNNER_TEMP'])/'root-signing/ExportOptions.plist').write_bytes(plistlib.dumps(options))
PY
for target in ios macos; do
  [[ "$PLATFORM" == both || "$PLATFORM" == "$target" ]] || continue
  if [[ "$target" == ios ]]; then
    python3 ci/verify_ios_package.py archive "$RUNNER_TEMP/Root-ios.xcarchive" --build "$BUILD_NUMBER"
  fi
  if [[ "$target" == macos ]]; then
    # Fail before requesting cloud distribution if the archive lost its sandbox.
    python3 ci/verify_macos_signature.py "$RUNNER_TEMP/Root-macos.xcarchive/Products/Applications/SpyderRoot.app"
  fi
  xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/Root-$target.xcarchive" \
    -exportPath "$RUNNER_TEMP/RootExport-$target" \
    -exportOptionsPlist "$RUNNER_TEMP/root-signing/ExportOptions.plist" \
    -allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"
  echo "Xcode reported successful $target upload. Wait for Apple processing in TestFlight." >> "$GITHUB_STEP_SUMMARY"
done
