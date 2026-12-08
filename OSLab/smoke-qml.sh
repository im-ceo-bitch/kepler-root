#!/bin/bash
# Use the already installed desktop Qt kit; no additional framework downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
host="${QT_HOST_PATH:-}"
if [[ -z "$host" ]]; then
  for candidate in "$(dirname "${QT_IOS_DIR:?}")/macos" "$(dirname "$QT_IOS_DIR")/clang_64"; do
    if [[ -f "$candidate/lib/cmake/Qt6/Qt6Config.cmake" ]]; then host="$candidate"; break; fi
  done
fi
[[ -n "$host" && -f "$host/lib/cmake/Qt6/Qt6Config.cmake" ]] || { echo '::error::Desktop Qt kit required for QML runtime preflight'; exit 1; }
# Isolate host build from the ARM64 iOS CMake cache and SDK settings.
output="$PWD/OSLab/build-ios/host-qml-smoke"
rm -rf "$output"
cmake -S OSLab -B "$output" -DCMAKE_PREFIX_PATH="$host" -DCMAKE_BUILD_TYPE=Release
cmake --build "$output" --config Release --target SpyderLabPreview --parallel 4
binary="$output/SpyderLabPreview"
if [[ ! -x "$binary" ]]; then binary="$output/SpyderLabPreview.app/Contents/MacOS/SpyderLabPreview"; fi
[[ -x "$binary" ]] || { echo '::error::Desktop QML smoke binary missing'; exit 1; }
QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software python3 - "$binary" <<'PY'
import subprocess,sys
subprocess.run([sys.argv[1], '--release-smoke'], check=True, timeout=45)
PY
