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
  xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/Root-$target.xcarchive" \
    -exportPath "$RUNNER_TEMP/RootExport-$target" \
    -exportOptionsPlist "$RUNNER_TEMP/root-signing/ExportOptions.plist" \
    -allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"
  echo "Xcode reported successful $target upload. Wait for Apple processing in TestFlight." >> "$GITHUB_STEP_SUMMARY"
done
