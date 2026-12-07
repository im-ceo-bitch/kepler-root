#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]]
: "${RUNNER_TEMP:?}"
version=6.10.2
if [[ -z "${QT_IOS_DIR:-}" ]]; then
  python3 -m venv "$RUNNER_TEMP/oslab-aqt"
  "$RUNNER_TEMP/oslab-aqt/bin/python" -m pip install 'aqtinstall==3.3.0'
  "$RUNNER_TEMP/oslab-aqt/bin/aqt" install-qt mac ios "$version" ios --autodesktop -O "$RUNNER_TEMP/spyder-qt"
  export QT_IOS_DIR="$RUNNER_TEMP/spyder-qt/$version/ios"
fi
[[ -x "$QT_IOS_DIR/bin/qt-cmake" ]] || { echo '::error::Qt iOS SDK unavailable'; exit 1; }
bash OSLab/build-ios.sh --framework-only
