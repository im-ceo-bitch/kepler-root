#!/bin/bash
# Local release signing; no phone writes. Double-click after building Connect Local.
set -euo pipefail
trap 'rc=$?; echo "Exit: $rc"; if [[ -t 0 ]]; then read -r -p "Press Enter to close." _ || true; fi' EXIT
APP="$HOME/Applications/Spyder Root (Connect Local).app/Contents/Resources/SpiderConnect"
[[ -x "$APP/spu-crypto" && -f "$APP/install_guard.py" ]] || { echo 'Build Spider Connect Local 016 first.'; exit 1; }
KEYS="$HOME/.spyder-release-keys"
if [[ ! -e "$KEYS/release-private.key" && ! -e "$KEYS/release-public.key" ]]; then
  /usr/bin/python3 -E -s -B "$APP/spu.py" keygen "$KEYS"
fi
[[ -f "$KEYS/release-private.key" && -f "$KEYS/release-public.key" ]] || { echo 'Incomplete keypair; restore it, do not overwrite.'; exit 1; }
choose() { /usr/bin/osascript -e 'on run argv' -e 'return POSIX path of (choose file with prompt (item 1 of argv))' -e 'end run' "$1"; }
folder() { /usr/bin/osascript -e 'on run argv' -e 'return POSIX path of (choose folder with prompt (item 1 of argv))' -e 'end run' "$1"; }
BUILD=$(choose 'Select the reviewed ARM64 Build ZIP with installation-016.json')
PIT=$(choose 'Select PIT captured from this exact phone in Spider Connect (Download Mode)')
ADB="$HOME/spyder-tools/platform-tools/adb"
if [[ ! -x "$ADB" ]]; then ADB=$(choose 'Select trusted Google platform-tools adb executable'); fi
PARENT=$(folder 'Select local destination for the complete Recovery backup and package (several GB free)')
OUT="${PARENT%/}/Spyder-005-$(date +%Y%m%d-%H%M%S)"
/usr/bin/osascript -e 'display dialog "Connect the same Galaxy S9 in TWRP Recovery. SYSTEM must not be mounted read/write. Use a known-good battery. Preparation reads partitions only, does not flash." buttons {"Cancel", "Prepare"} default button "Cancel" cancel button "Cancel"' >/dev/null
/usr/bin/python3 -E -s -B "$APP/prepare_install.py" --build "$BUILD" --adb "$ADB" --pit "$PIT" --output "$OUT"
# Separate affirmative attestation; software cannot certify the independent recovery test.
/usr/bin/osascript -e 'display dialog "The backup has been read, not restore-tested by this tool. Sign only after an independent engineer has checked these exact BOOT/SYSTEM images and you have verified a recovery path for this physical SM-G960F, including the necessary stock firmware, backup and user data. The battery must be known-good. This authorizes a first engineering test, NOT a stable release." buttons {"Cancel", "Authorize engineering test"} default button "Cancel" cancel button "Cancel"' >/dev/null
/usr/bin/python3 -E -s -B "$APP/install.py" pack-prepared "$OUT" --private-key "$KEYS/release-private.key" --public-key "$KEYS/release-public.key" --version '0.1.0-engineering' --confirm SM-G960F-RECOVERY-TESTED-ENGINEERING-005
/usr/bin/python3 -E -s -B "$APP/install.py" verify "$OUT/candidate.spu" --public-key "$KEYS/release-public.key"
echo "Public key: $KEYS/release-public.key"
/usr/bin/shasum -a 256 "$KEYS/release-public.key"
open -R "$OUT/candidate.spu"
