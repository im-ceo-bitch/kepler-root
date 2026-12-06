#!/bin/bash
set -euo pipefail
trap 'rc=$?; echo "Exit: $rc"; read -r -p "Press Enter to close." _ || true' EXIT
APP="$HOME/Applications/Spyder Root (Connect Local).app/Contents/Resources/SpiderConnect"
[[ -x "$APP/spu-crypto" && -f "$APP/install.py" ]] || { echo 'Build Spider Connect Local first.'; exit 1; }
KEYS="$HOME/.spyder-release-keys"
if [[ ! -e "$KEYS/release-private.key" && ! -e "$KEYS/release-public.key" ]]; then
  echo 'Creating local Ed25519 signing key. Keep the private key offline and backed up.'
  /usr/bin/python3 -B "$APP/spu.py" keygen "$KEYS"
fi
[[ -f "$KEYS/release-private.key" && -f "$KEYS/release-public.key" ]] || { echo 'Incomplete keypair. Restore the original keypair; do not overwrite.'; exit 1; }
choose() { /usr/bin/osascript -e 'on run argv' -e 'return POSIX path of (choose file with prompt (item 1 of argv))' -e 'end run' "$1"; }
ask() { /usr/bin/osascript -e 'on run argv' -e 'text returned of (display dialog (item 1 of argv) default answer (item 2 of argv))' -e 'end run' "$1" "$2"; }
PIT=$(choose 'Select approved PIT captured from your own SM-G960F')
BOOT=$(choose 'Select approved boot.img (Android boot image)')
ROOT=$(choose 'Select approved SYSTEM image (raw ext4, not rootfs tar or ZIP)')
VERSION=$(ask 'Spyder OS version' '0.1.0')
BUILD=$(ask 'Spyder OS build number' '')
BLOCK=$(ask 'Verified PIT block size (bytes). Enter 512 or 4096 only if independently confirmed for this device.' '')
OUT=$(/usr/bin/osascript -e 'POSIX path of (choose file name with prompt "Save signed release package" default name "SpyderOS-release.spu")')
/usr/bin/osascript -e 'display dialog "Only continue if the boot image and raw SYSTEM image are known compatible with this Galaxy S9, the PIT and block size are validated, and a recovery plan exists. This signs an installable package, not a test archive." buttons {"Cancel", "Sign release"} default button "Cancel" cancel button "Cancel"' >/dev/null
/usr/bin/python3 -B "$APP/install.py" pack "$OUT" --private-key "$KEYS/release-private.key" --version "$VERSION" --build "$BUILD" --pit "$PIT" --block-bytes "$BLOCK" --image "boot=$BOOT" --image "rootfs=$ROOT"
/usr/bin/python3 -B "$APP/install.py" verify "$OUT" --public-key "$KEYS/release-public.key"
echo "Public key: $KEYS/release-public.key"
/usr/bin/shasum -a 256 "$KEYS/release-public.key"
open -R "$OUT"
